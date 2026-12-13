import BodVodCore
import Foundation

// This window includes a month boundary and the US spring clock change.
private let lastWakeDay = CalendarDay(year: 2026, month: 3, day: 10)!

private func historyDate(_ offset: Int, hour: Int = 0) -> Date {
    lastWakeDay.adding(days: offset).at(ClockTime(hour: hour, minute: 0), in: .current)
}

private func watchNight(_ offset: Int, hours: Double = 8) -> SleepNight {
    let end = historyDate(offset, hour: 7)
    let start = end.addingTimeInterval(-hours * 3600)
    return SleepNight(
        day: historyDate(offset), start: start, end: end, stageHours: [.core: hours],
        sources: ["Watch"], segments: [SleepSegment(start: start, end: end, stage: .core)]
    )
}

let lifestyleHistorySuite = TestSuite(
    "Lifestyle history",
    [
        TestCase("overnight HRV only counts samples inside recorded sleep intervals") { t in
            let midnight = historyDate(0)
            func hour(_ offset: Double) -> Date { midnight.addingTimeInterval(offset * 3600) }
            let nights = SleepNight.aggregate([
                SleepSegment(start: hour(-1), end: hour(1), stage: .core),
                SleepSegment(start: hour(1), end: hour(2), stage: .awake),
                SleepSegment(start: hour(2), end: hour(3), stage: .deep),
                SleepSegment(start: hour(4), end: hour(7), stage: .unspecified),
            ], now: hour(12))
            let averages = SleepNight.overnightAverages([
                (hour(-2), 90), (hour(-1), 30), (hour(1), 90), (hour(2), 45),
                (hour(3.5), 90), (hour(4), 60), (hour(5), .nan), (hour(6), 0),
                (hour(6.5), -.infinity), (hour(7), 90),
            ], nights: nights + [watchNight(-1)])
            t.expectEqual(averages, [midnight: 45], "start included, end excluded, no gap or awake values")
            t.expect(SleepNight.overnightAverages([], nights: nights).isEmpty, "no fabricated reading")
        },

        TestCase("the window pairs the prior calendar day with each outcome, including its first day") { t in
            var profile = UserProfile(lifestyleEntries: [
                LifestyleEntry(day: historyDate(-31), habits: [.exercise: false]),
                LifestyleEntry(day: historyDate(-30), habits: [.exercise: true]),
                LifestyleEntry(day: historyDate(-3), habits: [.exercise: false]),
                LifestyleEntry(day: historyDate(-1), habits: [.exercise: true]),
                LifestyleEntry(day: historyDate(0), habits: [.exercise: false, .nap: true]),
            ])
            profile.health = HealthSnapshot(
                readAt: historyDate(0, hour: 12),
                sleepNights: [watchNight(-30), watchNight(-29), watchNight(-2), watchNight(0)]
            )
            let history = LifestyleHistory(profile: profile, through: historyDate(0, hour: 18))
            t.expectEqual(history.days.map(\.day), (-29...0).map { historyDate($0) })
            t.expectEqual(history.days.compactMap(\.hours), [8, 8, 8], "missing days kept as gaps")
            let groups = history.comparisons(for: .sleep)
            t.expectEqual(groups.map(\.habit), [.exercise], "today's answers have no following night yet")
            t.expectEqual(groups.first?.yesCount, 2)
            t.expectEqual(groups.first?.noCount, 1)
        },

        TestCase("five valid answers in each group unlock averages, with independent counts per metric") { t in
            let custom = LifestyleHabit(customName: "Read a book")!
            var entries: [LifestyleEntry] = []
            var nights: [SleepNight] = []
            for offset in -9...0 {
                let yes = offset.isMultiple(of: 2)
                var answers: [LifestyleHabit: Bool] = [custom: yes]
                if offset != -9 { answers[.alcohol] = yes }
                entries.append(LifestyleEntry(day: historyDate(offset - 1), habits: answers))
                nights.append(watchNight(offset, hours: yes ? 8 : 6))
            }
            entries.append(LifestyleEntry(day: historyDate(-11), habits: [custom: true]))
            var profile = UserProfile(
                readinessReports: [ReadinessReport(day: historyDate(-1), feeling: 4)],
                lifestyleEntries: entries
            )
            profile.health = HealthSnapshot(
                readAt: historyDate(0, hour: 12), sleepNights: nights, hrvMs: 44,
                overnightHRV: [historyDate(0): 38, historyDate(-1): 45, historyDate(-10): 50],
                dailyRestingHeartRate: [historyDate(0): 60, historyDate(-1): .nan, historyDate(-2): 0]
            )
            let history = LifestyleHistory(profile: profile, through: historyDate(0))
            let sleep = history.comparisons(for: .sleep)
            t.expectEqual(sleep.map(\.habit), [custom, .alcohol], "ready comparison first")
            t.expectEqual(sleep.first?.yesCount, 5, "answer with no sleep excluded")
            t.expectEqual(sleep.first?.noCount, 5)
            t.expectEqual(sleep.first?.averages?.yes, 8)
            t.expectEqual(sleep.first?.averages?.no, 6)
            t.expectEqual(sleep.last?.yesCount, 5)
            t.expectEqual(sleep.last?.noCount, 4, "omission is not a no")
            t.expect(sleep.last?.averages == nil, "withhold both averages below threshold")

            func counts(_ metric: LifestyleMetric) -> [Int] {
                guard let group = history.comparisons(for: metric).first(where: { $0.habit == custom })
                else { return [] }
                return [group.yesCount, group.noCount]
            }
            t.expectEqual(counts(.hrv), [1, 1], "no daily HRV substitution or HRV without sleep")
            t.expectEqual(counts(.restingHeartRate), [1, 0], "invalid measurements excluded")
            t.expectEqual(counts(.readiness), [0, 1], "only actual check-ins")
        },

        TestCase("manual sleep replaces only the matching watch night and clearing it restores Health") { t in
            let now = historyDate(0, hour: 12)
            let end = historyDate(0, hour: 6)
            let manual = ManualSleep(start: end.addingTimeInterval(-4 * 3600), end: end)!
            let snapshot = HealthSnapshot(
                readAt: now, sleepNights: [watchNight(0)], hrvMs: 48, restingHeartRate: 58,
                overnightHRV: [historyDate(0): 46], dailyRestingHeartRate: [historyDate(0): 57]
            )
            var profile = UserProfile(lifestyleEntries: [LifestyleEntry(day: now, manualSleep: manual)])
            t.expectEqual(profile.readinessInputs(on: now)?.sleepHours, 4, "manual alone")
            t.expectEqual(profile.healthReadiness(on: now)?.feeling, 1)
            profile.health = HealthSnapshot(readAt: historyDate(-1), hrvMs: 99)
            t.expect(profile.readinessInputs(on: now)?.hrvMs == nil, "stale readings excluded")
            profile.health = snapshot
            let day = LifestyleDay(day: now, profile: profile)
            t.expectEqual(day.start, manual.start)
            t.expectEqual(day.end, manual.end)
            t.expectEqual(day.hours, 4)
            t.expect(day.night == nil && day.overnightHRV == nil, "watch details hidden")
            t.expectEqual(day.restingHeartRate, 57, "daily reading preserved")
            let inputs = profile.readinessInputs(on: now)
            t.expectEqual(inputs?.sleepHours, 4)
            t.expectEqual(inputs?.hrvMs, 48)
            t.expectEqual(inputs?.restingHeartRate, 58)
            t.expect(profile.readinessInputs(on: historyDate(1)) == nil, "no carryover")
            t.expectEqual(profile.health, snapshot, "original Health data preserved")
            profile.lifestyleEntries = []
            t.expectEqual(profile.readinessInputs(on: now), snapshot)
            t.expectEqual(LifestyleDay(day: now, profile: profile).overnightHRV, 46)
            t.expectEqual(profile.healthReadiness(on: now)?.feeling, 4)
        },

        TestCase("a manual entry saved abroad stays attached to its original calendar date") { t in
            var abroad = Calendar(identifier: .gregorian)
            let offset = TimeZone.current.secondsFromGMT(for: historyDate(0)) >= 0 ? -12 : 14
            abroad.timeZone = TimeZone(secondsFromGMT: offset * 3600)!
            let end = lastWakeDay.at(ClockTime(hour: offset < 0 ? 18 : 6, minute: 0), in: abroad)
            t.expect(CalendarDay(end, calendar: .current) != lastWakeDay, "different local date")
            let sleep = ManualSleep(start: end.addingTimeInterval(-7 * 3600), end: end, timeZone: abroad.timeZone)
            let entry = LifestyleEntry(day: historyDate(0), manualSleep: sleep)
            let saved = try JSONEncoder().encode(entry)
            let restored = try JSONDecoder().decode(LifestyleEntry.self, from: saved)
            let profile = UserProfile(lifestyleEntries: [
                LifestyleEntry(day: historyDate(-1), habits: [.travel: true]), restored,
            ])
            let history = LifestyleHistory(profile: profile, through: historyDate(0, hour: 12))
            t.expectEqual(history.days.last?.hours, 7)
            t.expectEqual(history.comparisons(for: .sleep).first?.yesCount, 1)
            t.expectEqual(profile.readinessInputs(on: historyDate(0))?.sleepHours, 7)
            t.expect(profile.readinessInputs(on: end) == nil, "never moved to a different date")
        },
    ]
)
