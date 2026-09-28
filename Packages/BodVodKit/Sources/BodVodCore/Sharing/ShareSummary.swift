import Foundation

/// What a shared workout shows, worked out once from the log so every card style —
/// and the video made from one — tells the same story.
///
/// Workout facts only. Nothing about the person — no bodyweight, no readiness, no
/// notes — because a share leaves the phone and those were never meant to.
public struct ShareSummary: Sendable, Hashable {
    /// One exercise as the card lists it.
    public struct Lift: Identifiable, Sendable, Hashable {
        public let id: String
        public let name: String
        /// Working sets done.
        public let sets: Int
        /// The heaviest working set — heaviest weight, then most reps.
        public let bestReps: Int
        public let bestWeightKg: Double
        /// Whether a weight means anything for it; a plank's best set is its reps.
        public let tracksWeight: Bool
        /// Its share of the workout's volume load, 0…1, for the bar beside it.
        public let volumeShare: Double
    }

    public let title: String
    public let date: Date
    public let durationSeconds: TimeInterval?
    /// Working sets: warm-ups count for nothing, here as everywhere.
    public let workingSets: Int
    public let volumeKg: Double
    /// Exercises with at least one working set done.
    public let exerciseCount: Int
    /// In the order they were done, at most `liftLimit`.
    public let lifts: [Lift]
    /// How many more exercises there were than `lifts` shows.
    public let moreLifts: Int
    /// All-time bests set in this workout that still stand.
    public let records: Int
    /// The muscles that got the most work, most first.
    public let topMuscles: [Muscle]

    /// Most exercises a card lists before "+ 2 more".
    public static let liftLimit = 5
    /// Most muscles a card names.
    public static let muscleLimit = 3

    public init(session: WorkoutSession, catalog: ExerciseCatalog, records: Int) {
        let trimmed = session.title.trimmingCharacters(in: .whitespaces)
        title = trimmed.isEmpty ? "Workout" : trimmed
        date = session.startedAt
        if let duration = session.duration, duration > 0 {
            durationSeconds = duration
        } else {
            durationSeconds = nil
        }
        workingSets = session.completedSets.count
        volumeKg = session.totalVolumeLoadKg
        self.records = max(0, records)

        let total = session.totalVolumeLoadKg
        let ordered = session.orderedEntries.filter { !$0.completedWorkingSets.isEmpty }
        exerciseCount = ordered.count
        lifts = ordered.prefix(Self.liftLimit).map { entry -> Lift in
            let exercise = catalog.exercise(id: entry.exerciseID)
            let working = entry.completedWorkingSets
            let best = working.max { ($0.weightKg, $0.reps) < ($1.weightKg, $1.reps) }
            return Lift(
                id: entry.id.uuidString,
                name: exercise?.name ?? entry.exerciseID,
                sets: working.count,
                bestReps: best?.reps ?? 0,
                bestWeightKg: best?.weightKg ?? 0,
                tracksWeight: exercise?.loadStyle.tracksWeight ?? true,
                volumeShare: total > 0 ? min(max(entry.totalVolumeLoadKg / total, 0), 1) : 0
            )
        }
        moreLifts = max(0, ordered.count - lifts.count)

        var credit: [Muscle: Double] = [:]
        for (entry, _) in session.completedSets {
            guard let exercise = catalog.exercise(id: entry.exerciseID) else { continue }
            for muscle in exercise.trainedMuscles {
                credit[muscle, default: 0] += exercise.setCredit(for: muscle)
            }
        }
        topMuscles = credit
            .filter { $0.value > 0 }
            .sorted {
                $0.value != $1.value
                    ? $0.value > $1.value
                    : $0.key.displayName < $1.key.displayName
            }
            .prefix(Self.muscleLimit)
            .map { $0.key }
    }
}

/// The count-up every card plays: numbers rise to their value and bars grow, then
/// hold. One curve, so the in-app card and the exported video move the same way.
public enum ShareAnimation {
    /// How long the count-up takes.
    public static let countUpSeconds = 1.4

    /// Ease-out cubic: fast at first, settling gently. `t` is clamped to 0…1.
    public static func eased(_ t: Double) -> Double {
        let clamped = t.isFinite ? min(max(t, 0), 1) : 1
        let inverse = 1 - clamped
        return 1 - inverse * inverse * inverse
    }

    /// Progress, 0…1, `seconds` into the animation.
    public static func progress(after seconds: Double) -> Double {
        eased(seconds / countUpSeconds)
    }

    /// A value part-way through its count-up: exactly `target` once `progress` is 1.
    public static func value(_ target: Double, at progress: Double) -> Double {
        progress >= 1 ? target : target * min(max(progress, 0), 1)
    }
}

/// The animated story video: how long, how smooth, and where each frame is in the
/// count-up.
public enum StoryVideo {
    /// 1080 × 1920, a story.
    public static let pixelWidth = 1080
    public static let pixelHeight = 1920
    public static let framesPerSecond = 30
    /// The count-up, then a hold long enough to read.
    public static let seconds = 4.0

    public static var frameCount: Int {
        Int((seconds * Double(framesPerSecond)).rounded())
    }

    /// Count-up progress at a frame: rising over the first
    /// ``ShareAnimation/countUpSeconds``, then holding at exactly 1.
    public static func progress(atFrame frame: Int) -> Double {
        let clamped = min(max(frame, 0), frameCount - 1)
        return ShareAnimation.progress(after: Double(clamped) / Double(framesPerSecond))
    }
}
