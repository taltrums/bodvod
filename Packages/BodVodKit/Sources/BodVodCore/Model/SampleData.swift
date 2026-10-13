import Foundation

/// A plausible training history, generated rather than stored.
///
/// The macOS demo fills an empty log with it, so every screen has something to show.
/// Deliberately *not* random: a fixed seed means the UI looks the same every
/// launch, so a visual change is always something you changed.
///
/// The phone app never adds it. Builds from before 1.0 did, so ``isSample(_:)``
/// recognises those sessions and the phone app removes them when it loads.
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
                        endedAt: start.addingTimeInterval(sampleDuration),
                        title: slot.day == 2 ? "Lower" : "Upper",
                        entries: entries,
                        bodyweightKg: sampleBodyweightKg,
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

    /// Whether a session is one ``history(catalog:endingAt:)`` made.
    ///
    /// Strict on purpose, since a match gets deleted: every detail has to agree,
    /// down to sets ticked off on the sample's exact timetable, which no real
    /// workout keeps to. The store writes dates to the second, hence the slack.
    public static func isSample(_ session: WorkoutSession) -> Bool {
        let slack: TimeInterval = 1.5
        guard session.origin == .generated,
              session.title == "Upper" || session.title == "Lower",
              session.bodyweightKg == sampleBodyweightKg,
              session.notes == nil,
              let ended = session.endedAt,
              abs(ended.timeIntervalSince(session.startedAt) - sampleDuration) <= slack,
              !session.entries.isEmpty
        else { return false }

        return session.entries.allSatisfy { entry in
            !entry.sets.isEmpty && entry.sets.allSatisfy { set in
                guard set.isCompleted, let done = set.completedAt else { return false }
                let offset = done.timeIntervalSince(session.startedAt)
                    - Double(entry.order) * exerciseSpacing
                return setMarks.contains { abs(offset - $0) <= slack }
            }
        }
    }

    private static let sampleBodyweightKg: Double = 78
    private static let sampleDuration: TimeInterval = 3300
    private static let exerciseSpacing: TimeInterval = 420
    /// When each set is ticked off, counted from its exercise's start: the warmup and
    /// first working set at once, then one every 100 seconds.
    private static let setMarks: [TimeInterval] = [0, 100, 200, 300]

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
                    completedAt: start.addingTimeInterval(Double(order) * exerciseSpacing)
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
                    completedAt: start.addingTimeInterval(
                        Double(order) * exerciseSpacing + setMarks[index]
                    )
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
