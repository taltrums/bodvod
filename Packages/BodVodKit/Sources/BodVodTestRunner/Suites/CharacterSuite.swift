import BodVodCore
import Foundation

// The character on Today. Talha's ask: the change from weak to strong is slow and
// steady and follows how you train, never a jump. These hold the model to that.

private let characterStart = Date(timeIntervalSince1970: 1_750_000_000)

private let utc: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC") ?? .current
    return calendar
}()

private func day(_ index: Int) -> Date {
    characterStart.addingTimeInterval(Double(index) * 24 * 3600)
}

private func workout(on index: Int, sets: Int = 8, kind: SetKind = .working) -> WorkoutSession {
    let records = (0..<sets).map { _ in
        SetRecord(kind: kind, reps: 8, weightKg: 60, isCompleted: true)
    }
    return WorkoutSession(
        startedAt: day(index),
        endedAt: day(index).addingTimeInterval(3600),
        entries: [ExerciseEntry(exerciseID: "test-lift", order: 0, sets: records)]
    )
}

/// Workouts on the given weekdays (0 = the first day) for `weeks` weeks.
private func plan(weekdays: Set<Int>, weeks: Int, sets: Int = 8, from start: Int = 0) -> [WorkoutSession] {
    (start..<(start + weeks * 7)).filter { weekdays.contains($0 % 7) }.map { workout(on: $0, sets: sets) }
}

private func form(_ sessions: [WorkoutSession], on index: Int, daysPerWeek: Int = 4) -> TrainingForm {
    TrainingFormModel.form(sessions: sessions, daysPerWeek: daysPerWeek, asOf: day(index), calendar: utc)
}

private let fourDays: Set<Int> = [0, 2, 4, 5]

private func flexLift(_ id: String, _ shares: [(Muscle, Double)]) -> Exercise {
    Exercise(
        id: id,
        name: id,
        pattern: .horizontalPush,
        mechanics: .compound,
        loadStyle: .barbell,
        equipment: [.barbell],
        contributions: shares.map { .init(muscle: $0.0, fraction: $0.1, role: .primary) }
    )
}

private let flexCatalog = ExerciseCatalog(exercises: [
    flexLift("flex-bench", [(.chest, 1), (.triceps, 0.5), (.frontDelts, 0.5)]),
    flexLift("flex-curl", [(.biceps, 1), (.forearms, 0.3)]),
    flexLift("flex-squat", [(.quads, 1), (.glutes, 0.5)]),
])

private func flexSession(_ lifts: [(String, Int)]) -> WorkoutSession {
    WorkoutSession(
        startedAt: day(0),
        entries: lifts.enumerated().map { index, lift in
            ExerciseEntry(
                exerciseID: lift.0,
                order: index,
                sets: (0..<lift.1).map { _ in
                    SetRecord(kind: .working, reps: 8, weightKg: 60, isCompleted: true)
                }
            )
        }
    )
}

let characterSuite = TestSuite(
    "Character",
    [
        TestCase("nothing logged starts at the bottom") { t in
            let start = form([], on: 0)
            t.expectEqual(start.level, 0, "level")
            t.expectEqual(start.rank, .e, "rank")
            t.expectEqual(start.trend, .steady, "trend")
        },

        TestCase("one huge week only moves it a little") { t in
            let week = (0..<7).map { workout(on: $0, sets: 30) }
            let after = form(week, on: 6)
            t.expect(after.level <= 7 * TrainingFormModel.dailyRise + 0.0001, "at most a week of rises")
            t.expectEqual(after.rank, .e, "still rank E")
        },

        TestCase("it never moves more than a small step in a day") { t in
            let sessions = plan(weekdays: fourDays, weeks: 20)
            var previous = form(sessions, on: 0).level
            for index in 1..<(26 * 7) {
                let level = form(sessions, on: index).level
                t.expect(
                    level - previous <= TrainingFormModel.dailyRise + 0.0001,
                    "rise on day \(index)"
                )
                t.expect(
                    previous - level <= TrainingFormModel.dailyFall + 0.0001,
                    "fall on day \(index)"
                )
                previous = level
            }
        },

        TestCase("steady training on planned days reaches S in about four months") { t in
            let sessions = plan(weekdays: fourDays, weeks: 22)
            let month = form(sessions, on: 4 * 7 - 1)
            t.expect(month.level < 0.35, "a month in, still early: \(month.level)")
            t.expectEqual(month.trend, .growing, "growing")
            let later = form(sessions, on: 20 * 7 - 1)
            t.expectClose(later.level, 1, tolerance: 0.0001, "the top by twenty weeks")
            t.expectEqual(later.rank, .s, "rank S")
        },

        TestCase("half the planned days levels off around half way") { t in
            let sessions = plan(weekdays: [0, 3], weeks: 26)
            let level = form(sessions, on: 26 * 7 - 1).level
            t.expectClose(level, 0.5, tolerance: 0.05, "half way")
        },

        TestCase("a break eases off slowly") { t in
            let built = plan(weekdays: fourDays, weeks: 20)
            let top = form(built, on: 20 * 7 - 1).level
            let weekOff = form(built, on: 21 * 7 - 1)
            t.expect(top - weekOff.level < 0.04, "a week off barely shows")
            let monthOff = form(built, on: 24 * 7 - 1)
            t.expect(monthOff.level > 0.85, "a month off keeps most of it: \(monthOff.level)")
            t.expectEqual(monthOff.trend, .easingOff, "easing off")
        },

        TestCase("short workouts count in part") { t in
            let full = form(plan(weekdays: fourDays, weeks: 12), on: 12 * 7 - 1).level
            let short = form(plan(weekdays: fourDays, weeks: 12, sets: 2), on: 12 * 7 - 1).level
            t.expectGreater(full, short, "a full workout counts for more")
            t.expect(short > 0, "a short one still counts")
        },

        TestCase("warm-ups, unfinished sets and future workouts don't count") { t in
            let warmUps = (0..<14).map { workout(on: $0, kind: .warmup) }
            t.expectEqual(form(warmUps, on: 13).level, 0, "warm-ups only")

            var unfinished = workout(on: 0)
            for index in unfinished.entries[0].sets.indices {
                unfinished.entries[0].sets[index].isCompleted = false
            }
            t.expectEqual(form([unfinished], on: 0).level, 0, "nothing completed")

            let future = plan(weekdays: fourDays, weeks: 4, from: 10)
            t.expectEqual(form(future, on: 5).level, 0, "workouts after today")
        },

        TestCase("ranks split the range evenly from E to S") { t in
            t.expectEqual(TrainingRank(level: 0), .e)
            t.expectEqual(TrainingRank(level: 0.16), .e)
            t.expectEqual(TrainingRank(level: 0.17), .d)
            t.expectEqual(TrainingRank(level: 0.5), .b)
            t.expectEqual(TrainingRank(level: 0.99), .s)
            t.expectEqual(TrainingRank(level: 1), .s)
            t.expectEqual(TrainingRank(level: 1.5), .s, "clamped above")
            t.expectEqual(TrainingRank(level: -1), .e, "clamped below")
        },

        TestCase("secret ranks come only from holding S") { t in
            t.expectEqual(TrainingRank(level: 1, daysAtS: 90), .s)
            t.expectEqual(TrainingRank(level: 1, daysAtS: 91), .sPlus)
            t.expectEqual(TrainingRank(level: 1, daysAtS: 182), .sPlusPlus)
            t.expectEqual(TrainingRank(level: 1, daysAtS: 365), .sPlusPlusPlus)
            t.expectEqual(TrainingRank(level: 1, daysAtS: 2000), .sPlusPlusPlus, "S+++ is the last")
            t.expectEqual(TrainingRank(level: 0.5, daysAtS: 400), .b, "only from S")
            t.expectEqual(TrainingRank.sPlus.threshold, TrainingRank.s.threshold, "same level as S")
        },

        TestCase("a year and more of steady training reaches S+++, a long break starts over") { t in
            let sessions = plan(weekdays: fourDays, weeks: 75)
            let sDay = (0..<(75 * 7)).first { form(sessions, on: $0).rank == .s } ?? 0
            t.expect(sDay > 90, "S takes months: day \(sDay)")
            t.expectEqual(form(sessions, on: sDay + 89).rank, .s, "3 months at S is not quite enough")
            t.expectEqual(form(sessions, on: sDay + 90).rank, .sPlus, "S+")
            t.expectEqual(form(sessions, on: sDay + 181).rank, .sPlusPlus, "S++")
            t.expectEqual(form(sessions, on: sDay + 364).rank, .sPlusPlusPlus, "S+++")

            let stopped = plan(weekdays: fourDays, weeks: 50)
            let atStop = form(stopped, on: 50 * 7 - 1)
            t.expectEqual(atStop.rank, .sPlusPlus, "S++ when training stops")
            let afterBreak = form(stopped, on: 58 * 7 - 1)
            t.expectEqual(afterBreak.daysAtS, 0, "two months off drops below S")
            t.expect(afterBreak.rank < .s, "and the secret rank with it")
        },
        TestCase("coins: 1 a workout day, 1 more with a record, 2 for a full week") { t in
            // Day 0 is a Sunday, so days 1 to 7 are one Monday-to-Sunday week.
            var calendar = utc
            calendar.firstWeekday = 2
            calendar.minimumDaysInFirstWeek = 4
            let sessions = [2, 3, 5, 7].map { workout(on: $0) }
            let record = sessions[1].id
            let tally = CoinRules.tally(
                sessions: sessions, recordSessions: [record], daysPerWeek: 4,
                asOf: day(8), calendar: calendar
            )
            t.expectEqual(tally.workoutDays, 4, "workout days")
            t.expectEqual(tally.recordDays, 1, "record days")
            t.expectEqual(tally.fullWeeks, 1, "full weeks")
            t.expectEqual(tally.earned, 4 + 1 + 2, "earned")

            let short = CoinRules.tally(
                sessions: Array(sessions.prefix(3)), recordSessions: [], daysPerWeek: 4,
                asOf: day(8), calendar: calendar
            )
            t.expectEqual(short.fullWeeks, 0, "3 of 4 planned days is not a full week")
        },

        TestCase("coins count days, not workouts, and skip warm-ups and the future") { t in
            let twice = [workout(on: 1), workout(on: 1)]
            t.expectEqual(
                CoinRules.tally(
                    sessions: twice, recordSessions: [], daysPerWeek: 7, asOf: day(1), calendar: utc
                ).workoutDays,
                1,
                "two workouts in a day"
            )
            let warmUps = [workout(on: 1, kind: .warmup)]
            t.expectEqual(
                CoinRules.tally(
                    sessions: warmUps, recordSessions: [], daysPerWeek: 3, asOf: day(2), calendar: utc
                ),
                .zero,
                "warm-ups only"
            )
            let future = [workout(on: 5)]
            t.expectEqual(
                CoinRules.tally(
                    sessions: future, recordSessions: [], daysPerWeek: 3, asOf: day(2), calendar: utc
                ),
                .zero,
                "after today"
            )
        },
        TestCase("the flex follows the part of the body trained most") { t in
            t.expectEqual(FlexPose.pose(for: flexSession([("flex-bench", 4)]), catalog: flexCatalog), .chest)
            t.expectEqual(FlexPose.pose(for: flexSession([("flex-curl", 4)]), catalog: flexCatalog), .arms)
            t.expectEqual(
                FlexPose.pose(for: flexSession([("flex-bench", 2), ("flex-squat", 4)]), catalog: flexCatalog),
                .legs,
                "more leg sets than chest"
            )
            t.expectEqual(
                FlexPose.pose(for: flexSession([("unknown", 4)]), catalog: flexCatalog),
                .arms,
                "nothing known falls back to arms"
            )
        },

        TestCase("walking adds 1 coin for every whole 10,000 steps") { t in
            var tally = CoinTally(workoutDays: 4, recordDays: 1, fullWeeks: 1)
            t.expectEqual(tally.earned, 4 + 1 + 2, "no steps")
            tally.steps = 9_999
            t.expectEqual(tally.stepCoins, 0, "just short")
            t.expectEqual(tally.stepsToNextCoin, 1, "one step to go")
            tally.steps = 35_500
            t.expectEqual(tally.stepCoins, 3, "three whole coins")
            t.expectEqual(tally.earned, 7 + 3, "added to the training coins")
            t.expectEqual(tally.stepsToNextCoin, 4_500, "to the next")
            tally.steps = .nan
            t.expectEqual(tally.stepCoins, 0, "a bad reading earns nothing")
        },
    ]
)
