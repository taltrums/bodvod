import Foundation

// Coins unlock more characters. They come only from training, a few at a time:
//
//   1 for each day you log a workout,
//   1 more if a workout that day beat one of your records,
//   2 more for each week you train on every day your plan asks for.
//
// They are worked out from the log each time, like the character's level, so nothing
// is saved for them and editing a workout corrects them. Only what they are spent on
// is kept, in BodVodUI. They can't be bought.

/// The coins your log has earned.
public struct CoinTally: Equatable, Sendable {
    /// Days with at least one completed working set.
    public let workoutDays: Int
    /// Of those, days where a workout beat a record on a lift done before.
    public let recordDays: Int
    /// Weeks with at least as many workout days as the plan asks for.
    public let fullWeeks: Int

    public init(workoutDays: Int, recordDays: Int, fullWeeks: Int) {
        self.workoutDays = workoutDays
        self.recordDays = recordDays
        self.fullWeeks = fullWeeks
    }

    public var earned: Int {
        workoutDays * CoinRules.perWorkoutDay
            + recordDays * CoinRules.perRecordDay
            + fullWeeks * CoinRules.perFullWeek
    }

    public static let zero = CoinTally(workoutDays: 0, recordDays: 0, fullWeeks: 0)
}

public enum CoinRules {
    public static let perWorkoutDay = 1
    public static let perRecordDay = 1
    public static let perFullWeek = 2

    /// Counts by day rather than by workout, so splitting one workout in two earns
    /// nothing extra. Weeks follow the calendar's own weeks, and use today's days a
    /// week, so changing the plan changes past weeks too.
    public static func tally(
        sessions: [WorkoutSession],
        recordSessions: Set<UUID>,
        daysPerWeek: Int,
        asOf: Date,
        calendar: Calendar = .current
    ) -> CoinTally {
        var days = Set<Date>()
        var recordDays = Set<Date>()
        for session in sessions where session.startedAt <= asOf {
            guard session.entries.contains(where: { !$0.completedWorkingSets.isEmpty }) else {
                continue
            }
            let day = calendar.startOfDay(for: session.startedAt)
            days.insert(day)
            if recordSessions.contains(session.id) {
                recordDays.insert(day)
            }
        }

        let target = max(1, min(7, daysPerWeek))
        var daysByWeek: [DateComponents: Int] = [:]
        for day in days {
            daysByWeek[calendar.dateComponents([.yearForWeekOfYear, .weekOfYear], from: day), default: 0] += 1
        }

        return CoinTally(
            workoutDays: days.count,
            recordDays: recordDays.count,
            fullWeeks: daysByWeek.values.filter { $0 >= target }.count
        )
    }
}
