import Foundation

/// A monthly training story, separate from the existing character rank and coins.
/// Everything is derived from finished work and check-ins; nothing can be farmed
/// by restarting the app, logging duplicate sessions, or doing extra sets.
public struct HeroArc: Sendable, Equatable {
    public struct Day: Identifiable, Sendable, Equatable {
        public let date: CalendarDay
        public let trained: Bool
        public let checkedIn: Bool
        public let recovery: Bool
        public let recoveryConfirmed: Bool
        public let isFuture: Bool
        public var id: CalendarDay { date }
        public var cleared: Bool { trained || recoveryConfirmed }
        public var xp: Int { (checkedIn ? 20 : 0) + (cleared ? 80 : 0) }
    }

    public struct Chapter: Identifiable, Sendable, Equatable {
        public let index: Int
        public let days: [Day]
        public let target: Int
        public var id: Int { index }
        public var clearedDays: Int { days.filter(\.cleared).count }
        public var bossDefeated: Bool { clearedDays >= target }
        public var xp: Int { days.reduce(0) { $0 + $1.xp } + (bossDefeated ? 100 : 0) }
        public var title: String {
            ["The Forge", "Storm Citadel", "Nightwatch", "Ascension Gate", "Afterglow"][min(index, 4)]
        }
        public var boss: String {
            ["The Iron Warden", "Tempest Sentinel", "The Hollow Knight", "The Apex Guardian", "Final Echo"][min(index, 4)]
        }
        public var symbol: String {
            ["flame.fill", "bolt.shield.fill", "moon.stars.fill", "sparkles", "sun.max.fill"][min(index, 4)]
        }
    }

    public let today: CalendarDay
    public let chapters: [Chapter]
    public var currentChapter: Chapter? { chapters.first { $0.days.contains { $0.date == today } } }
    public var todayQuest: Day? { currentChapter?.days.first { $0.date == today } }
    public var xp: Int { chapters.reduce(0) { $0 + $1.xp } }
    public var clearedDays: Int { chapters.reduce(0) { $0 + $1.clearedDays } }
    public var bossesDefeated: Int { chapters.filter(\.bossDefeated).count }

    /// Calendar-month chapters (days 1–7, 8–14, 15–21, 22–28; a short finale
    /// for longer months). A completed training day or an intentional recovery
    /// check-in clears a node. No extra volume, PR attempt or streak is required.
    /// Use distinct days, exclude future and unfinished sessions, and avoid
    /// retroactively granting rest credit from an edited future schedule.
    public static func build(
        sessions: [WorkoutSession], profile: UserProfile, asOf: Date,
        calendar: Calendar = .current
    ) -> HeroArc {
        let today = CalendarDay(asOf, calendar: calendar)
        let first = CalendarDay(year: today.year, month: today.month, day: 1)!
        let trainedDays = Set(sessions.compactMap { session -> CalendarDay? in
            guard session.startedAt <= asOf, let ended = session.endedAt, ended <= asOf,
                  ended >= session.startedAt,
                  session.entries.contains(where: { !$0.completedWorkingSets.isEmpty })
            else { return nil }
            return CalendarDay(session.startedAt, calendar: calendar)
        })
        let checks = profile.readinessReports.filter { $0.day <= asOf }
        let checkedDays = Set(checks.map { CalendarDay($0.day, calendar: calendar) })
        let recoveryDays = Set(checks.filter(\.isRestDay).map { CalendarDay($0.day, calendar: calendar) })
        var allDays: [Day] = []
        for offset in 0..<31 {
            let date = first.adding(days: offset)
            guard date.month == today.month, date.year == today.year else { break }
            let isFuture = date > today
            let scheduledRest: Bool
            if date == today, let schedule = profile.schedule {
                let plan = schedule.plan(on: date)
                scheduledRest = plan == .notTraining || (schedule.hasUsualWeek && !plan.isTraining)
            } else {
                scheduledRest = false
            }
            let trained = !isFuture && trainedDays.contains(date)
            let checked = !isFuture && checkedDays.contains(date)
            // A scheduled rest day is a recovery quest today, but completing it
            // requires marking rest in the existing check-in, so it survives edits.
            allDays.append(Day(
                date: date, trained: trained, checkedIn: checked,
                recovery: !isFuture && (recoveryDays.contains(date) || (scheduledRest && !trained)),
                recoveryConfirmed: !isFuture && recoveryDays.contains(date), isFuture: isFuture
            ))
        }
        let chapters = stride(from: 0, to: allDays.count, by: 7).map { start in
            let nodes = Array(allDays[start..<min(start + 7, allDays.count)])
            return Chapter(index: start / 7, days: nodes,
                           target: min(nodes.count, max(1, min(7, profile.daysPerWeek))))
        }
        return HeroArc(today: today, chapters: chapters)
    }
}
