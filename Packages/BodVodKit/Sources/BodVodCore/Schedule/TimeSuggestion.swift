import Foundation

// When you actually start, from the log: a usual time worth suggesting when your
// workouts keep starting at much the same time and it isn't the time you planned.
//
// Plain counting on the phone, so the suggestion can say exactly what it rests on:
// "7 of your last 9 workouts started around 18:30". It stays quiet until there is a
// month or so of training to go on, and it only ever offers; nothing changes until you
// say so.

/// A usual time to suggest, and what it rests on.
public struct UsualTimeSuggestion: Hashable, Sendable {
    /// The time to suggest, to the quarter hour.
    public let time: ClockTime
    /// Workouts that started within ``windowMinutes`` of each other around it.
    public let matching: Int
    /// Workouts counted: the first of each day in the last ``lookbackDays``.
    public let counted: Int

    /// How far back the log is read. Habits change, so older workouts don't count.
    public static let lookbackDays = 56
    /// Fewest workouts to go on.
    public static let minimumWorkouts = 8
    /// The first counted workout is at least this many days ago, so a busy fortnight
    /// isn't taken for a habit.
    public static let minimumSpanDays = 21
    /// Starts this close together, either side of the middle, count as the same time.
    public static let windowMinutes = 45
    /// Share of the counted workouts that must start around the same time.
    public static let minimumShare = 0.7
    /// A usual time this close to the habit is left alone.
    public static let minimumDifferenceMinutes = 60
    /// Days the suggestion stays away after "Not now".
    public static let quietDaysAfterDismissal = 28

    public init(time: ClockTime, matching: Int, counted: Int) {
        self.time = time
        self.matching = matching
        self.counted = counted
    }

    /// The time your workouts usually start, when there is one, whatever is planned.
    ///
    /// Imported workouts are left out: some files carry only the date, which would read
    /// as a run of midnight starts. Times are counted from midnight, so a habit that
    /// straddles it isn't seen as one.
    public static func habit(
        in sessions: [WorkoutSession], today: CalendarDay, calendar: Calendar
    ) -> UsualTimeSuggestion? {
        let oldest = today.adding(days: -lookbackDays)
        var firstByDay: [CalendarDay: Date] = [:]
        for session in sessions {
            if case .imported = session.origin { continue }
            let day = CalendarDay(session.startedAt, calendar: calendar)
            guard day >= oldest, day <= today else { continue }
            firstByDay[day] = min(firstByDay[day] ?? session.startedAt, session.startedAt)
        }
        guard firstByDay.count >= minimumWorkouts,
              let earliest = firstByDay.keys.min(),
              earliest.days(until: today) >= minimumSpanDays
        else { return nil }

        var clock = Calendar(identifier: .gregorian)
        clock.timeZone = calendar.timeZone
        let minutes = firstByDay.values.map { date in
            let parts = clock.dateComponents([.hour, .minute], from: date)
            return (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
        }.sorted()

        // The widest run of starts that fit in one window.
        var best: ArraySlice<Int> = []
        var end = 0
        for start in minutes.indices {
            end = max(end, start)
            while end + 1 < minutes.count, minutes[end + 1] - minutes[start] <= 2 * windowMinutes {
                end += 1
            }
            if end - start + 1 > best.count {
                best = minutes[start...end]
            }
        }
        guard Double(best.count) >= minimumShare * Double(minutes.count) else { return nil }

        let middle = best.count / 2
        let median = best.count % 2 == 1
            ? Double(best[best.startIndex + middle])
            : Double(best[best.startIndex + middle - 1] + best[best.startIndex + middle]) / 2
        let quarter = min(Int((median / 15).rounded()) * 15, 23 * 60 + 45)
        return UsualTimeSuggestion(
            time: ClockTime(minutesSinceMidnight: quarter),
            matching: best.count,
            counted: minutes.count
        )
    }

    /// The habit, when it is worth suggesting as your usual time: there is no usual
    /// time yet, or the one you have is at least ``minimumDifferenceMinutes`` away.
    public static func suggest(
        for schedule: TrainingSchedule,
        sessions: [WorkoutSession],
        today: CalendarDay,
        calendar: Calendar
    ) -> UsualTimeSuggestion? {
        guard let habit = habit(in: sessions, today: today, calendar: calendar) else { return nil }
        if let usual = schedule.usualTime,
           abs(usual.minutesSinceMidnight - habit.time.minutesSinceMidnight) < minimumDifferenceMinutes {
            return nil
        }
        return habit
    }

    /// Whether "Not now" on `dismissed` still keeps the suggestion away on `today`.
    public static func isQuiet(since dismissed: CalendarDay?, today: CalendarDay) -> Bool {
        guard let dismissed else { return false }
        return dismissed.days(until: today) < quietDaysAfterDismissal
    }
}
