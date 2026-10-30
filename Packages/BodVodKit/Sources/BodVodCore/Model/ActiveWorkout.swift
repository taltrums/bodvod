import Foundation

// The workout in progress, as it is kept on disk so it outlives the app.
//
// iOS ends an app it has put in the background whenever it wants the memory back. A
// workout held only in memory went with it: you came back from a rest with the phone
// locked to an empty Workout tab and every set to log again. So the workout is saved
// after every change and read back on launch, whatever ended the app: the system, a
// swipe in the app switcher, or a crash. Only you end a workout. One left a long time
// ago still comes back as it was, and asks whether you are carrying on.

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
    /// When it was left for longer than ``longBreak``, while you have not yet said
    /// whether you are carrying on. Kept, so the question is still there if the app
    /// is closed again before it is answered.
    public var leftAt: Date?
    /// When this was saved, which is when anything in it last changed. The real
    /// time, even in the demo, since it measures how long the app was left.
    public var savedAt: Date

    public init(
        session: WorkoutSession,
        pastWorkoutMinutes: Int? = nil,
        missingGear: Set<Equipment> = [],
        swappedOut: Set<String> = [],
        rest: RestPeriod? = nil,
        leftAt: Date? = nil,
        savedAt: Date
    ) {
        self.session = session
        self.pastWorkoutMinutes = pastWorkoutMinutes
        self.missingGear = missingGear
        self.swappedOut = swappedOut
        self.rest = rest
        self.leftAt = leftAt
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
    /// How long a workout can sit untouched before coming back to it asks whether you
    /// are still going.
    ///
    /// Long enough for a rest, a phone call, or a drive between gyms; a night's sleep
    /// is longer. It only asks: the workout is never ended for you, but finishing one
    /// left since yesterday would make it last all night, so saving it as it stood
    /// when you left is offered too.
    public static let longBreak: TimeInterval = 6 * 3600

    /// What to do with a saved workout on launch.
    public enum Restore: Sendable, Equatable {
        /// Carry on with it, as it was.
        case resume(ActiveWorkout)
        /// It is already in history, so there is nothing to put back.
        case discard
    }

    /// What to do with `saved`, read back at `now`.
    ///
    /// Always put back as it was, every set logged in it included, however long ago
    /// it was left — unless it is already in `history`: then it was finished, only
    /// clearing the saved copy did not happen, and it is not put back to be finished
    /// twice. A rest that ran out meanwhile is not shown as one. Left longer than
    /// ``longBreak`` — a clock that has gone backwards counts as no time at all — it
    /// comes back with ``leftAt`` set, so you are asked whether you are carrying on.
    public static func restore(
        _ saved: ActiveWorkout,
        history: [WorkoutSession],
        now: Date
    ) -> Restore {
        if history.contains(where: { $0.id == saved.session.id }) {
            return .discard
        }
        var resumed = saved
        if let rest = saved.rest,
           rest.endsAt <= now || !saved.session.entries.contains(where: { $0.id == rest.entryID })
        {
            resumed.rest = nil
        }
        if resumed.leftAt == nil, now.timeIntervalSince(saved.savedAt) >= longBreak {
            resumed.leftAt = saved.savedAt
        }
        return .resume(resumed)
    }

    /// The workout as it stood when it was left, for history: ended when its last set
    /// was logged, with only the sets done. Offered after a ``longBreak``, so a
    /// workout from yesterday need not last until today.
    public var asItStood: WorkoutSession {
        session.finished(at: endedAt)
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
        return max(lastSet ?? leftAt ?? savedAt, session.startedAt)
    }
}

extension WorkoutStore {
    /// Put a finished workout into history, then clear its saved copy in progress — in
    /// that order, so there is no moment when it is in neither.
    ///
    /// Throws, with the saved copy left as it was, when either step fails: the workout
    /// is still in progress, and finishing can be tried again. Trying again saves the
    /// same session by its id, which replaces rather than adds, so history never holds
    /// it twice.
    public func finishWorkout(_ finished: WorkoutSession) async throws {
        try await save(session: finished)
        try await save(activeWorkout: nil)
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
