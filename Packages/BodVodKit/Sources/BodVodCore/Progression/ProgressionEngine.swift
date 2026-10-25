import Foundation

/// What happened the last time an exercise was trained.
public struct LastPerformance: Sendable, Hashable {
    public let date: Date
    /// Completed working sets, warmups already excluded.
    public let sets: [SetRecord]
    /// Heaviest completed working weight.
    public let topSetWeightKg: Double
    /// Fewest reps achieved across the working sets — the binding constraint for
    /// double progression, since finishing three sets of 8 and one of 5 is not
    /// finishing the range.
    public let minReps: Int
    /// Mean reps in reserve across sets that recorded it. `nil` when none did.
    public let meanRIR: Double?

    public var setCount: Int { sets.count }
}

extension LastPerformance {
    /// What was lifted, short enough to read mid-workout: "80 kg × 8, 8, 7", or
    /// "80 kg × 8, 8 · 75 kg × 10" when the weight changed, or "8, 8, 7 reps" for a
    /// lift without a weight. Sets that share a weight are grouped while they run on,
    /// so the order they were done in is kept.
    public func setsSummary(tracksWeight: Bool, units: UnitSystem) -> String {
        let reps = { (sets: [SetRecord]) in sets.map { "\($0.reps)" }.joined(separator: ", ") }
        // An unloaded pull-up logged as 0 kg is a bodyweight set, not a 0 kg one.
        guard tracksWeight, sets.contains(where: { $0.weightKg > 0 }) else {
            return reps(sets) + (sets.count == 1 && sets.first?.reps == 1 ? " rep" : " reps")
        }
        // Grouped by the weight as shown, so 80 kg and 80.01 kg read as one.
        var groups: [(weight: String, sets: [SetRecord])] = []
        for set in sets {
            let weight = Mass.formatted(set.weightKg, in: units)
            if groups.last?.weight == weight {
                groups[groups.count - 1].sets.append(set)
            } else {
                groups.append((weight, [set]))
            }
        }
        return groups.map { "\($0.weight) × " + reps($0.sets) }.joined(separator: " · ")
    }
}

/// Turns training history into the next prescription.
///
/// **Double progression, autoregulated by reps in reserve.** Reps climb through
/// the range at a fixed load; when the top of the range is reached *with reps to
/// spare*, load goes up and reps reset to the bottom. The RIR condition is what
/// makes it autoregulation rather than a spreadsheet: hitting 12 reps with 3 left
/// and hitting 12 with nothing left are different outcomes and must not earn the
/// same increase.
///
/// This is what ``SetRecord/rir`` was collected for — "you lifted 80 kg for 8 with
/// 2 left" is what determines whether the load should go up, and a tracker that
/// never asks has to guess.
///
/// Two rules the engine will not break:
///
/// - **Never prescribe a weight that cannot be loaded.** Every load goes through
///   ``PlateMath/nearestLoadable(targetKg:style:profile:)``.
/// - **Never silently prescribe no change.** If the earned increase is smaller
///   than the smallest achievable jump, that is reported as
///   ``ProgressionReason/incrementTooCoarse`` and reps advance instead.
public enum ProgressionEngine {
    /// Extra RIR beyond target that counts as "that was easy" and earns a rep.
    ///
    /// Half a rep rather than zero, so ordinary set-to-set noise in a subjective
    /// estimate does not flip the decision every session.
    public static let easyRIRMargin: Double = 0.5

    /// Fraction of load removed when backing off after missing the rep range.
    ///
    /// Twice the progression rate: undoing a failed jump needs to land you
    /// somewhere you can actually train, not one notch below where you just failed.
    public static let backOffMultiple: Double = 2.0

    // MARK: - Entry point

    /// The next prescription for an exercise.
    ///
    /// - Parameters:
    ///   - exercise: what to prescribe for.
    ///   - history: all known sessions. Sessions after `date` are ignored.
    ///   - profile: the user, for equipment, goal, and experience.
    ///   - catalog: needed to price fatigue and volume from history.
    ///   - recovery: per-user recovery tuning.
    ///   - date: the moment being prescribed for.
    public static func prescribe(
        exercise: Exercise,
        history: [WorkoutSession],
        profile: UserProfile,
        catalog: ExerciseCatalog,
        recovery: RecoveryProfile = .default,
        asOf date: Date
    ) -> Prescription {
        let range = profile.repRange(for: exercise)
        let rest = restSeconds(for: exercise, profile: profile)
        let targetRIR = profile.goal.targetRIR

        guard let last = lastPerformance(of: exercise.id, in: history, before: date) else {
            return firstPrescription(
                exercise: exercise, range: range, rest: rest, targetRIR: targetRIR,
                profile: profile
            )
        }

        // A weight-tracked lift logged at zero or negative load tells us nothing to
        // progress from — it is corrupt history, or someone recording "bar only" as
        // 0. Either way the hold and consolidate paths would carry that zero
        // straight into the prescription, and a prescribed 0 kg reads as "lift
        // nothing". Fall back to asking for a starting load.
        if exercise.loadStyle.tracksWeight,
           !(last.topSetWeightKg.isFinite && last.topSetWeightKg > 0) {
            return firstPrescription(
                exercise: exercise, range: range, rest: rest, targetRIR: targetRIR,
                profile: profile
            )
        }

        // A deload overrides every upward rule. Checked before them, not after,
        // because the whole point is that it can say no.
        let deload = Deload.recommendation(
            for: exercise, history: history, catalog: catalog,
            profile: profile, recovery: recovery, asOf: date
        )
        if deload.isRecommended, let reason = deload.reason {
            return deloadPrescription(
                exercise: exercise, last: last, deload: deload, reason: reason,
                range: range, rest: rest, targetRIR: targetRIR, profile: profile
            )
        }

        // Styles with no loadable weight progress on reps alone: there is no plate
        // to add to a push-up.
        guard exercise.loadStyle.tracksWeight else {
            return bodyweightPrescription(
                exercise: exercise, last: last, range: range, rest: rest,
                targetRIR: targetRIR
            )
        }

        // Unrecorded RIR is assumed on target. That is enough to earn the increase
        // at the top of the rep range — completing the range is the classic
        // double-progression trigger — but not enough to earn an *early* rep, which
        // requires `easyRIRMargin` of headroom on top. So a user who never logs RIR
        // still progresses, just strictly through the rep range.
        let rir = last.meanRIR ?? targetRIR
        let current = last.topSetWeightKg

        // Came in under the range: the load is wrong, not the effort.
        if last.minReps < range.min {
            let reduced = current * (1 - profile.experience.progressionRate * backOffMultiple)
            let weight = PlateMath.nearestLoadable(
                targetKg: reduced, style: exercise.loadStyle, profile: profile.equipment
            )
            return Prescription(
                exerciseID: exercise.id,
                sets: last.setCount,
                reps: range.min,
                repRange: range,
                weightKg: weight,
                targetRIR: targetRIR,
                restSeconds: rest,
                reason: .backOff,
                changeFromLastKg: weight.map { $0 - current }
            )
        }

        // Top of the range, with reps to spare: the increase is earned.
        if last.minReps >= range.max, rir >= targetRIR {
            return increasePrescription(
                exercise: exercise, last: last, range: range, rest: rest,
                targetRIR: targetRIR, profile: profile
            )
        }

        // Top of the range but it was a grind. Repeat before loading up — the reps
        // are there, the headroom is not.
        if last.minReps >= range.max {
            return Prescription(
                exerciseID: exercise.id,
                sets: last.setCount,
                reps: range.max,
                repRange: range,
                weightKg: holdable(current, style: exercise.loadStyle, profile: profile),
                targetRIR: targetRIR,
                restSeconds: rest,
                reason: .consolidate,
                changeFromLastKg: 0
            )
        }

        // Inside the range. Easy enough to earn a rep, or hold and repeat.
        let earnedRep = rir >= targetRIR + easyRIRMargin
        return Prescription(
            exerciseID: exercise.id,
            sets: last.setCount,
            reps: earnedRep ? min(last.minReps + 1, range.max) : last.minReps,
            repRange: range,
            weightKg: holdable(current, style: exercise.loadStyle, profile: profile),
            targetRIR: targetRIR,
            restSeconds: rest,
            reason: earnedRep ? .repProgression : .consolidate,
            changeFromLastKg: 0
        )
    }


    /// The last logged weight, re-checked against the equipment available *now*.
    ///
    /// Carrying a logged load forward looks safe and is not: equipment changes. Log
    /// 60 kg dumbbells at one gym, move to one whose rack stops at 50, and every
    /// hold-the-load path would keep prescribing a weight that does not exist. Snapped
    /// down rather than refused, since the nearest achievable load is still useful
    /// advice.
    private static func holdable(
        _ current: Double,
        style: LoadStyle,
        profile: UserProfile
    ) -> Double? {
        guard style.tracksWeight else { return nil }
        return PlateMath.nearestLoadable(
            targetKg: current, style: style, profile: profile.equipment
        )
    }

    // MARK: - Cases

    /// Earned an increase. The interesting part is what happens when the increase
    /// is smaller than the equipment can express.
    private static func increasePrescription(
        exercise: Exercise,
        last: LastPerformance,
        range: RepRange,
        rest: Int,
        targetRIR: Double,
        profile: UserProfile
    ) -> Prescription {
        let current = last.topSetWeightKg
        let wanted = current * (1 + profile.experience.progressionRate)

        guard let next = nextLoadableAbove(
            current, target: wanted, style: exercise.loadStyle, profile: profile.equipment
        ) else {
            // Nothing heavier exists. Keep progressing on reps rather than
            // pretending the lift is finished.
            return Prescription(
                exerciseID: exercise.id,
                sets: last.setCount,
                reps: min(last.minReps + 1, range.max + 2),
                repRange: range,
                weightKg: holdable(current, style: exercise.loadStyle, profile: profile),
                targetRIR: targetRIR,
                restSeconds: rest,
                reason: .atEquipmentCeiling,
                changeFromLastKg: 0
            )
        }

        // An advanced lifter has earned 1.25% — on a 40 kg lift that is 0.5 kg,
        // while the smallest barbell jump is 2.5 kg. Taking the jump anyway is a 6%
        // increase, which is how a linear program stalls someone in three weeks.
        // Add a rep instead and let the next cycle earn the plate.
        let jump = next - current
        if jump > wanted - current, last.minReps < range.max + 2, jump > smallestMeaningfulJump(
            current: current, profile: profile
        ) {
            return Prescription(
                exerciseID: exercise.id,
                sets: last.setCount,
                reps: last.minReps + 1,
                repRange: range,
                weightKg: holdable(current, style: exercise.loadStyle, profile: profile),
                targetRIR: targetRIR,
                restSeconds: rest,
                reason: .incrementTooCoarse,
                changeFromLastKg: 0
            )
        }

        return Prescription(
            exerciseID: exercise.id,
            sets: last.setCount,
            reps: range.min,
            repRange: range,
            weightKg: next,
            targetRIR: targetRIR,
            restSeconds: rest,
            reason: .earnedIncrease,
            changeFromLastKg: next - current
        )
    }

    /// Nothing logged yet, so there is nothing to progress from.
    ///
    /// Deliberately returns no weight rather than guessing one. The app can ask, or
    /// the user can warm up and find out; inventing a starting load from population
    /// averages is how you hand a beginner a weight that hurts them. The one
    /// exception is a working weight you gave yourself during onboarding: that is
    /// your number, not a guess, so it is used, snapped to what can be loaded.
    private static func firstPrescription(
        exercise: Exercise,
        range: RepRange,
        rest: Int,
        targetRIR: Double,
        profile: UserProfile
    ) -> Prescription {
        Prescription(
            exerciseID: exercise.id,
            sets: 3,
            reps: range.midpoint,
            repRange: range,
            weightKg: FamiliarLifts.takesStartingWeight(exercise)
                ? profile.startingWeightsKg[exercise.id].flatMap {
                    PlateMath.nearestLoadable(
                        targetKg: $0, style: exercise.loadStyle, profile: profile.equipment
                    )
                }
                : nil,
            targetRIR: targetRIR,
            restSeconds: rest,
            reason: .noHistory,
            changeFromLastKg: nil
        )
    }

    private static func deloadPrescription(
        exercise: Exercise,
        last: LastPerformance,
        deload: DeloadRecommendation,
        reason: ProgressionReason,
        range: RepRange,
        rest: Int,
        targetRIR: Double,
        profile: UserProfile
    ) -> Prescription {
        let sets = max(1, Int((Double(last.setCount) * deload.volumeMultiplier).rounded()))
        let weight: Double? = exercise.loadStyle.tracksWeight
            ? PlateMath.nearestLoadable(
                targetKg: last.topSetWeightKg * deload.loadMultiplier,
                style: exercise.loadStyle,
                profile: profile.equipment
            )
            : nil

        return Prescription(
            exerciseID: exercise.id,
            sets: sets,
            reps: min(max(last.minReps, range.min), range.max),
            repRange: range,
            // A deload must never *raise* the load, even if rounding would.
            weightKg: weight.map { min($0, last.topSetWeightKg) },
            targetRIR: targetRIR + 1, // further from failure on a light week
            restSeconds: rest,
            reason: reason,
            changeFromLastKg: weight.map { min($0, last.topSetWeightKg) - last.topSetWeightKg }
        )
    }

    /// Bodyweight, bands, and timed work: reps are the only axis.
    private static func bodyweightPrescription(
        exercise: Exercise,
        last: LastPerformance,
        range: RepRange,
        rest: Int,
        targetRIR: Double
    ) -> Prescription {
        let rir = last.meanRIR ?? targetRIR
        let earnedRep = rir >= targetRIR + easyRIRMargin
        return Prescription(
            exerciseID: exercise.id,
            sets: last.setCount,
            // Unlike loaded work, reps are allowed past the range's top: there is
            // no plate to add once you can do 20 push-ups.
            reps: earnedRep ? last.minReps + 1 : last.minReps,
            repRange: range,
            weightKg: nil,
            targetRIR: targetRIR,
            restSeconds: rest,
            reason: earnedRep ? .repProgression : .consolidate,
            changeFromLastKg: nil
        )
    }

    // MARK: - Helpers

    /// Most recent completed working performance of an exercise strictly before
    /// `date`.
    ///
    /// Ignores sessions at or after `date` so that asking "what should I do on the
    /// 5th" is not answered using the 6th's workout.
    public static func lastPerformance(
        of exerciseID: String,
        in history: [WorkoutSession],
        before date: Date
    ) -> LastPerformance? {
        var candidates: [(date: Date, sets: [SetRecord])] = []

        for session in history {
            for entry in session.entries where entry.exerciseID == exerciseID {
                let performed = entry.completedWorkingSets.filter { set in
                    let when = set.completedAt ?? session.endedAt ?? session.startedAt
                    return when < date
                }
                guard !performed.isEmpty else { continue }
                let when = performed.compactMap(\.completedAt).max()
                    ?? session.endedAt ?? session.startedAt
                candidates.append((date: when, sets: performed))
            }
        }

        guard let latest = candidates.max(by: { $0.date < $1.date }) else { return nil }

        let reps = latest.sets.map(\.reps)
        let recordedRIR = latest.sets.compactMap(\.rir)

        return LastPerformance(
            date: latest.date,
            sets: latest.sets,
            topSetWeightKg: latest.sets.map(\.weightKg).max() ?? 0,
            minReps: reps.min() ?? 0,
            meanRIR: recordedRIR.isEmpty
                ? nil
                : recordedRIR.reduce(0, +) / Double(recordedRIR.count)
        )
    }

    /// Lightest loadable weight strictly heavier than `current`, aiming at
    /// `target`.
    ///
    /// Snapping down to `target` alone is not enough: when the earned increase is
    /// smaller than the smallest increment, rounding lands back on the current
    /// weight and the lifter is told to "progress" to what they already lifted.
    /// This walks up in increments until the weight actually changes.
    static func nextLoadableAbove(
        _ current: Double,
        target: Double,
        style: LoadStyle,
        profile: EquipmentProfile
    ) -> Double? {
        guard current.isFinite, target.isFinite else { return nil }

        if let snapped = PlateMath.nearestLoadable(
            targetKg: target, style: style, profile: profile
        ), snapped > current + 0.0001 {
            return snapped
        }

        let step = profile.smallestIncrementKg(for: style)
        guard step > 0 else { return nil }

        // Bounded: a couple of dozen increments is far more than any real jump, and
        // an unbounded loop against a misconfigured profile would never terminate.
        var probe = max(target, current) + step
        for _ in 0..<32 {
            if let snapped = PlateMath.nearestLoadable(
                targetKg: probe, style: style, profile: profile
            ), snapped > current + 0.0001 {
                return snapped
            }
            probe += step
        }
        return nil
    }

    /// Jump size above which taking the increment would be a bigger step than the
    /// lifter has earned.
    ///
    /// Expressed as a fraction of current load rather than an absolute, because
    /// 2.5 kg is trivial on a 200 kg deadlift and brutal on a 20 kg curl.
    private static func smallestMeaningfulJump(
        current: Double,
        profile: UserProfile
    ) -> Double {
        // Allow a jump up to twice the earned increase before preferring a rep.
        current * profile.experience.progressionRate * 2
    }

    /// Rest between sets, scaled by the user's goal and, when given, gender.
    static func restSeconds(for exercise: Exercise, profile: UserProfile) -> Int {
        let scaled = Double(exercise.defaultRestSeconds) * profile.restMultiplier
        return max(15, Int(scaled.rounded()))
    }
}
