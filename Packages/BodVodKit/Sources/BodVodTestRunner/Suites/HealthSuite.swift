import BodVodCore
import Foundation

// Apple Health readings: the check-in they suggest, the workouts from other apps they
// count toward recovery, and the strength workout Today asks about.

private let healthCatalog = ExerciseCatalog.bundled
private let healthNow = Date(timeIntervalSince1970: 1_750_000_000)

private func hoursAgo(_ hours: Double) -> Date {
    healthNow.addingTimeInterval(-hours * 3600)
}

private func outside(
    _ kind: OutsideWorkoutKind, endedHoursAgo hours: Double, minutes: Double
) -> OutsideWorkout {
    let end = hoursAgo(hours)
    return OutsideWorkout(
        kind: kind, start: end.addingTimeInterval(-minutes * 60), end: end, source: "Test"
    )
}

let healthSuite = TestSuite(
    "Health",
    [
        TestCase("no readings suggest nothing and change nothing") { t in
            let snapshot = HealthSnapshot(readAt: healthNow)
            t.expect(snapshot.readiness == nil, "no suggestion")
            var profile = UserProfile()
            profile.health = snapshot
            t.expectClose(profile.fatigueMultiplier(on: healthNow), 1.0, "neutral multiplier")
        },

        TestCase("short sleep and a low HRV suggest a rough or wrecked day") { t in
            let short = HealthSnapshot(readAt: healthNow, sleepHours: 5.5)
            t.expectEqual(short.readiness?.feeling, 2, "under 6 hours is one step down")
            let both = HealthSnapshot(
                readAt: healthNow, sleepHours: 5.5, hrvMs: 40, hrvBaselineMs: 60,
                restingHeartRate: 62, restingHeartRateBaseline: 55
            )
            t.expectEqual(both.readiness?.feeling, 1, "at most two steps down")
            let rested = HealthSnapshot(
                readAt: healthNow, sleepHours: 8, hrvMs: 62, hrvBaselineMs: 60
            )
            t.expectEqual(rested.readiness?.feeling, 4, "a full night steps up once")
            t.expect(
                rested.readiness?.reasons.first == "8 h asleep",
                "says what it read: \(rested.readiness?.reasons ?? [])"
            )
        },

        TestCase("the suggestion counts half, and your own answer replaces it") { t in
            var profile = UserProfile()
            profile.health = HealthSnapshot(readAt: healthNow, sleepHours: 4)
            let suggested = profile.fatigueMultiplier(on: healthNow)
            let full = ReadinessReport(day: healthNow, feeling: 1).fatigueMultiplier
            t.expectClose(suggested, 1 + (full - 1) / 2, "half the wrecked multiplier")
            t.expectClose(
                profile.fatigueMultiplier(on: healthNow.addingTimeInterval(2 * 24 * 3600)),
                1.0, "only on the day it was read"
            )
            profile.readinessReports = [ReadinessReport(day: healthNow, feeling: 4)]
            t.expectClose(
                profile.fatigueMultiplier(on: healthNow),
                ReadinessReport(day: healthNow, feeling: 4).fatigueMultiplier,
                "the check-in wins"
            )
        },

        TestCase("health readings are never saved with the profile") { t in
            var profile = UserProfile()
            profile.health = HealthSnapshot(
                readAt: healthNow, sleepHours: 7,
                workouts: [outside(.running, endedHoursAgo: 3, minutes: 30)]
            )
            let data = try JSONEncoder().encode(profile)
            let text = String(decoding: data, as: UTF8.self)
            t.expect(!text.contains("sleep"), "no sleep in the saved profile")
            t.expect(!text.contains("health"), "no health key at all")
            let restored = try JSONDecoder().decode(UserProfile.self, from: data)
            t.expect(restored.health == nil, "reads back without it")
        },

        TestCase("a run from another app tires the legs, not the arms") { t in
            let run = outside(.running, endedHoursAgo: 4, minutes: 45)
            let without = FatigueModel.state(at: healthNow, sessions: [], catalog: healthCatalog)
            let counted = FatigueModel.state(
                at: healthNow, sessions: [], catalog: healthCatalog, outsideWorkouts: [run]
            )
            t.expectGreater(counted.fatigue(for: .quads), without.fatigue(for: .quads), "quads")
            t.expectGreater(counted.systemic, without.systemic, "whole body")
            t.expectClose(counted.fatigue(for: .biceps), 0, "biceps untouched")
            t.expect(counted.fatigue(for: .quads) < 0.4, "a shade, not a ban")
        },

        TestCase("only steps well beyond your usual day count, and only a little") { t in
            let ordinary = HealthSnapshot(
                readAt: healthNow, stepsYesterday: 11_000, stepsBaseline: 8_000
            )
            t.expect(ordinary.extraWalking == nil, "3,000 over usual is an ordinary day")
            let noUsual = HealthSnapshot(readAt: healthNow, stepsYesterday: 25_000)
            t.expect(noUsual.extraWalking == nil, "nothing to compare with")

            var profile = UserProfile()
            profile.health = HealthSnapshot(
                readAt: healthNow, stepsYesterday: 28_000, stepsBaseline: 8_000
            )
            let walks = profile.outsideWorkouts(given: [])
            t.expectEqual(walks.map(\.kind), [.extraWalking], "counted as extra walking")
            t.expect(
                walks.first.map { Calendar.current.isDate($0.end, inSameDayAs: healthNow) } == true,
                "ends at midnight this morning"
            )
            let counted = FatigueModel.state(
                at: healthNow, sessions: [], catalog: healthCatalog, outsideWorkouts: walks
            )
            t.expectGreater(counted.fatigue(for: .calves), 0, "calves")
            t.expectClose(counted.fatigue(for: .biceps), 0, "arms untouched")
            t.expect(counted.fatigue(for: .calves) < 0.3, "a shade, not a ban")
        },

        TestCase("a workout BodVod logged is not counted twice") { t in
            let session = WorkoutSession(
                startedAt: hoursAgo(3), endedAt: hoursAgo(2), title: "Logged"
            )
            let watch = outside(.strength, endedHoursAgo: 2, minutes: 60)
            let run = outside(.running, endedHoursAgo: 30, minutes: 30)
            let snapshot = HealthSnapshot(readAt: healthNow, workouts: [watch, run])
            t.expectEqual(
                snapshot.unlogged(given: [session]).map(\.id), [run.id],
                "the overlapping one is the same workout"
            )
        },

        TestCase("today's unlogged strength workout is asked about once") { t in
            let today = outside(.strength, endedHoursAgo: 1, minutes: 40)
            let short = outside(.strength, endedHoursAgo: 0.5, minutes: 5)
            let run = outside(.running, endedHoursAgo: 0.2, minutes: 30)
            let snapshot = HealthSnapshot(readAt: healthNow, workouts: [today, short, run])
            let asked = snapshot.strengthWorkoutToAsk(
                about: healthNow, sessions: [], answered: []
            )
            // Only when the workout and "now" fall on the same calendar day here.
            if Calendar.current.isDate(today.start, inSameDayAs: healthNow) {
                t.expectEqual(asked?.id, today.id, "the strength workout, not the run")
            }
            t.expect(
                snapshot.strengthWorkoutToAsk(
                    about: healthNow, sessions: [], answered: [today.id]
                ) == nil,
                "answered is not asked again"
            )
        },
    ]
)
