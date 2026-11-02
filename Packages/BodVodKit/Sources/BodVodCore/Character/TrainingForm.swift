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
    /// Days in a row, up to today, the level has stayed at rank S. Holding it long
    /// enough reaches the secret ranks.
    public let daysAtS: Int

    public init(
        level: Double, levelAWeekAgo: Double, recentWorkouts: Double, recentTarget: Int,
        daysAtS: Int = 0
    ) {
        self.level = level
        self.levelAWeekAgo = levelAWeekAgo
        self.recentWorkouts = recentWorkouts
        self.recentTarget = recentTarget
        self.daysAtS = daysAtS
    }

    public enum Trend: Equatable, Sendable {
        case growing, steady, easingOff
    }

    public var trend: Trend {
        let change = level - levelAWeekAgo
        if change > TrainingFormModel.steadyBand { return .growing }
        if change < -TrainingFormModel.steadyBand { return .easingOff }
        return .steady
    }

    public var rank: TrainingRank { TrainingRank(level: level, daysAtS: daysAtS) }

    /// The start: nothing logged yet.
    public static let start = TrainingForm(
        level: 0, levelAWeekAgo: 0, recentWorkouts: 0, recentTarget: 0
    )
}

/// The rank shown next to the character, from E up to S, then three secret ranks
/// for keeping S: S+ after 3 months, S++ after 6 and S+++ after a year. The level
/// tops out at S, so only time held there reaches them, and dropping below S starts
/// that count again.
public enum TrainingRank: Int, CaseIterable, Comparable, Sendable {
    case e, d, c, b, a, s
    case sPlus, sPlusPlus, sPlusPlusPlus

    /// The ranks the level itself reaches, which split it evenly.
    public static let byLevel: [TrainingRank] = [.e, .d, .c, .b, .a, .s]

    public init(level: Double) {
        let clamped = min(max(level, 0), 1)
        let count = Self.byLevel.count
        self = Self.byLevel[min(Int(clamped * Double(count)), count - 1)]
    }

    /// Rank S becomes a secret rank once it has been held long enough.
    public init(level: Double, daysAtS: Int) {
        self.init(level: level)
        guard self == .s else { return }
        if let secret = [Self.sPlusPlusPlus, .sPlusPlus, .sPlus].first(where: { daysAtS >= $0.daysAtS }) {
            self = secret
        }
    }

    /// Days at S a secret rank needs, 0 for the others.
    public var daysAtS: Int {
        switch self {
        case .sPlus: 91
        case .sPlusPlus: 182
        case .sPlusPlusPlus: 365
        default: 0
        }
    }

    public var isSecret: Bool { self > .s }

    public var letter: String {
        switch self {
        case .e: "E"
        case .d: "D"
        case .c: "C"
        case .b: "B"
        case .a: "A"
        case .s: "S"
        case .sPlus: "S+"
        case .sPlusPlus: "S++"
        case .sPlusPlusPlus: "S+++"
        }
    }

    /// The level this rank starts at. The secret ranks share S's.
    public var threshold: Double {
        Double(min(self, .s).rawValue) / Double(Self.byLevel.count)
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
        var daysAtS = 0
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
            daysAtS = TrainingRank(level: level) == .s ? daysAtS + 1 : 0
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
            recentTarget: target,
            daysAtS: daysAtS
        )
    }
}
