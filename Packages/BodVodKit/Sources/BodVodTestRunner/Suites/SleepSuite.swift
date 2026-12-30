import BodVodCore
import Foundation

private let wakeDay = Calendar.current.startOfDay(for: Date(timeIntervalSince1970: 1_750_000_000))

/// Offsets in hours from midnight on the wake day.
private func reading(
    _ from: Double, _ to: Double, _ stage: SleepStage, source: String = "Watch"
) -> SleepSegment {
    SleepSegment(
        start: wakeDay.addingTimeInterval(from * 3600),
        end: wakeDay.addingTimeInterval(to * 3600), stage: stage, sources: [source]
    )
}

let sleepSuite = TestSuite(
    "Sleep",
    [
        TestCase("watch stages take precedence over duplicate broad sleep records") { t in
            let now = wakeDay.addingTimeInterval(12 * 3600)
            let samples = [
                reading(-1, 7, .unspecified, source: "Ring"),
                reading(-1, 1, .core), reading(-1, 1, .core),
                reading(1, 2, .deep), reading(2, 2.5, .awake), reading(2.5, 4, .rem),
                reading(4, 5, .deep), reading(4, 5, .core, source: "Ring"),
            ]
            let nights = SleepNight.aggregate(samples, now: now)
            t.expectEqual(nights, SleepNight.aggregate(samples.reversed(), now: now), "stable order")
            t.expectEqual(nights.count, 1)
            guard let night = nights.first else { return }
            t.expectEqual(night.day, wakeDay)
            t.expectEqual(night.start, samples[0].start)
            t.expectEqual(night.end, samples[0].end)
            t.expectEqual(night.sources, ["Ring", "Watch"])
            t.expectEqual(night.stageHours, [
                .core: 2, .deep: 1, .awake: 0.5, .rem: 1.5, .unspecified: 3,
            ])
            t.expectEqual(night.segments.map(\.stage), [.core, .deep, .awake, .rem, .unspecified])
            t.expectClose(night.hours, 7.5, "awake time excluded")
            t.expectEqual(HealthSnapshot(readAt: now, sleepNights: nights).readiness?.feeling, 4)
        },

        TestCase("preserves gaps, trims surrounding awake periods and excludes naps") { t in
            let now = wakeDay.addingTimeInterval(20 * 3600)
            let samples = [
                reading(-2, -1, .awake), reading(-1, 3, .core), reading(4, 7, .core),
                reading(7, 7.5, .awake), reading(14, 15, .unspecified),
            ]
            let nights = SleepNight.aggregate(samples, now: now)
            t.expectEqual(nights.count, 1)
            guard let night = nights.first else { return }
            t.expectEqual(night.segments, [samples[1], samples[2]])
            t.expectClose(night.hours, 7, "gap excluded")
            t.expect(night.stageHours[.awake] == nil, "no inferred awake time")
            t.expect(SleepNight.aggregate([samples[4]], now: now).isEmpty, "nap alone")
            let shift = SleepNight.aggregate([reading(9, 16, .unspecified)], now: now)
            t.expectEqual(shift.first?.hours, 7, "main sleep after a night shift")
        },

        TestCase("ignores reversed, awake-only and future intervals and clips at the read time") { t in
            let now = wakeDay.addingTimeInterval(5 * 3600)
            let invalid = [reading(2, 1, .deep), reading(0, 0, .core), reading(6, 8, .rem),
                           reading(1, 2, .awake)]
            t.expect(SleepNight.aggregate(invalid, now: now).isEmpty, "no measured sleep")
            let nights = SleepNight.aggregate(invalid + [reading(3, 7, .core)], now: now)
            t.expectEqual(nights.first?.end, now)
            t.expectEqual(nights.first?.hours, 2)
        },

        TestCase("tonight's partial recordings never supply last night's sleep") { t in
            let now = wakeDay.addingTimeInterval(23 * 3600)
            let partial = reading(22, 23, .core)
            let extended = reading(19, 23, .unspecified)
            t.expect(SleepNight.aggregate([partial], now: now).isEmpty, "short evening sample")
            t.expect(SleepNight.aggregate([extended], now: now).isEmpty, "long evening sample")
            let nights = SleepNight.aggregate([reading(0, 3, .deep), extended], now: now)
            t.expectEqual(nights.first?.hours, 3, "keep the shorter completed night")
        },

        TestCase("multi-day samples cannot join, inflate or mask valid nights") { t in
            let now = wakeDay.addingTimeInterval(10 * 3600)
            let corrupt = [reading(-120, 9, .unspecified), reading(-96, 12, .awake)]
            t.expect(SleepNight.aggregate(corrupt, now: now).isEmpty, "reject invalid spans")
            let valid = [reading(-25, -18, .deep), reading(-1, 7, .core)]
            let nights = SleepNight.aggregate(corrupt + valid, now: now)
            t.expectEqual(nights.map(\.hours), [8, 7])
        },

        TestCase("only the last 30 wake dates are eligible and older nights never set readiness") { t in
            let calendar = Calendar.current
            let now = wakeDay.addingTimeInterval(10 * 3600)
            let samples = (1...32).map { offset in
                let day = calendar.date(byAdding: .day, value: -offset, to: wakeDay)!
                return SleepSegment(
                    start: day.addingTimeInterval(-3600), end: day.addingTimeInterval(7 * 3600),
                    stage: .unspecified, sources: ["My private watch"]
                )
            }
            let nights = SleepNight.aggregate(samples, now: now)
            t.expectEqual(nights.count, 29, "today is missing")
            t.expectEqual(nights.first?.day, calendar.date(byAdding: .day, value: -1, to: wakeDay))
            t.expectEqual(nights.last?.day, calendar.date(byAdding: .day, value: -29, to: wakeDay))
            let snapshot = HealthSnapshot(readAt: now, sleepNights: nights)
            t.expect(!snapshot.isEmpty, "history is available")
            t.expect(snapshot.sleepHours == nil && snapshot.readiness == nil, "no stale suggestion")
            var profile = UserProfile()
            profile.health = snapshot
            let archive = String(decoding: try JSONEncoder().encode(profile), as: UTF8.self)
            t.expect(!archive.contains("My private watch"), "no Health source in profile")
            t.expect(!archive.contains("sleepNights"), "no imported sleep history in profile")
        },

        TestCase("wake days follow local dates and durations follow elapsed time across DST") { t in
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TimeZone(identifier: "America/New_York")!
            for (month, day, expected) in [(3, 8, 7.0), (11, 1, 9.0)] {
                let midnight = calendar.date(from: DateComponents(year: 2026, month: month, day: day))!
                let end = calendar.date(bySettingHour: 7, minute: 0, second: 0, of: midnight)!
                let sleep = SleepSegment(start: midnight.addingTimeInterval(-3600), end: end, stage: .core)
                let nights = SleepNight.aggregate([sleep], now: end, calendar: calendar)
                t.expectEqual(nights.first?.day, midnight)
                t.expectEqual(nights.first?.hours, expected)
            }
        },
    ]
)
