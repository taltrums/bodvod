import BodVodCore
import Foundation

private let arcCalendar: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = .current
    return calendar
}()

private func arcDate(_ day: Int, month: Int = 12, year: Int = 2026) -> Date {
    arcCalendar.date(from: DateComponents(year: year, month: month, day: day, hour: 12))!
}

private func arcWorkout(_ day: Int, kind: SetKind = .working, finished: Bool = true) -> WorkoutSession {
    let date = arcDate(day)
    return WorkoutSession(
        startedAt: date,
        endedAt: finished ? date.addingTimeInterval(1800) : nil,
        entries: [ExerciseEntry(exerciseID: "test", order: 0, sets: [
            SetRecord(kind: kind, reps: 8, weightKg: 40, isCompleted: true)
        ])]
    )
}

let heroArcSuite = TestSuite("Hero arc", [
    TestCase("distinct days only, exclude future, active and warm-up-only work") { t in
        let sessions = [arcWorkout(1), arcWorkout(1), arcWorkout(2, kind: .warmup),
                        arcWorkout(3, finished: false), arcWorkout(6), arcWorkout(4)]
        let arc = HeroArc.build(sessions: sessions, profile: UserProfile(),
                                asOf: arcDate(5), calendar: arcCalendar)
        t.expectEqual(arc.clearedDays, 2, "two genuine days")
        t.expectEqual(arc.xp, 160, "80 XP per day, never per set or session")
        t.expectEqual(arc.chapters.count, 5, "31-day month")
    },
    TestCase("rest is valid progress; check-in and boss awards do not stack repeatedly") { t in
        let profile = UserProfile(daysPerWeek: 2, readinessReports: [
            ReadinessReport(day: arcDate(1), feeling: 2, isRestDay: true),
            ReadinessReport(day: arcDate(2), feeling: 3),
            ReadinessReport(day: arcDate(7), feeling: 2, isRestDay: true)
        ])
        let arc = HeroArc.build(sessions: [arcWorkout(2), arcWorkout(2)], profile: profile,
                                asOf: arcDate(3), calendar: arcCalendar)
        t.expectEqual(arc.clearedDays, 2, "recovery plus training")
        t.expectEqual(arc.bossesDefeated, 1, "one gate")
        t.expectEqual(arc.xp, 300, "100+100+100, no future credits")
        t.expect(arc.chapters[0].bossDefeated, "completed boss")
    },
    TestCase("calendar rest suggestion requires a deliberate rest check-in") { t in
        let date = arcDate(4)
        let weekday = CalendarDay(date, calendar: arcCalendar).weekday
        let schedule = TrainingSchedule(usualWeekdays: [weekday == 7 ? 1 : weekday + 1])
        let profile = UserProfile(daysPerWeek: 1, readinessReports: [
            ReadinessReport(day: date, feeling: 3)
        ], schedule: schedule)
        let arc = HeroArc.build(sessions: [], profile: profile, asOf: date, calendar: arcCalendar)
        t.expect(arc.todayQuest?.recovery == true, "show recovery")
        t.expect(arc.todayQuest?.cleared == false, "no unconfirmed rest credit")
        t.expectEqual(arc.xp, 20, "check-in only")
    },
    TestCase("short months, leap days, and new months are bounded") { t in
        let feb = HeroArc.build(sessions: [], profile: UserProfile(),
                                asOf: arcDate(28, month: 2, year: 2027), calendar: arcCalendar)
        t.expectEqual(feb.chapters.count, 4, "no phantom days")
        let leap = HeroArc.build(sessions: [], profile: UserProfile(daysPerWeek: 7),
                                 asOf: arcDate(29, month: 2, year: 2028), calendar: arcCalendar)
        t.expectEqual(leap.chapters.last?.days.count, 1, "one finale day")
        t.expectEqual(leap.chapters.last?.target, 1, "achievable short chapter")
        let jan = HeroArc.build(sessions: [arcWorkout(31)], profile: UserProfile(),
                                asOf: arcDate(1, month: 1, year: 2027), calendar: arcCalendar)
        t.expectEqual(jan.xp, 0, "previous month does not count")
    }
])
