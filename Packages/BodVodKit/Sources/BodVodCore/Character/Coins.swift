import Foundation

// Coins unlock more characters. They come only from training and walking, a few at a
// time:
//
//   1 for each day you log a workout,
//   1 more if a workout that day beat one of your records,
//   2 more for each week you train on every day your plan asks for,
//   and, with Apple Health on, 1 for every 10,000 steps.
//
// They are worked out from the log and Health each time, like the character's level,
// so nothing is saved for them and editing a workout corrects them. Steps count from
// the day step coins first read Health, so years of old step history don't arrive at
// once. Only what coins are spent on is kept, in BodVodUI. They can't be bought.

/// The coins your log, and your steps, have earned.
public struct CoinTally: Equatable, Sendable {
    /// Days with at least one completed working set.
    public let workoutDays: Int
    /// Of those, days where a workout beat a record on a lift done before.
    public let recordDays: Int
    /// Weeks with at least as many workout days as the plan asks for.
    public let fullWeeks: Int
    /// Steps from Apple Health since step coins began, 0 with Health off.
    public var steps: Double

    public init(workoutDays: Int, recordDays: Int, fullWeeks: Int, steps: Double = 0) {
        self.workoutDays = workoutDays
        self.recordDays = recordDays
        self.fullWeeks = fullWeeks
        self.steps = steps
    }

    /// Coins from walking: one for each whole 10,000 steps.
    public var stepCoins: Int {
        guard steps.isFinite, steps > 0 else { return 0 }
        return Int((steps / CoinRules.stepsPerCoin).rounded(.down))
    }

    /// Steps left until walking earns the next coin.
    public var stepsToNextCoin: Int {
        let walked = steps.isFinite ? max(0, steps) : 0
        return Int(CoinRules.stepsPerCoin - walked.truncatingRemainder(dividingBy: CoinRules.stepsPerCoin))
    }

    public var earned: Int {
        workoutDays * CoinRules.perWorkoutDay
            + recordDays * CoinRules.perRecordDay
            + fullWeeks * CoinRules.perFullWeek
            + stepCoins
    }

    public static let zero = CoinTally(workoutDays: 0, recordDays: 0, fullWeeks: 0)
}

public enum CoinRules {
    public static let perWorkoutDay = 1
    public static let perRecordDay = 1
    public static let perFullWeek = 2
    /// About 5 coins a week at 7,000 steps a day: a bonus next to training, not a
    /// faster way to unlock characters than training.
    public static let stepsPerCoin = 10_000.0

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
