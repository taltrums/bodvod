import BodVodCore
import Foundation

// Planning when you train, and the reminders that hang off it. Talha's ask: a calendar
// of planned workouts, a meal reminder two hours before, a reminder half an hour before,
// and a daily question asked the evening before or that morning. These hold the rules
// to the defaults agreed for it: off until turned on, quiet at night, never about a day
// that is already trained, rested or ruled out, and well inside iOS's 64 notifications.

private func zone(_ identifier: String) -> Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: identifier) ?? .current
    return calendar
}

private let utc = zone("UTC")
private let london = zone("Europe/London")

private func day(_ iso: String) -> CalendarDay {
    CalendarDay(isoString: iso) ?? CalendarDay(year: 2000, month: 1, day: 1)!
}

private func time(_ hour: Int, _ minute: Int = 0) -> ClockTime {
    ClockTime(hour: hour, minute: minute)
}

/// `iso` at `hour`:`minute` on the clock in `calendar`.
private func moment(_ iso: String, _ hour: Int, _ minute: Int = 0, in calendar: Calendar = utc) -> Date {
    day(iso).at(time(hour, minute), in: calendar)
}

private func clock(_ date: Date, in calendar: Calendar = utc) -> String {
    let parts = calendar.dateComponents([.hour, .minute], from: date)
    return time(parts.hour ?? 0, parts.minute ?? 0).isoString
}

/// Monday, Wednesday and Friday at 18:00.
private let mondayWednesdayFriday = TrainingSchedule(
    usualWeekdays: [2, 4, 6], usualTime: time(18), rhythm: .evening
)

private let everything = ScheduleReminderSettings(
    asksDaily: true, remindsToEat: true, remindsToStart: true
)

/// Wednesday 28 October 2026, 07:00 UTC.
private let wednesdayMorning = moment("2026-10-28", 7)

private func planner(
    _ schedule: TrainingSchedule = mondayWednesdayFriday,
    _ settings: ScheduleReminderSettings = everything,
    calendar: Calendar = utc,
    trained: Set<CalendarDay> = [],
    rest: Set<CalendarDay> = [],
    answered: Set<CalendarDay> = []
) -> ReminderPlanner {
    ReminderPlanner(
        schedule: schedule, settings: settings, calendar: calendar,
        trainedDays: trained, restDays: rest, answeredDays: answered
    )
}

private func kinds(_ reminders: [ScheduledReminder]) -> [ReminderKind] {
    reminders.map(\.kind)
}

/// One workout a day, every third day back from Tuesday 27 October, at each time given.
private func workouts(
    at times: [ClockTime], origin: SessionOrigin = .generated
) -> [WorkoutSession] {
    times.enumerated().map { index, time in
        let start = day("2026-10-27").adding(days: -3 * index).at(time, in: utc)
        return WorkoutSession(startedAt: start, endedAt: start + 3600, origin: origin)
    }
}

private func habit(_ sessions: [WorkoutSession]) -> UsualTimeSuggestion? {
    UsualTimeSuggestion.habit(in: sessions, today: day("2026-10-28"), calendar: utc)
}

/// Nine evenings around 18:30 and one early morning, over four weeks.
private let mostlyEvenings = workouts(at: [
    time(18), time(18, 15), time(18, 30), time(18, 45), time(18, 20),
    time(18, 40), time(18, 30), time(18, 35), time(18, 25), time(7),
])

let scheduleSuite = TestSuite(
    "Schedule",
    [
        TestCase("days: read, written, counted and checked") { t in
            let wednesday = day("2026-10-28")
            t.expectEqual(wednesday.isoString, "2026-10-28", "written back the same")
            t.expectEqual(wednesday.weekday, 4, "a Wednesday")
            t.expectEqual(wednesday.adding(days: 4).isoString, "2026-11-01", "into November")
            t.expectEqual(day("2026-12-31").adding(days: 1).isoString, "2027-01-01", "into a new year")
            t.expectEqual(day("2028-02-28").adding(days: 1).isoString, "2028-02-29", "a leap day")
            t.expectEqual(day("2026-03-01").adding(days: -1).isoString, "2026-02-28", "back a month")
            t.expectEqual(wednesday.days(until: day("2026-11-04")), 7, "a week on")
            t.expectEqual(wednesday.days(until: day("2026-10-27")), -1, "the day before")

            for bad in ["2026-02-30", "2026-13-01", "2026-1-01", "26-10-28", "2026-10-28T00:00",
                        "", "abcd-ef-gh", "２０２６-10-28"] {
                t.expect(CalendarDay(isoString: bad) == nil, "\"\(bad)\" is not a day")
            }
            t.expect(CalendarDay(year: 2027, month: 2, day: 29) == nil, "2027 is not a leap year")

            // Late evening in London is already the next day in Tokyo.
            let late = moment("2026-10-28", 23, 30)
            t.expectEqual(CalendarDay(late, calendar: utc).isoString, "2026-10-28", "in UTC")
            t.expectEqual(CalendarDay(late, calendar: zone("Asia/Tokyo")).isoString, "2026-10-29",
                          "in Tokyo")
            t.expect(day("2026-10-28") < day("2026-11-01"), "in date order")
        },

        TestCase("clock times: kept in range and written as 18:00") { t in
            t.expectEqual(time(18).isoString, "18:00", "written")
            t.expectEqual(ClockTime(hour: 30, minute: -5), time(23, 0), "kept in range")
            t.expectEqual(ClockTime(minutesSinceMidnight: 24 * 60 + 30), time(23, 59), "within the day")
            t.expectEqual(ClockTime(isoString: "07:05"), time(7, 5), "read")
            for bad in ["24:00", "7:00", "07:60", "ab:cd", "07-00", ""] {
                t.expect(ClockTime(isoString: bad) == nil, "\"\(bad)\" is not a time")
            }
            t.expectEqual(ReminderPlanner.later(than: time(18)), time(19), "an hour later")
            t.expectEqual(ReminderPlanner.later(than: time(23, 30)), time(23, 59), "never past midnight")

            let british = time(18).formatted(locale: Locale(identifier: "en_GB"))
            t.expectEqual(british, "18:00", "the 24-hour clock where the phone uses it")
            let american = time(18).formatted(locale: Locale(identifier: "en_US"))
            t.expect(american.contains("6:00") && american.contains("PM"), "and the 12-hour one: \(american)")
        },

        TestCase("the usual week, one-off days, and back to usual") { t in
            var schedule = mondayWednesdayFriday
            t.expectEqual(schedule.plan(on: day("2026-10-28")), .usual(time(18)), "Wednesday is usual")
            t.expectEqual(schedule.plan(on: day("2026-10-29")), .none, "Thursday is not")

            schedule.set(time(10), on: day("2026-10-29"))
            t.expectEqual(schedule.plan(on: day("2026-10-29")), .planned(time(10)), "a one-off Thursday")
            schedule.set(nil, on: day("2026-10-30"))
            t.expectEqual(schedule.plan(on: day("2026-10-30")), .notTraining, "not this Friday")
            schedule.set(time(18), on: day("2026-11-02"))
            t.expect(!schedule.isChanged(day("2026-11-02")), "the usual plan is not kept as a change")

            schedule.usualTime = time(17, 30)
            t.expectEqual(schedule.plan(on: day("2026-11-02")), .usual(time(17, 30)),
                          "so a new usual time moves it")
            t.expectEqual(schedule.plan(on: day("2026-10-29")), .planned(time(10)),
                          "while a one-off day keeps its own")

            schedule.resetToUsual(day("2026-10-30"))
            t.expectEqual(schedule.plan(on: day("2026-10-30")), .usual(time(17, 30)), "back to usual")

            schedule.prune(before: day("2026-12-01"))
            t.expect(schedule.changes.isEmpty, "old days are dropped")

            var many = TrainingSchedule()
            for offset in 0..<200 {
                many.set(time(9), on: day("2026-01-01").adding(days: offset))
            }
            t.expectEqual(many.changes.count, TrainingSchedule.changeLimit, "kept to the limit")
            t.expectEqual(many.changes.last?.day, day("2026-01-01").adding(days: 199),
                          "the latest days are the ones kept")

            t.expectEqual(TrainingSchedule.week(startingOn: 2), [2, 3, 4, 5, 6, 7, 1], "Monday first")
            t.expectEqual(TrainingSchedule.week(startingOn: 1), [1, 2, 3, 4, 5, 6, 7], "Sunday first")
            t.expectEqual(
                mondayWednesdayFriday.nextPlanned(from: day("2026-10-29")), day("2026-10-30"),
                "the next session"
            )
            t.expect(TrainingSchedule().nextPlanned(from: day("2026-10-29")) == nil, "nothing planned")
        },

        TestCase("the calendar marks what was done and planned, and never a missed day") { t in
            let schedule = mondayWednesdayFriday
            let today = day("2026-10-28")
            t.expectEqual(
                schedule.status(of: day("2026-10-26"), today: today, workouts: 0, isRestDay: false),
                .nothing, "a past planned day with nothing logged stays blank"
            )
            t.expectEqual(
                schedule.status(of: day("2026-10-26"), today: today, workouts: 1, isRestDay: false),
                .trained(workouts: 1), "a logged day shows it"
            )
            t.expectEqual(
                schedule.status(of: day("2026-10-27"), today: today, workouts: 0, isRestDay: true),
                .rest, "a rest day says so"
            )
            t.expectEqual(
                schedule.status(of: today, today: today, workouts: 0, isRestDay: false),
                .planned(time(18)), "today is still to come"
            )
            t.expectEqual(
                schedule.status(of: day("2026-10-29"), today: today, workouts: 0, isRestDay: false),
                .nothing, "a free day"
            )
        },

        TestCase("month grid: blanks follow the phone's first weekday") { t in
            let october = CalendarMonth(containing: day("2026-10-15"))
            t.expectEqual(october.days.count, 31, "31 days")
            let sundayFirst = october.cells(firstWeekday: 1)
            t.expectEqual(sundayFirst.prefix(while: { $0 == nil }).count, 4, "1 October is a Thursday")
            t.expectEqual(sundayFirst.count % 7, 0, "whole weeks")
            t.expectEqual(october.cells(firstWeekday: 2).prefix(while: { $0 == nil }).count, 3,
                          "three blanks when weeks start on Monday")
            t.expectEqual(CalendarMonth(containing: day("2028-02-10")).days.count, 29, "a leap February")
            let january = CalendarMonth(containing: day("2027-01-05"))
            t.expectEqual(january.adding(months: -1), CalendarMonth(containing: day("2026-12-01")),
                          "back into last year")
            t.expectEqual(january.adding(months: 12).first.isoString, "2028-01-01", "a year on")
        },

        TestCase("the week on Today: seven days from the phone's first weekday") { t in
            let mondayFirst = TrainingSchedule.days(ofWeekContaining: day("2026-10-28"), firstWeekday: 2)
            t.expectEqual(mondayFirst.count, 7, "seven days")
            t.expectEqual(mondayFirst.first?.isoString, "2026-10-26", "a Wednesday's week starts on Monday")
            t.expectEqual(mondayFirst.last?.isoString, "2026-11-01", "and ends on Sunday, in the next month")
            t.expectEqual(
                TrainingSchedule.days(ofWeekContaining: day("2026-11-01"), firstWeekday: 2).first?.isoString,
                "2026-10-26", "a Sunday is the last day of a week that starts on Monday"
            )
            let sundayFirst = TrainingSchedule.days(ofWeekContaining: day("2026-11-01"), firstWeekday: 1)
            t.expectEqual(sundayFirst.first?.isoString, "2026-11-01", "and the first of one that starts on Sunday")
            t.expectEqual(sundayFirst.last?.isoString, "2026-11-07", "through Saturday")
        },

        TestCase("reminders: the question, the meal and the start, from the plan") { t in
            let found = planner().reminders(now: wednesdayMorning)
            let today = found.filter { $0.day == day("2026-10-28") }
            t.expectEqual(kinds(today), [.ask, .meal, .start], "three for today")
            t.expectEqual(today.map { clock($0.fireDate) }, ["09:00", "16:00", "17:30"],
                          "asked at 09:00, then two hours and half an hour before 18:00")
            t.expect(found.allSatisfy { [2, 4, 6].contains($0.day.weekday) }, "only usual days")
            t.expectEqual(found.count, 18, "six training days in the next two weeks")
            t.expectEqual(Set(found.map(\.id)).count, found.count, "no reminder twice")
            t.expect(found.map(\.fireDate) == found.map(\.fireDate).sorted(), "soonest first")
            t.expect(
                found.allSatisfy {
                    $0.fireDate > wednesdayMorning
                        && $0.fireDate <= wednesdayMorning.addingTimeInterval(14 * 24 * 3600)
                },
                "all still to come, and none beyond two weeks"
            )
            t.expect(planner(mondayWednesdayFriday, ScheduleReminderSettings())
                .reminders(now: wednesdayMorning).isEmpty, "nothing at all until turned on")

            let later = planner().reminders(now: moment("2026-10-28", 16, 30))
            t.expectEqual(kinds(later.filter { $0.day == day("2026-10-28") }), [.start],
                          "what has gone off is not scheduled again")
        },

        TestCase("morning people are asked the evening before, others that morning") { t in
            var morning = mondayWednesdayFriday
            morning.rhythm = .morning
            let asks = planner(morning).reminders(now: wednesdayMorning).filter { $0.kind == .ask }
            let friday = asks.first { $0.day == day("2026-10-30") }
            t.expectEqual(friday.map { CalendarDay($0.fireDate, calendar: utc) }, day("2026-10-29"),
                          "Friday is asked about on Thursday")
            t.expectEqual(friday.map { clock($0.fireDate) }, "20:00", "at 20:00")
            t.expectEqual(friday?.category, .askTomorrow, "with Not tomorrow")
            t.expectEqual(friday?.text(timeText: "18:00").title, "Training tomorrow?", "asked as tomorrow")
            t.expect(!asks.contains { $0.day == day("2026-10-28") }, "today's was last night")

            for rhythm in [MorningOrEvening.inBetween, .evening] {
                var other = mondayWednesdayFriday
                other.rhythm = rhythm
                let ask = planner(other).reminders(now: wednesdayMorning).first { $0.kind == .ask }
                t.expectEqual(ask.map { clock($0.fireDate) }, "09:00", "\(rhythm.displayName): 09:00")
                t.expectEqual(ask?.day, day("2026-10-28"), "\(rhythm.displayName): that day")
                t.expectEqual(ask?.category, .askToday, "\(rhythm.displayName): with Not today")
            }

            var unset = mondayWednesdayFriday
            unset.rhythm = nil
            t.expectEqual(
                planner(unset).reminders(now: wednesdayMorning).first.map { clock($0.fireDate) },
                "09:00", "not said yet: that morning"
            )
        },

        TestCase("a morning question that would come too late moves to the evening before") { t in
            func ask(at start: ClockTime, _ settings: ScheduleReminderSettings) -> ScheduledReminder? {
                let schedule = TrainingSchedule(usualWeekdays: [5], usualTime: start, rhythm: .evening)
                return planner(schedule, settings).reminders(now: wednesdayMorning)
                    .first { $0.kind == .ask && $0.day == day("2026-10-29") }
            }
            let startOnly = ScheduleReminderSettings(asksDaily: true, remindsToStart: true)
            t.expect(ask(at: time(11), startOnly)?.isEveningBefore == false,
                     "10:30 reminder: 09:00 is an hour and a half ahead")
            t.expect(ask(at: time(10), startOnly)?.isEveningBefore == true,
                     "09:30 reminder: 09:00 is too close, so ask the evening before")
            t.expect(ask(at: time(11), everything)?.isEveningBefore == true,
                     "a 09:00 meal reminder: the question has to come before it")
            let askOnly = ScheduleReminderSettings(asksDaily: true)
            t.expect(ask(at: time(10), askOnly)?.isEveningBefore == false,
                     "no reminders: an hour before the session is enough")
            t.expect(ask(at: time(9, 30), askOnly)?.isEveningBefore == true,
                     "but not half an hour")
        },

        TestCase("quiet hours: no meal reminder for an early session, but the start one stays") { t in
            func found(_ start: ClockTime) -> [ScheduledReminder] {
                let schedule = TrainingSchedule(usualWeekdays: [5], usualTime: start, rhythm: .morning)
                return planner(schedule).reminders(now: wednesdayMorning)
                    .filter { $0.day == day("2026-10-29") }
            }
            t.expectEqual(kinds(found(time(7, 30))), [.ask, .start], "a 05:30 meal reminder is left out")
            t.expectEqual(kinds(found(time(8))), [.ask, .meal, .start], "06:00 is fine")
            t.expectEqual(found(time(6)).last.map { clock($0.fireDate) }, "05:30",
                          "the start reminder follows your own time")
            t.expectEqual(kinds(found(time(23, 30))), [.ask, .meal, .start], "a late one is fine")
            let utcPlanner = planner()
            t.expect(utcPlanner.isQuiet(moment("2026-10-28", 22)), "22:00 is quiet")
            t.expect(utcPlanner.isQuiet(moment("2026-10-28", 5, 59)), "05:59 is quiet")
            t.expect(!utcPlanner.isQuiet(moment("2026-10-28", 6)), "06:00 is not")
        },

        TestCase("nothing about a day already trained, rested, ruled out or answered") { t in
            let friday = day("2026-10-30")
            func onFriday(_ planner: ReminderPlanner) -> [ReminderKind] {
                kinds(planner.reminders(now: wednesdayMorning).filter { $0.day == friday })
            }
            t.expectEqual(onFriday(planner()), [.ask, .meal, .start], "everything, to begin with")
            t.expectEqual(onFriday(planner(trained: [friday])), [], "a workout logged or under way")
            t.expectEqual(onFriday(planner(rest: [friday])), [], "a rest day")
            var notFriday = mondayWednesdayFriday
            notFriday.set(nil, on: friday)
            t.expectEqual(onFriday(planner(notFriday)), [], "not training that day")
            t.expectEqual(onFriday(planner(answered: [friday])), [.meal, .start],
                          "answered: no second question, and the reminders stay")
        },

        TestCase("with no usual week, every day is asked about, with a time when there is one") { t in
            let noWeek = TrainingSchedule(rhythm: .evening)
            let asks = planner(noWeek).reminders(now: wednesdayMorning)
            t.expectEqual(kinds(asks), Array(repeating: .ask, count: 14), "a question a day, nothing else")
            t.expectEqual(asks.first?.category, .pickToday, "Pick a time… instead of Yes")
            t.expectEqual(asks.first?.text(timeText: nil).body, "No time set for it yet.", "says why")

            let usualTime = TrainingSchedule(usualTime: time(18), rhythm: .evening)
            let ask = planner(usualTime).reminders(now: wednesdayMorning).first
            t.expectEqual(ask?.time, time(18), "asked about at the usual time")
            t.expectEqual(ask?.category, .askToday, "so Yes can plan it")
            t.expectEqual(ask?.text(timeText: "18:00").body, "Usual time: 18:00.", "and says it")

            var oneOff = mondayWednesdayFriday
            oneOff.set(time(10), on: day("2026-10-29"))
            let thursday = planner(oneOff).reminders(now: wednesdayMorning)
                .filter { $0.day == day("2026-10-29") }
            t.expectEqual(kinds(thursday), [.ask, .meal, .start], "a one-off day gets them too")
            t.expectEqual(thursday.first?.text(timeText: "10:00").body, "Planned for 10:00.",
                          "and says it was planned")
        },

        TestCase("the most there can be still fits inside iOS's 64") { t in
            let everyDay = TrainingSchedule(usualWeekdays: Set(1...7), usualTime: time(18), rhythm: .evening)
            let found = planner(everyDay).reminders(now: moment("2026-10-28", 0, 1))
            t.note("\(found.count) waiting")
            t.expect(found.count <= ReminderPlanner.maximumPending, "within BodVod's own limit")
            t.expect(ReminderPlanner.maximumPending + 1 + 4 <= 64,
                     "with room for the rest alert and snoozed reminders")
            t.expectEqual(found.count, 42, "three a day for two weeks")
        },

        TestCase("clock changes: reminders keep to the local clock and the real gap") { t in
            // The clocks went forward in London at 01:00 UTC on 29 March 2026.
            let early = TrainingSchedule(usualWeekdays: [1], usualTime: time(3), rhythm: .morning)
            let spring = planner(early, calendar: london).reminders(now: moment("2026-03-27", 12, in: london))
            let start = spring.first { $0.kind == .start && $0.day == day("2026-03-29") }
            let session = day("2026-03-29").at(time(3), in: london)
            t.expectEqual(start.map { session.timeIntervalSince($0.fireDate) }, 1800,
                          "half an hour before in real time")
            t.expectEqual(start.map { clock($0.fireDate, in: london) }, "02:30", "which reads 02:30")
            t.expect(!spring.contains { $0.kind == .meal && $0.day == day("2026-03-29") },
                     "and the meal reminder would be at midnight, so there is none")

            // And back at 01:00 UTC on 25 October.
            let sunday = TrainingSchedule(usualWeekdays: [1], usualTime: time(8), rhythm: .morning)
            let autumn = planner(sunday, calendar: london).reminders(now: moment("2026-10-23", 12, in: london))
            let ask = autumn.first { $0.kind == .ask && $0.day == day("2026-10-25") }
            t.expectEqual(ask.map { clock($0.fireDate, in: london) }, "20:00", "asked at 20:00 on Saturday")
            let eight = day("2026-10-25").at(time(8), in: london)
            t.expectEqual(ask.map { eight.timeIntervalSince($0.fireDate) / 3600 }, 13,
                          "thirteen real hours before 08:00, with the extra hour")
            let meal = autumn.first { $0.kind == .meal && $0.day == day("2026-10-25") }
            t.expectEqual(meal.map { clock($0.fireDate, in: london) }, "06:00", "the meal reminder at 06:00")
        },

        TestCase("identifiers: one per reminder, read back, and nobody else's") { t in
            let meal = ReminderID(kind: .meal, day: day("2026-11-04"))
            t.expectEqual(meal.string, "bodvod.meal.2026-11-04", "written")
            t.expectEqual(ReminderID(meal.string), meal, "read back")
            let snooze = ReminderID(kind: .meal, day: day("2026-11-04"), isSnooze: true)
            t.expectEqual(ReminderID(snooze.string), snooze, "a snoozed one too")
            for other in ["bodvod.rest-timer", "bodvod.workout-reminder.2", "bodvod.ask.2026-02-30",
                          "bodvod.start.2026-11-04.snooze", "bodvod.ask.", "something.else"] {
                t.expect(ReminderID(other) == nil, "\"\(other)\" is not a schedule reminder")
            }
        },

        TestCase("snoozing the meal reminder, and only while there is time") { t in
            let wednesday = day("2026-10-28")
            let snoozed = planner().snoozedMeal(for: wednesday, time: time(18), now: moment("2026-10-28", 16, 0))
            t.expectEqual(snoozed.map { clock($0.fireDate) }, "16:30", "half an hour later")
            t.expectEqual(snoozed?.minutesBefore, 90, "with an hour and a half to go")
            t.expect(snoozed?.text(timeText: "18:00").body.hasPrefix("90 minutes to go.") == true,
                     "and says so")
            t.expect(planner().snoozedMeal(for: wednesday, time: time(18), now: moment("2026-10-28", 17, 40)) == nil,
                     "not once the session is about to start")
        },

        TestCase("notification words: plain, a time and nothing more") { t in
            let meal = ScheduledReminder(
                id: ReminderID(kind: .meal, day: day("2026-10-28")), fireDate: wednesdayMorning,
                time: time(18), minutesBefore: 120
            )
            let words = meal.text(timeText: "18:00")
            t.expectEqual(words.title, "Workout at 18:00", "the title is the time")
            t.expect(words.body.hasPrefix("Two hours to go."), "two hours")
            t.expect(words.body.contains("If it suits you"), "a suggestion, not an instruction")
            for word in ["gram", " g ", "kg", "calorie", "must", "need", "insulin", "glucose"] {
                t.expect(!words.body.lowercased().contains(word), "no \"\(word)\"")
            }
            let start = ScheduledReminder(
                id: ReminderID(kind: .start, day: day("2026-10-28")), fireDate: wednesdayMorning,
                time: time(18), minutesBefore: 30
            )
            t.expectEqual(start.text(timeText: "18:00").body, "Starts in 30 minutes.", "the start one")
            t.expectEqual(ReminderCategory.meal.buttons.map(\.title), ["Snooze 30 min", "Not training today"],
                          "the meal reminder's buttons")
            t.expectEqual(ReminderCategory.start.buttons.map(\.title), ["1 hour later", "Not today"],
                          "the start reminder's buttons")
            for category in ReminderCategory.allCases {
                let buttons = category.buttons
                t.expect(buttons.count >= 2, "\(category.rawValue) has its two plain answers")
                t.expect(!buttons.prefix(2).contains { $0.action == .otherTime },
                         "\(category.rawValue): Other time… is never one of the first two")
                t.expect(buttons.contains { $0.action == .notTraining },
                         "\(category.rawValue) can always say not today")
            }
            t.expectEqual(ScheduleReminderSettings.leadText(120), "2 hours", "lead times in words")
            t.expectEqual(ScheduleReminderSettings.leadText(60), "1 hour", "an hour")
            t.expectEqual(ScheduleReminderSettings.leadText(90), "90 minutes", "and minutes")
        },

        TestCase("answers from a notification, written into the plan") { t in
            let wednesday = day("2026-10-28")
            var schedule = mondayWednesdayFriday
            schedule.apply(ScheduleAnswer(day: wednesday, choice: .yes, time: time(18)))
            t.expect(!schedule.isChanged(wednesday), "yes to the usual plan changes nothing")

            schedule.apply(ScheduleAnswer(day: wednesday, choice: .later, time: time(18)))
            t.expectEqual(schedule.plan(on: wednesday), .planned(time(19)), "an hour later")

            schedule.apply(ScheduleAnswer(day: wednesday, choice: .notTraining, time: time(19)))
            t.expectEqual(schedule.plan(on: wednesday), .notTraining, "not today")
            t.expect(!planner(schedule).reminders(now: wednesdayMorning).contains { $0.day == wednesday },
                     "and nothing more about it")

            var noWeek = TrainingSchedule(usualTime: time(17))
            let thursday = day("2026-10-29")
            noWeek.apply(ScheduleAnswer(day: thursday, choice: .yes, time: time(17)))
            t.expectEqual(noWeek.plan(on: thursday), .planned(time(17)), "yes plans a day that was free")

            let restored = try JSONDecoder().decode(
                ScheduleAnswer.self,
                from: try JSONEncoder().encode(ScheduleAnswer(day: thursday, choice: .notTraining, time: nil))
            )
            t.expectEqual(restored.choice, .notTraining, "kept until the app opens")
        },

        TestCase("unanswered questions are counted until one is answered") { t in
            let everyDay = TrainingSchedule(usualWeekdays: Set(1...7), usualTime: time(18), rhythm: .evening)
            var settings = ScheduleReminderSettings(asksDaily: true)
            settings.askingSince = moment("2026-10-20", 0)
            let now = moment("2026-10-28", 12)
            t.expectEqual(planner(everyDay, settings).unansweredQuestions(now: now), 9,
                          "nine mornings asked, none answered")
            t.expectEqual(planner(everyDay, settings, answered: [day("2026-10-25")]).unansweredQuestions(now: now), 3,
                          "counted from the last answer")
            t.expectEqual(planner(everyDay, settings, trained: [day("2026-10-27")]).unansweredQuestions(now: now), 1,
                          "a workout counts as an answer")
            t.expectEqual(planner(everyDay, settings).unansweredQuestions(now: moment("2026-10-28", 8)), 8,
                          "this morning's question isn't asked yet")
            settings.askingSince = now
            t.expectEqual(planner(everyDay, settings).unansweredQuestions(now: now), 0, "kept: start again")
            settings.asksDaily = false
            t.expectEqual(planner(everyDay, settings).unansweredQuestions(now: now), 0, "turned off")
        },

        TestCase("a notification on screen goes once it is out of date") { t in
            let wednesday = day("2026-10-28")
            let meal = ReminderID(kind: .meal, day: wednesday)
            let afternoon = moment("2026-10-28", 16, 30)
            t.expect(planner().isCurrent(meal, time: time(18), now: afternoon), "still true at 16:30")
            t.expect(!planner(trained: [wednesday]).isCurrent(meal, time: time(18), now: afternoon),
                     "not after a workout")
            var moved = mondayWednesdayFriday
            moved.set(time(19), on: wednesday)
            t.expect(!planner(moved).isCurrent(meal, time: time(18), now: afternoon), "not once moved")
            t.expect(!planner().isCurrent(meal, time: time(18), now: moment("2026-10-28", 18, 5)),
                     "not once it has started")
            t.expect(!planner().isCurrent(ReminderID(kind: .ask, day: day("2026-10-26")), time: time(18), now: afternoon),
                     "not about a day gone by")
            t.expect(!planner(answered: [wednesday]).isCurrent(
                ReminderID(kind: .ask, day: wednesday), time: time(18), now: afternoon
            ), "not a question already answered")
        },

        TestCase("the old Remind me to train becomes the daily question") { t in
            let old = WorkoutReminderSchedule(isOn: true, weekdays: [2, 4, 6], hour: 7, minute: 15)
            let moved = ScheduleReminderSettings.migrating(old, now: wednesdayMorning)
            t.expect(moved.settings.asksDaily, "the question is on")
            t.expectEqual(moved.settings.askTime, time(7, 15), "at the old time")
            t.expectEqual(moved.usualWeekdays, [2, 4, 6], "on the old days")
            t.expect(!moved.settings.remindsToEat && !moved.settings.remindsToStart,
                     "nothing new is switched on")

            let schedule = TrainingSchedule(usualWeekdays: [2, 4, 6])
            let asks = planner(schedule, moved.settings).reminders(now: moment("2026-10-27", 12))
            t.expectEqual(asks.first?.day, day("2026-10-28"), "Wednesday")
            t.expectEqual(asks.first.map { clock($0.fireDate) }, "07:15", "asked when the old reminder came")
            t.expectEqual(asks.first?.category, .pickToday, "with no usual time yet, Pick a time…")

            let off = ScheduleReminderSettings.migrating(WorkoutReminderSchedule(), now: wednesdayMorning)
            t.expect(!off.settings.isAnyOn && off.usualWeekdays == nil, "one that was off stays off")
        },

        TestCase("the usual time comes from when workouts start") { t in
            let found = habit(mostlyEvenings)
            t.expectEqual(found?.time, time(18, 30), "the middle of the evening starts")
            t.expectEqual(found?.matching, 9, "the morning one is not part of it")
            t.expectEqual(found?.counted, 10, "but it is counted")

            func suggestion(_ usual: ClockTime?) -> ClockTime? {
                UsualTimeSuggestion.suggest(
                    for: TrainingSchedule(usualWeekdays: [2, 4, 6], usualTime: usual),
                    sessions: mostlyEvenings, today: day("2026-10-28"), calendar: utc
                )?.time
            }
            t.expectEqual(suggestion(nil), time(18, 30), "suggested with no usual time")
            t.expectEqual(suggestion(time(7)), time(18, 30), "and over a usual time far from it")
            t.expect(suggestion(time(18)) == nil, "not over one half an hour away")
            t.expect(suggestion(time(19, 29)) == nil, "either way")
            t.expectEqual(suggestion(time(19, 30)), time(18, 30), "an hour or more away is")

            t.expectEqual(habit(workouts(at: Array(repeating: time(18, 22), count: 8)))?.time,
                          time(18, 15), "to the nearest quarter hour")
            t.expectEqual(habit(workouts(at: Array(repeating: time(18, 23), count: 8)))?.time,
                          time(18, 30), "up as well as down")
            t.expectEqual(habit(workouts(at: Array(repeating: time(23, 55), count: 8)))?.time,
                          time(23, 45), "never rounded into the next day")
        },

        TestCase("no time is suggested without a habit to go on") { t in
            t.expect(habit(Array(mostlyEvenings.prefix(7))) == nil, "fewer than 8 workouts")

            let fortnight = (0..<10).map { index in
                let start = day("2026-10-27").adding(days: -index).at(time(18), in: utc)
                return WorkoutSession(startedAt: start, endedAt: start + 3600)
            }
            t.expect(habit(fortnight) == nil, "a busy fortnight is not a habit")

            let mixed = workouts(at: [
                time(7), time(18), time(7, 15), time(18, 30), time(6, 45),
                time(19), time(7), time(18, 15), time(12), time(7, 30),
            ])
            t.expect(habit(mixed) == nil, "half mornings and half evenings")

            let imported = workouts(at: Array(repeating: time(0), count: 10), origin: .imported(source: "strong"))
            t.expect(habit(imported) == nil, "imported workouts are left out")

            let old = mostlyEvenings.map { session in
                var moved = session
                moved.startedAt -= 60 * 86_400
                return moved
            }
            t.expect(habit(old) == nil, "nothing from more than 8 weeks ago")

            let twice = workouts(at: Array(repeating: time(7), count: 8))
                + workouts(at: Array(repeating: time(19), count: 8))
            t.expectEqual(habit(twice)?.time, time(7), "two on one day: the first counts")
            t.expectEqual(habit(twice)?.counted, 8, "once a day")
        },

        TestCase("Not now keeps the suggestion away for four weeks") { t in
            let today = day("2026-10-28")
            t.expect(!UsualTimeSuggestion.isQuiet(since: nil, today: today), "never dismissed")
            t.expect(UsualTimeSuggestion.isQuiet(since: today, today: today), "dismissed today")
            t.expect(UsualTimeSuggestion.isQuiet(since: today.adding(days: -27), today: today), "27 days on")
            t.expect(!UsualTimeSuggestion.isQuiet(since: today.adding(days: -28), today: today), "back after 28")
        },

        TestCase("saved with the profile, and hostile input is checked") { t in
            var profile = UserProfile()
            var schedule = mondayWednesdayFriday
            schedule.set(time(10), on: day("2026-10-29"))
            profile.schedule = schedule
            let restored = try JSONDecoder().decode(
                UserProfile.self, from: try JSONEncoder().encode(profile)
            )
            t.expectEqual(restored.schedule, schedule, "round trip")
            t.expect(try JSONDecoder().decode(UserProfile.self, from: Data("{}".utf8)).schedule == nil,
                     "a profile from before the schedule has none")

            let hostile = Data("""
            {"goal": "strength", "schedule": {
              "usualWeekdays": [0, 2, 9], "usualTime": "25:00", "rhythm": "night owl",
              "changes": [
                {"day": "2026-02-30", "time": "10:00"},
                {"day": "2026-11-04", "time": "7:00"},
                {"day": "2026-11-05"},
                {"day": "2026-11-06", "time": "10:00"},
                {"day": "2026-11-06", "time": "11:00"},
                "nonsense"
              ]}}
            """.utf8)
            let read = try JSONDecoder().decode(UserProfile.self, from: hostile)
            t.expectEqual(read.goal, .strength, "the rest of the profile is kept")
            t.expectEqual(read.schedule?.usualWeekdays, [2], "days that don't exist are dropped")
            t.expect(read.schedule?.usualTime == nil, "so is a time that doesn't exist")
            t.expect(read.schedule?.rhythm == nil, "and an answer from a newer version")
            t.expectEqual(read.schedule?.changes.map(\.day.isoString), ["2026-11-05", "2026-11-06"],
                          "one change a day, the unreadable ones dropped")
            t.expectEqual(read.schedule?.plan(on: day("2026-11-06")), .planned(time(11)), "the last one wins")
            t.expectEqual(read.schedule?.plan(on: day("2026-11-05")), .notTraining, "no time: not training")

            let broken = try JSONDecoder().decode(
                UserProfile.self, from: Data(#"{"goal": "strength", "schedule": 5}"#.utf8)
            )
            t.expect(broken.schedule == nil && broken.goal == .strength, "a broken schedule loses only itself")

            let settings = try JSONDecoder().decode(
                ScheduleReminderSettings.self,
                from: Data(#"{"asksDaily": true, "mealLeadMinutes": 10000, "startLeadMinutes": -3}"#.utf8)
            )
            t.expect(settings.asksDaily, "settings read")
            t.expectEqual(settings.mealLeadMinutes, ScheduleReminderSettings.mealLeadRange.upperBound,
                          "lead times kept in range")
            t.expectEqual(settings.startLeadMinutes, ScheduleReminderSettings.startLeadRange.lowerBound,
                          "both ways")
            t.expectEqual(MorningOrEvening.inBetween.rawValue, "in_between", "raw values are permanent")
        },
    ]
)
