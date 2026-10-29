import Foundation

// The workout in progress, as it is kept on disk so it outlives the app.
//
// iOS ends an app it has put in the background whenever it wants the memory back. A
// workout held only in memory went with it: you came back from a rest with the phone
// locked to an empty Workout tab and every set to log again. So the workout is saved
// after every change and read back on launch, and this decides what to do with what
// was read — carry on with it, or, if it was left long ago, put it in history as it
// stood.

/// A workout in progress, with the things that go with it, as saved after each change.
public struct ActiveWorkout: Codable, Sendable, Hashable {
    /// The workout itself: the sets logged so far and the ones still to do.
    public var session: WorkoutSession
    /// How long it lasted, when it is a past workout being logged after the fact.
    public var pastWorkoutMinutes: Int?
    /// Gear said not to be there during this workout, left out of later swaps.
    public var missingGear: Set<Equipment>
    /// Exercises swapped out of this workout, so they are not offered back.
    public var swappedOut: Set<String>
    /// The rest running between sets, if one was.
    public var rest: RestPeriod?
    /// When this was saved, which is when anything in it last changed. The real
    /// time, even in the demo, since it measures how long the app was left.
    public var savedAt: Date

    public init(
        session: WorkoutSession,
        pastWorkoutMinutes: Int? = nil,
        missingGear: Set<Equipment> = [],
        swappedOut: Set<String> = [],
        rest: RestPeriod? = nil,
        savedAt: Date
    ) {
        self.session = session
        self.pastWorkoutMinutes = pastWorkoutMinutes
        self.missingGear = missingGear
        self.swappedOut = swappedOut
        self.rest = rest
        self.savedAt = savedAt
    }
}

/// A rest between sets, and the exercise it follows.
///
/// Tied to an exercise so the timer can sit on that exercise, beside the set to do
/// next, rather than at the top of a screen that has scrolled away from it.
public struct RestPeriod: Codable, Sendable, Hashable {
    /// The exercise whose set started it.
    public var entryID: UUID
    /// When it is up, by the real clock: it is the one thing that counts in real
    /// time, even in the demo.
    public var endsAt: Date
    /// How long it is in all, for its progress bar.
    public var seconds: Int
    /// Why it is longer than prescribed, when it is.
    public var note: String?

    public init(entryID: UUID, endsAt: Date, seconds: Int, note: String? = nil) {
        self.entryID = entryID
        self.endsAt = endsAt
        self.seconds = seconds
        self.note = note
    }
}

extension ActiveWorkout {
    /// How long a workout can sit untouched and still be picked up where it was left.
    ///
    /// Long enough for a rest, a phone call, or a drive between gyms, and too short
    /// for a night's sleep: a workout left since yesterday is over, and carrying on
    /// would make it last all night.
    public static let resumableFor: TimeInterval = 6 * 3600

    /// What to do with a saved workout on launch.
    public enum Restore: Sendable, Equatable {
        /// Carry on with it, as it was.
        case resume(ActiveWorkout)
        /// It was left too long ago to still be going: save this to history.
        case saveToHistory(WorkoutSession)
        /// Nothing to keep: nothing in it was logged, or it is already in history.
        case discard
    }

    /// What to do with `saved`, read back at `now`.
    ///
    /// A workout already in `history` was finished, and only clearing the saved copy
    /// did not happen, so it is not put back to be finished twice. One changed in the
    /// last ``resumableFor`` comes back as it was, with its rest if that is still
    /// running; a clock that has gone backwards counts as no time at all. One left
    /// longer is saved as it stood, if it has a working set done, and otherwise was
    /// never really a workout.
    public static func restore(
        _ saved: ActiveWorkout,
        history: [WorkoutSession],
        now: Date
    ) -> Restore {
        if history.contains(where: { $0.id == saved.session.id }) {
            return .discard
        }
        if now.timeIntervalSince(saved.savedAt) < resumableFor {
            var resumed = saved
            if let rest = saved.rest,
               rest.endsAt <= now || !saved.session.entries.contains(where: { $0.id == rest.entryID })
            {
                resumed.rest = nil
            }
            return .resume(resumed)
        }
        guard !saved.session.completedSets.isEmpty else { return .discard }
        return .saveToHistory(saved.session.finished(at: saved.endedAt))
    }

    /// When a workout saved without being finished can be said to have ended: a past
    /// workout its length after it started, any other when its last set was logged.
    public var endedAt: Date {
        if let minutes = pastWorkoutMinutes {
            return session.startedAt.addingTimeInterval(TimeInterval(minutes * 60))
        }
        let lastSet = session.entries
            .flatMap(\.sets)
            .filter(\.isCompleted)
            .compactMap(\.completedAt)
            .max()
        return max(lastSet ?? savedAt, session.startedAt)
    }
}

extension WorkoutSession {
    /// The workout as it goes into history: ended at `endedAt`, with only the sets
    /// that were done.
    ///
    /// Prescribed-but-never-logged sets are dropped: keeping them would leave
    /// uncompleted sets in history, and every engine accessor filters on
    /// `isCompleted` anyway, so they would be invisible dead weight. An exercise left
    /// with no sets goes too.
    public func finished(at endedAt: Date, sessionRPE: Double? = nil) -> WorkoutSession {
        var session = self
        session.endedAt = endedAt
        session.sessionRPE = sessionRPE
        for index in session.entries.indices {
            session.entries[index].sets.removeAll { !$0.isCompleted }
        }
        session.entries.removeAll { $0.sets.isEmpty }
        return session
    }
}
