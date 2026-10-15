import Foundation

// The character on Today grows with how steadily you train, and eases off slowly when
// you stop. This file decides how far along it is. The drawing lives in BodVodUI.
//
// It is a picture of your log, not of your body: it only knows which days you logged
// working sets, so the wording around it never says more than that.

/// How far along your character is, worked out from the workouts you logged.
public struct TrainingForm: Equatable, Sendable {
    /// 0 at the start, 1 at the top. Moves a little each day, never in jumps.
    public let level: Double
    /// The level a week ago, so the character can show this week's change.
    public let levelAWeekAgo: Double
    /// Workout days in the last four weeks, partly counted for short ones.
    public let recentWorkouts: Double
    /// Workout days the plan asks for in four weeks.
    public let recentTarget: Int

    public enum Trend: Equatable, Sendable {
        case growing, steady, easingOff
    }

    public var trend: Trend {
        let change = level - levelAWeekAgo
        if change > TrainingFormModel.steadyBand { return .growing }
        if change < -TrainingFormModel.steadyBand { return .easingOff }
        return .steady
    }

    public var rank: TrainingRank { TrainingRank(level: level) }

    /// The start: nothing logged yet.
    public static let start = TrainingForm(
        level: 0, levelAWeekAgo: 0, recentWorkouts: 0, recentTarget: 0
    )
}

/// The rank shown next to the character, from E up to S.
public enum TrainingRank: Int, CaseIterable, Comparable, Sendable {
    case e, d, c, b, a, s

    public init(level: Double) {
        let clamped = min(max(level, 0), 1)
        let index = min(Int(clamped * Double(Self.allCases.count)), Self.allCases.count - 1)
        self = Self(rawValue: index) ?? .e
    }

    public var letter: String {
        switch self {
        case .e: "E"
        case .d: "D"
        case .c: "C"
        case .b: "B"
        case .a: "A"
        case .s: "S"
        }
    }

    /// The level this rank starts at.
    public var threshold: Double {
        Double(rawValue) / Double(Self.allCases.count)
    }

    public static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }
}

/// Works out a `TrainingForm` from the log.
///
/// Every day it looks back four weeks and asks how many of the days the plan asks for
/// were trained. That share is where the character is heading. It then moves toward
/// it by at most a small step a day: slowly up, and more slowly still back down. So
/// one big week moves it a little, months of steady training move it a lot, and a
/// week off barely shows.
public enum TrainingFormModel {
    /// How far back each day looks.
    public static let windowDays = 28
    /// The most the level can rise in a day. From the start to the top takes about
    /// four months of training every planned day.
    public static let dailyRise = 1.0 / 120
    /// The most it can fall in a day: half the rise, so a break costs less than it
    /// took to build.
    public static let dailyFall = 1.0 / 240
    /// Working sets that make a day count in full. A shorter workout counts in part.
    public static let fullDaySets = 8
    /// A weekly change smaller than this reads as steady.
    public static let steadyBand = 0.005

    public static func form(
        sessions: [WorkoutSession],
        daysPerWeek: Int,
        asOf: Date,
        calendar: Calendar = .current
    ) -> TrainingForm {
        let today = calendar.startOfDay(for: asOf)
        let target = max(1, min(7, daysPerWeek)) * windowDays / 7

        // Each day's credit, 0...1, from its completed working sets.
        var setsByDay: [Date: Int] = [:]
        for session in sessions where session.startedAt <= asOf {
            let sets = session.entries.reduce(0) { $0 + $1.completedWorkingSets.count }
            guard sets > 0 else { continue }
            setsByDay[calendar.startOfDay(for: session.startedAt), default: 0] += sets
        }
        guard let first = setsByDay.keys.min() else { return .start }

        func credit(_ day: Date) -> Double {
            guard let sets = setsByDay[day] else { return 0 }
            return min(1, Double(sets) / Double(fullDaySets))
        }

        let weekAgo = calendar.date(byAdding: .day, value: -7, to: today) ?? today
        var level = 0.0
        var levelAWeekAgo = 0.0
        var window = 0.0
        var days: [Date] = []
        var day = first
        while day <= today {
            days.append(day)
            window += credit(day)
            if days.count > windowDays {
                window -= credit(days[days.count - windowDays - 1])
            }
            let goal = min(1, window / Double(target))
            if goal > level {
                level = min(goal, level + dailyRise)
            } else {
                level = max(goal, level - dailyFall)
            }
            if day <= weekAgo {
                levelAWeekAgo = level
            }
            guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
            day = next
        }

        return TrainingForm(
            level: level,
            levelAWeekAgo: levelAWeekAgo,
            recentWorkouts: window,
            recentTarget: target
        )
    }
}
