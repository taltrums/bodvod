import Foundation

/// Accumulated fatigue at a moment in time, on three independent axes.
///
/// All values are 0…1, saturated so they can be shown as a bar or a heatmap
/// colour without further clamping.
public struct FatigueState: Codable, Sendable, Hashable {
    /// Local fatigue per muscle.
    public let muscle: [Muscle: Double]
    /// Whole-body fatigue, independent of which muscles were used.
    public let systemic: Double
    /// Accumulated joint stress, on a slower curve than muscle.
    public let joint: [Joint: Double]
    /// The instant this state describes.
    public let asOf: Date

    public init(
        muscle: [Muscle: Double],
        systemic: Double,
        joint: [Joint: Double],
        asOf: Date
    ) {
        self.muscle = muscle
        self.systemic = systemic
        self.joint = joint
        self.asOf = asOf
    }

    public func fatigue(for muscle: Muscle) -> Double {
        self.muscle[muscle] ?? 0
    }

    public func fatigue(for joint: Joint) -> Double {
        self.joint[joint] ?? 0
    }

    /// How ready a muscle is to be trained, 0…1. What the body heatmap shows.
    public func readiness(for muscle: Muscle) -> Double {
        min(max(1 - fatigue(for: muscle), 0), 1)
    }

    /// How ready you are systemically, 0…1.
    public var systemicReadiness: Double {
        min(max(1 - systemic, 0), 1)
    }

    /// The most fatigued joints first. Surfaced because this is the axis a lifter
    /// cannot easily self-assess: a nagging shoulder builds over weeks.
    public var jointsByStress: [(joint: Joint, stress: Double)] {
        joint
            .map { (joint: $0.key, stress: $0.value) }
            .sorted { $0.stress > $1.stress }
    }

    /// Nothing trained, nothing owed.
    public static func fresh(asOf date: Date) -> FatigueState {
        FatigueState(muscle: [:], systemic: 0, joint: [:], asOf: date)
    }
}

/// The recovery model: what training costs, and how that cost decays.
///
/// Three axes decaying independently, because one number cannot represent them.
/// Per-muscle fatigue explains why you should not squat again tomorrow. Systemic
/// fatigue explains why a day of heavy squats and deadlifts leaves you unable to
/// do *anything* well. Joint stress explains why your shoulders ache after six
/// weeks of productive pressing, which neither of the other two can see — and
/// which is the failure mode of a purely per-muscle model like Fitbod's.
///
/// Every number below is a population-level starting point, exposed as a tunable
/// rather than buried, and checkable against reported session RPE via
/// ``RecoveryProfile/recalibrated(comparing:rate:)``.
public enum FatigueModel {
    // MARK: Tunables

    /// Effective-set load at which an axis reads about 63% fatigued.
    ///
    /// Fatigue has to saturate: ten hard sets is not "ten units" of fatigue on a
    /// 0…1 scale, and linear accumulation would peg every axis at 1.0 after one
    /// session and stay there. See ``saturate(_:)``.
    public static let saturationSets: Double = 8

    /// Floor on how much a set's intensity can discount its fatigue cost.
    ///
    /// A set of 20 to failure is genuinely fatiguing even though the load is light,
    /// so intensity modulates cost rather than dominating it. Without a floor, high
    /// rep work would look free.
    public static let intensityFloor: Double = 0.5

    // MARK: Primitives

    /// Exponential decay: what fraction of `initial` remains after `hours`.
    ///
    /// Half-life rather than a linear "recovered after 48 h" rule because recovery
    /// is not linear and, more practically, because a linear model produces a cliff
    /// edge where a muscle is 100% fatigued one hour and 0% the next.
    ///
    /// Returns 0 rather than a NaN or a negative for nonsense inputs. A NaN here
    /// would propagate into every readiness figure in the app.
    public static func decayed(
        _ initial: Double,
        hours: Double,
        halfLifeHours: Double
    ) -> Double {
        guard initial.isFinite, initial > 0 else { return 0 }
        guard hours.isFinite, halfLifeHours.isFinite, halfLifeHours > 0 else { return 0 }
        guard hours > 0 else { return initial }

        let remaining = initial * pow(0.5, hours / halfLifeHours)
        return remaining.isFinite ? max(0, remaining) : 0
    }

    /// Map an unbounded effective-set load onto 0…1.
    ///
    /// `1 − e^(−load/saturation)`: monotonic, smooth, asymptotic to 1, and never
    /// negative — so the result is always a legal fatigue value no matter how much
    /// work is thrown at it.
    public static func saturate(_ load: Double) -> Double {
        guard load.isFinite, load > 0 else { return 0 }
        let value = 1 - exp(-load / saturationSets)
        return min(max(value, 0), 1)
    }

    /// Fatigue cost multiplier for one set, 0…1.
    ///
    /// Two factors, deliberately distinct. ``SetRecord/effort`` is proximity to
    /// failure, from reps in reserve. Intensity is load relative to max, inferred
    /// from rep count. They come apart: a triple with 3 in reserve is heavy but
    /// easy, a set of 20 to failure is light but brutal, and a model using only one
    /// of them mis-prices both.
    public static func cost(of set: SetRecord) -> Double {
        let intensity = OneRepMax.intensityFraction(for: set)
        let scaled = intensityFloor + (1 - intensityFloor) * intensity
        let value = set.effort * scaled
        return value.isFinite ? min(max(value, 0), 1) : 0
    }

    // MARK: State

    /// Fatigue state at `date`, given training history.
    ///
    /// Each set's contribution decays by its own axis's half-life from the moment
    /// it was performed, then the decayed contributions are summed and saturated.
    /// Sets logged in the future relative to `date` are ignored, so asking for a
    /// past state gives an honest answer rather than one contaminated by later
    /// workouts.
    /// - Parameter selfReportedMultiplier: scales accumulated fatigue before it is
    ///   saturated, from the user's daily self-report. 1.0 means no report, and
    ///   therefore no adjustment. Applied *before* saturation so the result stays
    ///   inside 0…1 by construction rather than needing another clamp — and so a poor
    ///   report cannot push an already-saturated axis past 1.
    ///
    ///   The app measures nothing about your body, so if you slept badly or are ill,
    ///   this is the channel that says so.
    /// - Parameter recentTraining: training from before the log began, as remembered
    ///   in the first-launch questions. Counted as ``RecentTraining/assumedSets`` on
    ///   each muscle, fading on the muscle's own half-life like a logged set. Muscle
    ///   only: nobody remembers which joints a session loaded.
    /// - Parameter outsideWorkouts: runs, rides and other workouts from Apple Health
    ///   that BodVod did not log, counted at
    ///   ``OutsideWorkoutKind/muscleSetsPerHalfHour`` and fading like a logged set
    ///   from when they ended. Muscle and whole body only, for the same reason.
    public static func state(
        at date: Date,
        sessions: [WorkoutSession],
        catalog: ExerciseCatalog,
        recovery: RecoveryProfile = .default,
        selfReportedMultiplier: Double = 1.0,
        recentTraining: RecentTraining? = nil,
        outsideWorkouts: [OutsideWorkout] = []
    ) -> FatigueState {
        var muscleLoad: [Muscle: Double] = [:]
        var systemicLoad: Double = 0
        var jointLoad: [Joint: Double] = [:]

        if let recentTraining {
            let hours = date.timeIntervalSince(recentTraining.trainedOn) / 3600
            if hours >= 0 {
                for muscle in recentTraining.muscles {
                    muscleLoad[muscle, default: 0] += decayed(
                        RecentTraining.assumedSets,
                        hours: hours,
                        halfLifeHours: recovery.halfLifeHours(for: muscle)
                    )
                }
            }
        }

        for session in sessions {
            for (entry, set) in session.completedSets {
                let performed = set.completedAt ?? session.endedAt ?? session.startedAt
                let hours = date.timeIntervalSince(performed) / 3600
                guard hours >= 0 else { continue }
                guard let exercise = catalog.exercise(id: entry.exerciseID) else { continue }

                let cost = cost(of: set)
                guard cost > 0 else { continue }

                // Per-muscle. Uses `fatigueCredit`, which unlike `setCredit`
                // includes stabilisers: bracing your trunk under a heavy bar is
                // tiring even though it builds nothing.
                for contribution in exercise.contributions {
                    let credit = exercise.fatigueCredit(for: contribution.muscle)
                    guard credit > 0 else { continue }
                    muscleLoad[contribution.muscle, default: 0] += decayed(
                        credit * cost,
                        hours: hours,
                        halfLifeHours: recovery.halfLifeHours(for: contribution.muscle)
                    )
                }

                // Whole-body.
                systemicLoad += decayed(
                    exercise.systemicCost * cost,
                    hours: hours,
                    halfLifeHours: recovery.systemicHalfLife
                )

                // Per-joint, on the slower curve.
                for (joint, stress) in exercise.jointStress where stress > 0 {
                    jointLoad[joint, default: 0] += decayed(
                        stress * cost,
                        hours: hours,
                        halfLifeHours: recovery.halfLifeHours(for: joint)
                    )
                }
            }
        }

        for workout in outsideWorkouts {
            let hours = date.timeIntervalSince(workout.end) / 3600
            guard hours >= 0 else { continue }
            for (muscle, rate) in workout.kind.muscleSetsPerHalfHour {
                muscleLoad[muscle, default: 0] += decayed(
                    workout.load(perHalfHour: rate),
                    hours: hours,
                    halfLifeHours: recovery.halfLifeHours(for: muscle)
                )
            }
            systemicLoad += decayed(
                workout.load(perHalfHour: workout.kind.systemicSetsPerHalfHour),
                hours: hours,
                halfLifeHours: recovery.systemicHalfLife
            )
        }

        let multiplier = selfReportedMultiplier.isFinite
            ? min(max(selfReportedMultiplier, 0.5), 2.0)
            : 1.0

        return FatigueState(
            muscle: muscleLoad.mapValues { saturate($0 * multiplier) },
            systemic: saturate(systemicLoad * multiplier),
            joint: jointLoad.mapValues { saturate($0 * multiplier) },
            asOf: date
        )
    }

    // MARK: Prediction

    /// Session RPE the model would predict for a session, on the 1–10 scale.
    ///
    /// Compared against what the user actually reported, this is what drives
    /// ``RecoveryProfile/recalibrated(comparing:rate:)``. Built from the systemic
    /// fatigue going *into* the session plus the work done in it: the same workout
    /// performed fresh and performed wrecked should not predict the same number.
    public static func predictedSessionRPE(
        for session: WorkoutSession,
        history: [WorkoutSession],
        catalog: ExerciseCatalog,
        recovery: RecoveryProfile = .default
    ) -> Double? {
        let completed = session.completedSets
        guard !completed.isEmpty else { return nil }

        // Fatigue carried in, from everything strictly before this session.
        let priorSessions = history.filter { $0.id != session.id }
        let incoming = state(
            at: session.startedAt,
            sessions: priorSessions,
            catalog: catalog,
            recovery: recovery
        ).systemic

        // Work done in the session itself.
        var load: Double = 0
        for (entry, set) in completed {
            guard let exercise = catalog.exercise(id: entry.exerciseID) else { continue }
            load += exercise.systemicCost * cost(of: set)
        }
        let sessionDemand = saturate(load)

        // Incoming fatigue makes the same work feel harder. Weighted toward the
        // work itself, which is the larger effect.
        let combined = min(max(sessionDemand * 0.7 + incoming * 0.3, 0), 1)
        let rpe = 1 + combined * 9
        return rpe.isFinite ? rpe : nil
    }

    /// Recalibrate a recovery profile against reported session RPE.
    ///
    /// Sessions with no reported RPE are skipped — the point is to learn from what
    /// the user actually told us, not to fill gaps with assumptions.
    public static func recalibrate(
        _ recovery: RecoveryProfile,
        sessions: [WorkoutSession],
        catalog: ExerciseCatalog,
        rate: Double = 0.5
    ) -> RecoveryProfile {
        let samples: [(reportedRPE: Double, predictedRPE: Double)] = sessions.compactMap { session in
            guard let reported = session.sessionRPE else { return nil }
            guard let predicted = predictedSessionRPE(
                for: session, history: sessions, catalog: catalog, recovery: recovery
            ) else { return nil }
            return (reportedRPE: reported, predictedRPE: predicted)
        }
        return recovery.recalibrated(comparing: samples, rate: rate)
    }
}
