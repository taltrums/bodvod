import BodVodCore
import Foundation

/// A plausible training history, generated rather than stored.
///
/// Persistence does not exist yet, so without this every screen would render
/// empty and tell you nothing about whether the engine's output is worth showing.
/// Deliberately *not* random: a fixed seed means the UI looks the same every
/// launch, so a visual change is always something you changed.
///
/// This is scaffolding for looking at the interface. It is not a fixture the
/// engine is tested against — that is what `BodVodTestRunner` is for.
public enum SampleData {
    /// Fixed reference instant so the generated history is stable across launches.
    public static let reference = Date(timeIntervalSince1970: 1_750_000_000)

    /// An upper/lower split repeated over six weeks, progressing sanely.
    ///
    /// Weights climb week over week, reps sit in the productive range, and RIR
    /// drifts down as the loads get heavier — which is what gives the fatigue
    /// model and the progression engine something non-trivial to disagree about.
    public static func history(catalog: ExerciseCatalog, endingAt end: Date = reference)
        -> [WorkoutSession]
    {
        let plan: [(day: Int, ids: [String])] = [
            (0, ["barbell-bench-press", "barbell-row", "dumbbell-shoulder-press",
                 "lat-pulldown", "dumbbell-lateral-raise"]),
            (2, ["barbell-back-squat", "romanian-deadlift", "leg-press",
                 "standing-calf-raise", "plank"]),
            (4, ["dumbbell-incline-bench-press", "pull-up", "seated-cable-row",
                 "dumbbell-curl", "cable-triceps-pushdown"]),
        ]

        var sessions: [WorkoutSession] = []

        for week in 0..<6 {
            for slot in plan {
                // Week 0 is the oldest; the newest session lands two days back so
                // "today" has something to prescribe rather than being mid-workout.
                let daysBack = Double((5 - week) * 7 + (4 - slot.day) + 2)
                let start = end.addingTimeInterval(-daysBack * 24 * 3600)

                var entries: [ExerciseEntry] = []
                for (order, id) in slot.ids.enumerated() {
                    guard let exercise = catalog.exercise(id: id) else { continue }
                    entries.append(
                        entry(for: exercise, order: order, week: week, start: start)
                    )
                }
                guard !entries.isEmpty else { continue }

                sessions.append(
                    WorkoutSession(
                        startedAt: start,
                        endedAt: start.addingTimeInterval(3300),
                        title: slot.day == 2 ? "Lower" : "Upper",
                        entries: entries,
                        bodyweightKg: 78,
                        // Reported effort creeps up across the block, which is
                        // exactly the signal RecoveryProfile.recalibrated consumes.
                        sessionRPE: min(6.0 + Double(week) * 0.5, 9.0),
                        origin: .generated
                    )
                )
            }
        }

        return sessions
    }

    private static func entry(
        for exercise: Exercise,
        order: Int,
        week: Int,
        start: Date
    ) -> ExerciseEntry {
        let range = exercise.suitableRepRange
        let reps = min(range.min + 2, range.max)
        let setCount = exercise.mechanics == .compound ? 4 : 3

        // A believable starting load per style, climbing ~2.5% a week.
        let base: Double = switch exercise.loadStyle {
        case .barbell: exercise.pattern.isLowerBody ? 95 : 65
        case .dumbbellPair: 20
        case .dumbbellSingle: 26
        case .machineStack, .plateLoaded: 70
        case .cable: 35
        case .bodyweightLoadable: 5
        default: 0
        }
        let load = base * pow(1.025, Double(week))
        let weight = exercise.loadStyle.tracksWeight
            ? Mass.roundDown(load, toNearest: 2.5)
            : 0

        var sets: [SetRecord] = []
        // One warmup, so the UI has to prove it excludes them from volume.
        if exercise.mechanics == .compound, weight > 0 {
            sets.append(
                SetRecord(
                    kind: .warmup, reps: 8, weightKg: Mass.roundDown(weight * 0.5, toNearest: 2.5),
                    rir: 5, isCompleted: true,
                    completedAt: start.addingTimeInterval(Double(order) * 420)
                )
            )
        }
        for index in 0..<setCount {
            sets.append(
                SetRecord(
                    kind: .working,
                    reps: reps,
                    weightKg: weight,
                    // Closer to failure as the block wears on and across a session.
                    rir: max(0, 3 - Double(week) * 0.4 - Double(index) * 0.3),
                    isCompleted: true,
                    completedAt: start.addingTimeInterval(Double(order) * 420 + Double(index) * 100)
                )
            )
        }

        return ExerciseEntry(
            exerciseID: exercise.id,
            order: order,
            sets: sets,
            targetRestSeconds: exercise.defaultRestSeconds
        )
    }
}
