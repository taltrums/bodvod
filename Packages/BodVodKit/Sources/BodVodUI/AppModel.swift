import BodVodCore
import Foundation
import Observation

/// One muscle's row in the recovery grid.
public struct MuscleReadout: Identifiable, Sendable {
    public var id: Muscle { muscle }
    public let muscle: Muscle
    /// 0…1, saturated.
    public let fatigue: Double
    /// Effective sets over the trailing week.
    public let weeklySets: Double
    public let landmarks: VolumeLandmarks
    public let status: VolumeStatus
    public let isPriority: Bool
}

/// One exercise's row in the day's plan.
public struct PlannedExercise: Identifiable, Sendable {
    public var id: String { exercise.id }
    public let exercise: Exercise
    public let prescription: Prescription
    public let lastPerformed: Date?
    /// Best estimated 1RM from history, when the lift supports one.
    public let estimate: StrengthEstimate?
    /// How to load the bar, when the lift takes plates.
    public let plates: PlateSolution?
}

/// The root view state.
///
/// This is the translation layer `ARCHITECTURE.md` calls for: the engine returns
/// plain values and knows nothing about observation, so something has to hold the
/// inputs and recompute the derived views when they change. Keeping that here
/// means the engine stays a set of pure functions and this stays the only place
/// that caches anything.
@Observable
@MainActor
public final class AppModel {
    // MARK: Inputs

    public var profile: UserProfile {
        didSet { recompute() }
    }
    public var recovery: RecoveryProfile {
        didSet { recompute() }
    }
    public var sessions: [WorkoutSession] {
        didSet { recompute() }
    }
    /// The instant everything is computed as of. Adjustable so the UI can show
    /// what recovery looks like tomorrow or in three days without waiting.
    public var asOf: Date {
        didSet { recompute() }
    }

    public let catalog: ExerciseCatalog
    /// Why the catalog failed to load, when it did. Surfaced rather than swallowed:
    /// an app that launches with no exercises and no explanation is far worse to
    /// debug than one that can say why.
    public let catalogError: String?

    // MARK: Derived

    public private(set) var fatigue: FatigueState
    public private(set) var readouts: [MuscleReadout] = []
    public private(set) var plan: [PlannedExercise] = []
    /// Recovery profile retuned against reported session RPE, for comparison with
    /// the one actually in use.
    public private(set) var recalibrated: RecoveryProfile

    public init(
        profile: UserProfile = UserProfile(goal: .hypertrophy, experience: .intermediate,
                                           bodyweightKg: 78),
        asOf: Date = SampleData.reference,
        loadSampleHistory: Bool = true
    ) {
        let result = ExerciseCatalog.bundledResult
        catalog = result.catalog
        catalogError = result.error

        self.profile = profile
        self.asOf = asOf
        recovery = RecoveryProfile(profile: profile)
        sessions = loadSampleHistory
            ? SampleData.history(catalog: result.catalog, endingAt: asOf)
            : []

        fatigue = .fresh(asOf: asOf)
        recalibrated = RecoveryProfile(profile: profile)
        recompute()
    }

    // MARK: Recomputation

    /// Recompute everything derived. Cheap enough to do wholesale — the whole
    /// engine is pure functions over a few dozen sessions — and wholesale means
    /// there is no cache-invalidation bug to have.
    private func recompute() {
        fatigue = FatigueModel.state(
            at: asOf, sessions: sessions, catalog: catalog, recovery: recovery
        )
        let weekly = VolumeAccounting.trailingWeek(
            sessions: sessions, catalog: catalog, endingAt: asOf
        )

        readouts = Muscle.displayOrdered.map { muscle in
            let landmarks = VolumeLandmarks.landmarks(
                for: muscle, experience: profile.experience
            )
            let sets = weekly[muscle] ?? 0
            return MuscleReadout(
                muscle: muscle,
                fatigue: fatigue.fatigue(for: muscle),
                weeklySets: sets,
                landmarks: landmarks,
                status: landmarks.status(sets: sets),
                isPriority: profile.priorityMuscles.contains(muscle)
            )
        }

        plan = buildPlan()
        recalibrated = FatigueModel.recalibrate(
            recovery, sessions: sessions, catalog: catalog
        )
    }

    /// The day's plan.
    ///
    /// The generator does not exist yet, so this stands in for it honestly: take
    /// the exercises the most recent session used, and prescribe each one properly
    /// through ``ProgressionEngine``. The prescriptions are real; only the exercise
    /// *selection* is a placeholder, and it is labelled as such in the UI.
    private func buildPlan() -> [PlannedExercise] {
        let recent = sessions
            .filter { $0.startedAt <= asOf }
            .sorted { $0.startedAt > $1.startedAt }

        guard let latest = recent.first else { return [] }

        return latest.exerciseIDs.compactMap { id -> PlannedExercise? in
            guard let exercise = catalog.exercise(id: id) else { return nil }
            let prescription = ProgressionEngine.prescribe(
                exercise: exercise, history: sessions, profile: profile,
                catalog: catalog, recovery: recovery, asOf: asOf
            )
            let last = ProgressionEngine.lastPerformance(
                of: id, in: sessions, before: asOf
            )

            let estimate = last.flatMap { performance in
                OneRepMax.best(
                    sets: performance.sets.map { (set: $0, exercise: exercise) },
                    bodyweightKg: profile.bodyweightKg
                )
            }

            let plates: PlateSolution? = {
                guard exercise.loadStyle.usesPlatesPerSide, let weight = prescription.weightKg
                else { return nil }
                let bar = exercise.loadStyle == .barbell ? profile.equipment.barbellKg : 0
                return PlateMath.solve(
                    targetKg: weight, barKg: bar, plates: profile.equipment.plates
                )
            }()

            return PlannedExercise(
                exercise: exercise,
                prescription: prescription,
                lastPerformed: last?.date,
                estimate: estimate,
                plates: plates
            )
        }
    }

    // MARK: Summary figures

    /// Muscles below their minimum effective volume, worst deficit first. The
    /// generator's hunger signal, shown directly.
    public var underTrained: [MuscleReadout] {
        readouts
            .filter { $0.status == .underMinimum }
            .sorted { $0.landmarks.deficit(sets: $0.weeklySets) > $1.landmarks.deficit(sets: $1.weeklySets) }
    }

    public var overreaching: [MuscleReadout] {
        readouts.filter { $0.status == .overreaching }
    }

    /// Total effective sets across every muscle this week.
    public var weeklySetTotal: Double {
        readouts.reduce(0) { $0 + $1.weeklySets }
    }

    public var sessionsThisWeek: Int {
        let weekAgo = asOf.addingTimeInterval(-7 * 24 * 3600)
        return sessions.count { $0.startedAt > weekAgo && $0.startedAt <= asOf }
    }

    /// The joints carrying the most accumulated stress, worst first.
    public var joints: [(joint: Joint, stress: Double)] {
        fatigue.jointsByStress.filter { $0.stress > 0.01 }
    }

    /// Shift the clock, so recovery can be inspected into the future.
    public func advance(days: Double) {
        asOf = asOf.addingTimeInterval(days * 24 * 3600)
    }

    public func resetClock() {
        asOf = SampleData.reference
    }
}
