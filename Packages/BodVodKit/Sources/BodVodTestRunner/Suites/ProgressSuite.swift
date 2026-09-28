import BodVodCore
import Foundation

// Progress over weeks and months: the strength lines, the weekly counts, and
// bodyweight — all worked out from the log, so a corrected set corrects them too.

private let trendCatalog = ExerciseCatalog.bundled
private let trendEpoch = Date(timeIntervalSince1970: 1_750_000_000)

private func trendDaysAgo(_ days: Double) -> Date {
    trendEpoch.addingTimeInterval(-days * 86_400)
}

/// One logged exercise: `sets` sets of `reps` at `kg`.
private func loggedLift(
    _ id: String,
    kg: Double,
    reps: Int = 5,
    sets: Int = 3,
    at date: Date,
    bodyweightKg: Double? = 80
) -> WorkoutSession {
    WorkoutSession(
        startedAt: date,
        endedAt: date.addingTimeInterval(3600),
        title: "Test",
        entries: [
            ExerciseEntry(
                exerciseID: id,
                order: 0,
                sets: (0..<sets).map { _ in
                    SetRecord(
                        kind: .working, reps: reps, weightKg: kg, rir: 1,
                        isCompleted: true, completedAt: date
                    )
                }
            ),
        ],
        bodyweightKg: bodyweightKg
    )
}

/// Monday-first weeks in UTC, so the tests do not depend on where they run.
private var trendCalendar: Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC") ?? calendar.timeZone
    calendar.firstWeekday = 2
    return calendar
}

let progressSuite = TestSuite(
    "Progress",
    [
        TestCase("a lift's line is its best estimate in each workout, oldest first") { t in
            guard let bench = trendCatalog.exercise(id: "barbell-bench-press") else {
                t.fail("the catalog has a barbell bench press")
                return
            }
            let later = loggedLift("barbell-bench-press", kg: 105, at: trendDaysAgo(3))
            let earlier = loggedLift("barbell-bench-press", kg: 100, at: trendDaysAgo(10))
            let unrelated = loggedLift("barbell-row", kg: 80, at: trendDaysAgo(5))

            let points = Trends.strength(of: bench, in: [later, unrelated, earlier])
            t.expectEqual(points.map(\.date), [earlier.startedAt, later.startedAt], "one point a workout, oldest first")

            let expected = OneRepMax.best(
                sets: earlier.entries[0].completedWorkingSets.map { (set: $0, exercise: bench) }
            )?.valueKg ?? 0
            t.expectClose(points.first?.value ?? 0, expected, "the same estimate the plan uses")
            t.expectGreater(points.last?.value ?? 0, points.first?.value ?? 0, "heavier later reads higher")
        },

        TestCase("only lifts with a real line are drawn, most-logged first") { t in
            let history = [
                loggedLift("barbell-bench-press", kg: 100, at: trendDaysAgo(20)),
                loggedLift("barbell-bench-press", kg: 102.5, at: trendDaysAgo(13)),
                loggedLift("barbell-bench-press", kg: 105, at: trendDaysAgo(6)),
                loggedLift("barbell-back-squat", kg: 120, at: trendDaysAgo(15)),
                loggedLift("barbell-back-squat", kg: 125, at: trendDaysAgo(8)),
                loggedLift("barbell-row", kg: 80, at: trendDaysAgo(9)),
            ]
            let trends = Trends.strengthTrends(
                in: history, catalog: trendCatalog, since: trendDaysAgo(30)
            )
            t.expectEqual(
                trends.map(\.exercise.id), ["barbell-bench-press", "barbell-back-squat"],
                "a single row is not a trend, and more workouts come first"
            )
            t.expectClose(trends.first?.change ?? 0, (trends.first?.points.last?.value ?? 0) - (trends.first?.points.first?.value ?? 0), "change is last minus first")

            let recent = Trends.strengthTrends(
                in: history, catalog: trendCatalog, since: trendDaysAgo(14)
            )
            t.expectEqual(
                recent.map(\.exercise.id), ["barbell-bench-press"],
                "only the period counts: the squat has one workout in the last fortnight"
            )
            t.expectEqual(
                Trends.strengthTrends(
                    in: history, catalog: trendCatalog, since: trendDaysAgo(30), limit: 1
                ).count,
                1,
                "and the limit holds"
            )
        },

        TestCase("weeks run oldest first, and a week off is a zero, not a gap in the list") { t in
            let calendar = trendCalendar
            let history = [
                loggedLift("barbell-bench-press", kg: 100, at: trendDaysAgo(1)),
                loggedLift("barbell-row", kg: 80, at: trendDaysAgo(1.5)),
                loggedLift("barbell-back-squat", kg: 120, at: trendDaysAgo(15)),
            ]
            let weeks = Trends.weeks(
                4, endingAt: trendEpoch, sessions: history, catalog: trendCatalog, calendar: calendar
            )
            t.expectEqual(weeks.count, 4, "four weeks")
            t.expectEqual(weeks.map(\.start), weeks.map(\.start).sorted(), "oldest first")
            t.expect(
                calendar.dateInterval(of: .weekOfYear, for: trendEpoch)?.start == weeks.last?.start,
                "ending with this week"
            )
            t.expectEqual(
                weeks.reduce(0) { $0 + $1.sessions }, 3,
                "every workout lands in exactly one week"
            )
            t.expect(weeks.contains { $0.sessions == 0 }, "a week with no training is still there")

            for week in weeks {
                guard let interval = calendar.dateInterval(of: .weekOfYear, for: week.start) else { continue }
                let total = VolumeAccounting.weeklyVolume(
                    sessions: history, catalog: trendCatalog,
                    from: interval.start, to: interval.end.addingTimeInterval(-0.001)
                ).values.reduce(0, +)
                t.expectClose(week.effectiveSets, total, "the week's sets are weekly volume's")
            }
        },

        TestCase("a workout past midnight into a new week keeps its sets") { t in
            let calendar = trendCalendar
            guard let thisWeek = calendar.dateInterval(of: .weekOfYear, for: trendEpoch) else {
                t.fail("the calendar has weeks")
                return
            }
            // Starts ten minutes before the week turns; the sets are done after.
            let start = thisWeek.start.addingTimeInterval(-600)
            var late = loggedLift("barbell-bench-press", kg: 100, at: start)
            for index in late.entries[0].sets.indices {
                late.entries[0].sets[index].completedAt = thisWeek.start.addingTimeInterval(600)
            }
            let weeks = Trends.weeks(
                2, endingAt: trendEpoch, sessions: [late], catalog: trendCatalog, calendar: calendar
            )
            t.expectEqual(weeks.map(\.sessions), [1, 0], "it started last week")
            t.expectEqual(weeks.first?.effectiveSets, 0, "but its sets were done this week")
            t.expectGreater(weeks.last?.effectiveSets ?? 0, 0, "and they count there, not nowhere")
        },

        TestCase("two workouts at the same instant make one point") { t in
            guard let bench = trendCatalog.exercise(id: "barbell-bench-press") else {
                t.fail("the catalog has a barbell bench press")
                return
            }
            let when = trendDaysAgo(3)
            let lighter = loggedLift("barbell-bench-press", kg: 90, at: when)
            let heavier = loggedLift("barbell-bench-press", kg: 100, at: when)
            let points = Trends.strength(of: bench, in: [lighter, heavier])
            t.expectEqual(points.count, 1, "one point")
            t.expectEqual(points.first?.id, heavier.id, "the better of the two")
        },

        TestCase("bodyweight is one point a day, the day's last") { t in
            let calendar = trendCalendar
            let morning = trendDaysAgo(2).addingTimeInterval(-3 * 3600)
            let evening = trendDaysAgo(2)
            let history = [
                loggedLift("barbell-row", kg: 80, at: evening, bodyweightKg: 81),
                loggedLift("barbell-row", kg: 80, at: morning, bodyweightKg: 80),
                loggedLift("barbell-row", kg: 80, at: trendDaysAgo(9), bodyweightKg: 82),
                loggedLift("barbell-row", kg: 80, at: trendDaysAgo(5), bodyweightKg: nil),
                loggedLift("barbell-row", kg: 80, at: trendDaysAgo(40), bodyweightKg: 90),
            ]
            let points = Trends.bodyweight(in: history, since: trendDaysAgo(30), calendar: calendar)
            t.expectEqual(points.map(\.value), [82, 81], "oldest first, the evening's, none missing a weight, none too old")
        },

        TestCase("correcting a set corrects the line") { t in
            guard let bench = trendCatalog.exercise(id: "barbell-bench-press") else {
                t.fail("the catalog has a barbell bench press")
                return
            }
            var typo = loggedLift("barbell-bench-press", kg: 1000, at: trendDaysAgo(2))
            let honest = loggedLift("barbell-bench-press", kg: 100, at: trendDaysAgo(9))
            let before = Trends.strength(of: bench, in: [honest, typo]).last?.value ?? 0

            let entry = typo.entries[0]
            for set in entry.sets {
                typo.updateSet(id: set.id, inEntry: entry.id, weightKg: 100)
            }
            let after = Trends.strength(of: bench, in: [honest, typo]).last?.value ?? 0
            t.expectGreater(before, after, "the typo's spike is gone")
            t.expectClose(
                after, Trends.strength(of: bench, in: [honest]).last?.value ?? 0,
                "and the fixed workout matches the honest one"
            )
        },

        TestCase("the progress explanation quotes the line rule") { t in
            let text = InfoLibrary.content(
                for: .progress, profile: UserProfile(), recovery: .default
            ).allText
            t.expect(
                text.contains("\(Trends.minimumPoints) workouts in the period"),
                "the number of workouts a line needs is the one Trends uses"
            )
        },
    ]
)
