import Foundation

/// Warm-up sets for heavy lifts: a few lighter sets that build up to the working
/// weight.
///
/// Only where they earn their place — a compound lift, loaded heavily enough that
/// starting cold means starting at the hardest set of the day — and only when nothing
/// earlier in the session has already worked its main muscles, since a lifter who has
/// just benched does not need to warm up again for an incline press.
///
/// Warm-ups never count toward weekly volume, fatigue, or records: that is already
/// how ``SetKind/warmup`` is treated everywhere, so adding them changes nothing the
/// engine measures.
public enum WarmUp {
    /// One build-up set: a fraction of the working weight, for some reps.
    public struct Step: Sendable, Hashable {
        public let fraction: Double
        public let reps: Int
    }

    /// Barbell lifts: after the empty bar, three steps, fewer reps as the weight
    /// climbs, so the build-up primes rather than tires.
    public static let barbellSteps = [
        Step(fraction: 0.4, reps: 5), Step(fraction: 0.6, reps: 3), Step(fraction: 0.8, reps: 2),
    ]
    /// Dumbbells and machines need less: two steps.
    public static let shortSteps = [Step(fraction: 0.5, reps: 6), Step(fraction: 0.75, reps: 3)]
    /// Reps with the empty bar before the first step of a barbell lift.
    public static let emptyBarReps = 10
    /// Rest after a warm-up set. Short, because it is not meant to be hard.
    public static let restSeconds = 60

    /// Working weights, above the bar for barbell lifts, from which a lift counts as
    /// heavy. Below them the first working set already is the warm-up.
    public static let barbellThresholdKg = 20.0
    public static let machineThresholdKg = 40.0
    /// Per hand.
    public static let dumbbellThresholdKg = 15.0

    /// Whether a lift at this working weight gets warm-up sets at all.
    public static func isHeavy(
        _ exercise: Exercise, workingWeightKg: Double, equipment: EquipmentProfile
    ) -> Bool {
        guard exercise.mechanics == .compound, workingWeightKg.isFinite else { return false }
        switch exercise.loadStyle {
        case .barbell:
            return workingWeightKg >= equipment.barbellKg + barbellThresholdKg
        case .plateLoaded, .machineStack:
            return workingWeightKg >= machineThresholdKg
        case .dumbbellPair, .dumbbellSingle:
            return workingWeightKg >= dumbbellThresholdKg
        case .cable, .bodyweight, .bodyweightLoadable, .band, .timeOrDistance:
            return false
        }
    }

    /// The warm-up sets for one lift, lightest first, not yet done. Empty when the
    /// lift is not heavy.
    ///
    /// Every weight is one you can make: the heaviest your bar and plates, dumbbells,
    /// or pin stack can put together at or under each step — the same rule every
    /// prescribed weight follows. A step that lands on the one before it, or within an
    /// increment of the working weight, is dropped rather than repeated.
    public static func sets(
        for exercise: Exercise, workingWeightKg: Double, equipment: EquipmentProfile
    ) -> [SetRecord] {
        guard isHeavy(exercise, workingWeightKg: workingWeightKg, equipment: equipment) else {
            return []
        }
        let increment = equipment.smallestIncrementKg(for: exercise.loadStyle)
        let isBarbell = exercise.loadStyle == .barbell

        var sets: [SetRecord] = []
        var previous = 0.0
        if isBarbell, equipment.barbellKg > 0 {
            sets.append(
                SetRecord(kind: .warmup, reps: emptyBarReps, weightKg: equipment.barbellKg)
            )
            previous = equipment.barbellKg
        }

        for step in isBarbell ? barbellSteps : shortSteps {
            let target = workingWeightKg * step.fraction
            guard let weight = PlateMath.nearestLoadable(
                targetKg: target, style: exercise.loadStyle, profile: equipment
            ) else { continue }
            // Never heavier than the step — a rack with nothing that light offers its
            // lightest dumbbell, which would tire rather than warm — heavier than the set
            // before it, and at least an increment short of the working weight.
            guard weight <= target + 0.001,
                  weight > previous + 0.001,
                  weight < workingWeightKg - max(increment, 0.5) + 0.001
            else { continue }
            sets.append(SetRecord(kind: .warmup, reps: step.reps, weightKg: weight))
            previous = weight
        }
        return sets
    }
}

extension WorkoutSession {
    /// Warm-ups for every heavy lift whose main muscles nothing earlier in the session
    /// has worked — see ``WarmUp``.
    public mutating func addWarmUps(catalog: ExerciseCatalog, equipment: EquipmentProfile) {
        for entryID in orderedEntries.map(\.id) {
            addWarmUps(toEntry: entryID, catalog: catalog, equipment: equipment)
        }
    }

    /// Warm-ups for one exercise: only when it is heavy, its main muscles have not all
    /// been worked already this session — as a main or a helper muscle, so a bench
    /// press warms the upper chest for the incline press after it — and it has neither
    /// warm-ups nor a logged set yet, so asking twice never doubles them.
    public mutating func addWarmUps(
        toEntry entryID: UUID, catalog: ExerciseCatalog, equipment: EquipmentProfile
    ) {
        guard let index = entries.firstIndex(where: { $0.id == entryID }),
              let exercise = catalog.exercise(id: entries[index].exerciseID)
        else { return }
        let entry = entries[index]
        guard !entry.sets.contains(where: { $0.kind == .warmup || $0.isCompleted }),
              let working = entry.sets.first?.weightKg
        else { return }

        let warm = Set(
            entries
                .filter { $0.order < entry.order }
                .compactMap { catalog.exercise(id: $0.exerciseID) }
                .flatMap(\.trainedMuscles)
        )
        guard !Set(exercise.primaryMuscles).isSubset(of: warm) else { return }

        let warmUps = WarmUp.sets(for: exercise, workingWeightKg: working, equipment: equipment)
        entries[index].sets.insert(contentsOf: warmUps, at: 0)
    }
}
