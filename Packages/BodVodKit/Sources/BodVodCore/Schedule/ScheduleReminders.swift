import Foundation

// The three nudges that hang off your schedule: a question each day about whether you
// are training, a reminder before the session to eat, and one when it is about to
// start. All off until you turn them on, all local notifications scheduled on the
// phone, and all worked out here, from the plan, a calendar and the time.
//
// A notification cannot check anything when it goes off, so the rules decide in
// advance and the app works them out again whenever anything changes: a workout
// logged, a plan moved, a rest day. A reminder must never contradict what you have
// already done or said.

/// Which reminders are on. Off until you turn them on.
///
/// A fact about this phone, like the rest alerts, so it lives in the phone's settings
/// and is not part of a backup or export: restoring a backup should not start sending
/// notifications.
public struct ScheduleReminderSettings: Codable, Sendable, Hashable {
    /// "Training today?", each day there is something to ask about.
    public var asksDaily: Bool
    /// A reminder before the session that a meal around then may suit you.
    public var remindsToEat: Bool
    /// A reminder that the session starts soon.
    public var remindsToStart: Bool
    /// How long before the session each reminder comes. Fixed for now, and kept so
    /// other lead times can be offered later without changing the format.
    public var mealLeadMinutes: Int
    public var startLeadMinutes: Int
    /// When the question is asked on the day, from the old "Remind me to train"
    /// reminder it replaced. Picking morning or evening person clears it.
    public var askTime: ClockTime?
    /// When the question was turned on, or last kept. Unanswered questions are counted
    /// from here.
    public var askingSince: Date?

    public static let mealLeadRange = 30...240
    public static let startLeadRange = 5...120

    public init(
        asksDaily: Bool = false,
        remindsToEat: Bool = false,
        remindsToStart: Bool = false,
        mealLeadMinutes: Int = 120,
        startLeadMinutes: Int = 30,
        askTime: ClockTime? = nil,
        askingSince: Date? = nil
    ) {
        self.asksDaily = asksDaily
        self.remindsToEat = remindsToEat
        self.remindsToStart = remindsToStart
        self.mealLeadMinutes = min(
            max(mealLeadMinutes, Self.mealLeadRange.lowerBound), Self.mealLeadRange.upperBound
        )
        self.startLeadMinutes = min(
            max(startLeadMinutes, Self.startLeadRange.lowerBound), Self.startLeadRange.upperBound
        )
        self.askTime = askTime
        self.askingSince = askingSince
    }

    /// Whether any of the three is on.
    public var isAnyOn: Bool { asksDaily || remindsToEat || remindsToStart }

    /// A lead time in words: "2 hours", "1 hour", "30 minutes".
    public static func leadText(_ minutes: Int) -> String {
        guard minutes % 60 == 0 else { return "\(minutes) minutes" }
        return minutes == 60 ? "1 hour" : "\(minutes / 60) hours"
    }

    enum CodingKeys: String, CodingKey {
        case asksDaily, remindsToEat, remindsToStart, mealLeadMinutes, startLeadMinutes
        case askTime, askingSince
    }

    /// Through the memberwise initialiser, so the lead times are kept in range.
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            asksDaily: (try? c.decodeIfPresent(Bool.self, forKey: .asksDaily)) ?? false,
            remindsToEat: (try? c.decodeIfPresent(Bool.self, forKey: .remindsToEat)) ?? false,
            remindsToStart: (try? c.decodeIfPresent(Bool.self, forKey: .remindsToStart)) ?? false,
            mealLeadMinutes: (try? c.decodeIfPresent(Int.self, forKey: .mealLeadMinutes)) ?? 120,
            startLeadMinutes: (try? c.decodeIfPresent(Int.self, forKey: .startLeadMinutes)) ?? 30,
            askTime: try? c.decodeIfPresent(ClockTime.self, forKey: .askTime),
            askingSince: try? c.decodeIfPresent(Date.self, forKey: .askingSince)
        )
    }

    /// The old "Remind me to train", folded into the daily question: asked on its days
    /// at its time, until you pick morning or evening person. Its days become your
    /// usual week, returned for the profile. Nothing changes for one that was off.
    public static func migrating(
        _ old: WorkoutReminderSchedule, now: Date
    ) -> (settings: ScheduleReminderSettings, usualWeekdays: Set<Int>?) {
        guard old.isOn, !old.weekdays.isEmpty else { return (ScheduleReminderSettings(), nil) }
        let settings = ScheduleReminderSettings(
            asksDaily: true,
            askTime: ClockTime(hour: old.hour, minute: old.minute),
            askingSince: now
        )
        return (settings, old.weekdays)
    }
}

// MARK: - Reminders

/// The three kinds of reminder.
public enum ReminderKind: String, CaseIterable, Sendable {
    /// "Training today?"
    case ask
    /// A meal before the session.
    case meal
    /// The session starts soon.
    case start

    /// The start of every identifier of this kind, which is how BodVod tells its own
    /// notifications apart from each other and from the rest alert.
    public var prefix: String { "bodvod.\(rawValue)." }
}

/// A reminder's notification identifier: its kind and the training day it is about,
/// such as "bodvod.meal.2026-11-04". A second request with the same identifier
/// replaces the first, so the same reminder is never waiting twice.
public struct ReminderID: Hashable, Sendable {
    public let kind: ReminderKind
    public let day: CalendarDay
    /// A meal reminder you put off for half an hour.
    public let isSnooze: Bool

    public init(kind: ReminderKind, day: CalendarDay, isSnooze: Bool = false) {
        self.kind = kind
        self.day = day
        self.isSnooze = isSnooze
    }

    public var string: String {
        kind.prefix + day.isoString + (isSnooze ? Self.snoozeSuffix : "")
    }

    /// Reads one of BodVod's schedule identifiers; `nil` for any other notification.
    public init?(_ identifier: String) {
        guard let kind = ReminderKind.allCases.first(where: { identifier.hasPrefix($0.prefix) })
        else { return nil }
        var rest = String(identifier.dropFirst(kind.prefix.count))
        let isSnooze = rest.hasSuffix(Self.snoozeSuffix)
        if isSnooze {
            rest = String(rest.dropLast(Self.snoozeSuffix.count))
        }
        guard let day = CalendarDay(isoString: rest), !isSnooze || kind == .meal else { return nil }
        self.init(kind: kind, day: day, isSnooze: isSnooze)
    }

    private static let snoozeSuffix = ".snooze"
}

/// One notification that should be waiting.
public struct ScheduledReminder: Hashable, Sendable {
    public let id: ReminderID
    /// When it goes off.
    public let fireDate: Date
    /// When the session starts, when there is a time.
    public let time: ClockTime?
    /// For a question: asked the evening before rather than on the day.
    public let isEveningBefore: Bool
    /// For a question: the day was planned on its own rather than from the usual week.
    public let isOneOff: Bool
    /// For a meal or start reminder: minutes from when it goes off to the start.
    public let minutesBefore: Int

    public init(
        id: ReminderID,
        fireDate: Date,
        time: ClockTime?,
        isEveningBefore: Bool = false,
        isOneOff: Bool = false,
        minutesBefore: Int = 0
    ) {
        self.id = id
        self.fireDate = fireDate
        self.time = time
        self.isEveningBefore = isEveningBefore
        self.isOneOff = isOneOff
        self.minutesBefore = minutesBefore
    }

    public var kind: ReminderKind { id.kind }
    public var day: CalendarDay { id.day }

    /// Which buttons it offers.
    public var category: ReminderCategory {
        switch kind {
        case .ask:
            switch (time != nil, isEveningBefore) {
            case (true, false): .askToday
            case (true, true): .askTomorrow
            case (false, false): .pickToday
            case (false, true): .pickTomorrow
            }
        case .meal: .meal
        case .start: .start
        }
    }

    /// The notification's words, with `timeText` as the phone shows the start time.
    ///
    /// Plain and specific, and never more than a time: App Review asks that
    /// notifications hold nothing sensitive, and the meal reminder is a suggestion,
    /// with no amounts, no bodyweight and nothing about health.
    public func text(timeText: String?) -> (title: String, body: String) {
        switch kind {
        case .ask:
            let title = isEveningBefore ? "Training tomorrow?" : "Training today?"
            guard let timeText else { return (title, "No time set for it yet.") }
            return (title, isOneOff ? "Planned for \(timeText)." : "Usual time: \(timeText).")
        case .meal:
            return (
                timeText.map { "Workout at \($0)" } ?? "Workout soon",
                "\(Self.timeToGo(minutesBefore)) to go. If it suits you, BodVod suggests a "
                    + "meal with some carbs and protein around now."
            )
        case .start:
            return (
                timeText.map { "Workout at \($0)" } ?? "Workout soon",
                "Starts in \(minutesBefore) minutes."
            )
        }
    }

    /// "Two hours", "An hour", "90 minutes".
    static func timeToGo(_ minutes: Int) -> String {
        switch minutes {
        case 60: "An hour"
        case 120: "Two hours"
        case 180: "Three hours"
        case 240: "Four hours"
        default: "\(minutes) minutes"
        }
    }
}

/// A set of buttons a reminder can offer. iOS shows only the first two when space is
/// short, so those are always the plain answers.
public enum ReminderCategory: String, CaseIterable, Sendable {
    case askToday = "bodvod.ask.today"
    case askTomorrow = "bodvod.ask.tomorrow"
    /// A question about a day with no time yet, so "Yes" needs a time first.
    case pickToday = "bodvod.ask.today.pick"
    case pickTomorrow = "bodvod.ask.tomorrow.pick"
    case meal = "bodvod.meal"
    case start = "bodvod.start"

    public var buttons: [ReminderButton] {
        switch self {
        case .askToday:
            [.init(.yes, "Yes"), .init(.notTraining, "Not today"), .init(.otherTime, "Other time…")]
        case .askTomorrow:
            [.init(.yes, "Yes"), .init(.notTraining, "Not tomorrow"), .init(.otherTime, "Other time…")]
        case .pickToday:
            [.init(.pickTime, "Pick a time…"), .init(.notTraining, "Not today")]
        case .pickTomorrow:
            [.init(.pickTime, "Pick a time…"), .init(.notTraining, "Not tomorrow")]
        case .meal:
            [
                .init(.snooze, "Snooze \(ReminderPlanner.snoozeMinutes) min"),
                .init(.notTraining, "Not training today"),
            ]
        case .start:
            [.init(.later, "1 hour later"), .init(.notTraining, "Not today")]
        }
    }
}

/// A button on a reminder.
public struct ReminderButton: Hashable, Sendable {
    public let action: ReminderAction
    public let title: String

    init(_ action: ReminderAction, _ title: String) {
        self.action = action
        self.title = title
    }
}

/// What a button does.
public enum ReminderAction: String, CaseIterable, Sendable {
    /// Training as planned.
    case yes = "bodvod.yes"
    /// Not training that day.
    case notTraining = "bodvod.not-training"
    /// Opens BodVod to choose another time.
    case otherTime = "bodvod.other-time"
    /// Opens BodVod to choose a time, for a day with none.
    case pickTime = "bodvod.pick-time"
    /// The meal reminder again in half an hour.
    case snooze = "bodvod.snooze"
    /// The session an hour later.
    case later = "bodvod.later"

    /// Whether it needs the app on screen. The others are answered without opening it.
    public var opensApp: Bool {
        self == .otherTime || self == .pickTime
    }
}

// MARK: - Answers

/// An answer from a notification button, kept on the phone until the app can write it
/// into your plan.
///
/// A button can be tapped while BodVod is closed, and the plan lives in the profile,
/// which is read from the encrypted store. So the answer waits here, and the app
/// writes it in the next time it opens.
public struct ScheduleAnswer: Codable, Sendable, Hashable {
    public enum Choice: String, Codable, Sendable {
        case yes
        case notTraining = "not_training"
        case later
    }

    public let day: CalendarDay
    public let choice: Choice
    /// The start time the notification was about.
    public let time: ClockTime?

    public init(day: CalendarDay, choice: Choice, time: ClockTime?) {
        self.day = day
        self.choice = choice
        self.time = time
    }
}

extension TrainingSchedule {
    /// Write in an answer from a notification. "Yes" to the plan already there changes
    /// nothing; "Not today" is not training that day, which is not a rest day.
    public mutating func apply(_ answer: ScheduleAnswer) {
        switch answer.choice {
        case .yes:
            guard let time = answer.time, plan(on: answer.day).time != time else { return }
            set(time, on: answer.day)
        case .notTraining:
            set(nil, on: answer.day)
        case .later:
            guard let time = answer.time ?? plan(on: answer.day).time else { return }
            set(ReminderPlanner.later(than: time), on: answer.day)
        }
    }
}

// MARK: - The planner

/// Works out which reminders should be waiting, and when each goes off.
///
/// Pure: a schedule, the settings, a calendar and what you have done in, reminders
/// out. The app hands the result to the notification centre, which keeps only
/// BodVod's own identifiers in line with it.
public struct ReminderPlanner: Sendable {
    public var schedule: TrainingSchedule
    public var settings: ScheduleReminderSettings
    /// Its time zone is the one plans are read in.
    public var calendar: Calendar
    /// Days with a workout logged or under way. Their reminders are done with.
    public var trainedDays: Set<CalendarDay>
    /// Days you made rest days in the check-in.
    public var restDays: Set<CalendarDay>
    /// Days you have already answered about.
    public var answeredDays: Set<CalendarDay>

    /// How far ahead reminders wait. Someone who stops opening BodVod hears nothing
    /// after this, with no message about it.
    public static let windowDays = 14
    /// Most reminders waiting at once. iOS keeps 64 for an app, and the rest alert and
    /// snoozed reminders need room too.
    public static let maximumPending = 48
    /// No question or meal reminder from 22:00 to 06:00.
    public static let quietStart = ClockTime(hour: 22, minute: 0)
    public static let quietEnd = ClockTime(hour: 6, minute: 0)
    /// When a morning person is asked, the evening before.
    public static let eveningAskTime = ClockTime(hour: 20, minute: 0)
    /// When everyone else is asked, that morning.
    public static let morningAskTime = ClockTime(hour: 9, minute: 0)
    /// How far a question on the day must come ahead of the day's first reminder, or
    /// of the session itself. Any later and it is asked the evening before instead.
    public static let askMarginMinutes = 60
    /// "Snooze 30 min".
    public static let snoozeMinutes = 30
    /// "1 hour later".
    public static let laterMinutes = 60
    /// Questions in a row left unanswered before Today asks whether to keep them.
    public static let unansweredLimit = 5

    public init(
        schedule: TrainingSchedule,
        settings: ScheduleReminderSettings,
        calendar: Calendar,
        trainedDays: Set<CalendarDay> = [],
        restDays: Set<CalendarDay> = [],
        answeredDays: Set<CalendarDay> = []
    ) {
        self.schedule = schedule
        self.settings = settings
        self.calendar = calendar
        self.trainedDays = trainedDays
        self.restDays = restDays
        self.answeredDays = answeredDays
    }

    /// Every reminder that should be waiting at `now`: soonest first, within
    /// ``windowDays``, and no more than ``maximumPending``.
    public func reminders(now: Date) -> [ScheduledReminder] {
        guard settings.isAnyOn else { return [] }
        let today = CalendarDay(now, calendar: calendar)
        let end = now.addingTimeInterval(Double(Self.windowDays) * 24 * 3600)
        let all = (0...Self.windowDays).flatMap { reminders(for: today.adding(days: $0), now: now) }
        return Array(
            all.filter { $0.fireDate <= end }
                .sorted { ($0.fireDate, $0.id.string) < ($1.fireDate, $1.id.string) }
                .prefix(Self.maximumPending)
        )
    }

    /// The reminders about one training day that are still to come at `now`. Nothing
    /// for a day already trained, made a rest day, or ruled out.
    public func reminders(for day: CalendarDay, now: Date) -> [ScheduledReminder] {
        guard !trainedDays.contains(day), !restDays.contains(day) else { return [] }
        let plan = schedule.plan(on: day)
        var found = sessionReminders(for: day, plan: plan)
        if settings.asksDaily, !answeredDays.contains(day),
           let ask = question(about: day, plan: plan, firstEvent: firstEvent(on: day, plan: plan))
        {
            found.insert(ask, at: 0)
        }
        return found.filter { $0.fireDate > now }
    }

    /// The meal and start reminders for a day's session, whether or not they have gone off.
    func sessionReminders(for day: CalendarDay, plan: DayPlan) -> [ScheduledReminder] {
        guard plan.isTraining, let time = plan.time else { return [] }
        let session = day.at(time, in: calendar)
        var found: [ScheduledReminder] = []
        if settings.remindsToEat {
            let fire = session.addingTimeInterval(-Double(settings.mealLeadMinutes) * 60)
            // Getting up early to eat isn't practical, so early sessions get none.
            if !isQuiet(fire) {
                found.append(ScheduledReminder(
                    id: ReminderID(kind: .meal, day: day), fireDate: fire, time: time,
                    minutesBefore: settings.mealLeadMinutes
                ))
            }
        }
        if settings.remindsToStart {
            // Follows your own time, however early: you picked it.
            found.append(ScheduledReminder(
                id: ReminderID(kind: .start, day: day),
                fireDate: session.addingTimeInterval(-Double(settings.startLeadMinutes) * 60),
                time: time,
                minutesBefore: settings.startLeadMinutes
            ))
        }
        return found
    }

    /// The first thing that happens on a training day: a reminder, or the session itself.
    func firstEvent(on day: CalendarDay, plan: DayPlan) -> Date? {
        guard plan.isTraining, let time = plan.time else { return nil }
        let reminders = sessionReminders(for: day, plan: plan).map(\.fireDate)
        return (reminders + [day.at(time, in: calendar)]).min()
    }

    /// The question about `day`, before anything else that day. With a usual week it is
    /// asked on the days you train, as a quick check; without one, on every day you
    /// have not ruled out.
    func question(about day: CalendarDay, plan: DayPlan, firstEvent: Date?) -> ScheduledReminder? {
        guard isAskedAbout(plan) else { return nil }
        var eveningBefore = settings.askTime == nil && schedule.rhythm == .morning
        var fire = day.adding(days: -1).at(Self.eveningAskTime, in: calendar)
        if !eveningBefore {
            let sameDay = day.at(settings.askTime ?? Self.morningAskTime, in: calendar)
            let tooLate = firstEvent.map {
                sameDay.addingTimeInterval(Double(Self.askMarginMinutes) * 60) > $0
            } ?? false
            if isQuiet(sameDay) || tooLate {
                eveningBefore = true
            } else {
                fire = sameDay
            }
        }
        var isOneOff = false
        if case .planned = plan { isOneOff = true }
        // A day with nothing planned is asked about at your usual time, if you have one,
        // so "Yes" can plan it.
        return ScheduledReminder(
            id: ReminderID(kind: .ask, day: day), fireDate: fire,
            time: plan == .none ? schedule.usualTime : plan.time,
            isEveningBefore: eveningBefore, isOneOff: isOneOff
        )
    }

    /// Whether a day with this plan gets the question at all.
    func isAskedAbout(_ plan: DayPlan) -> Bool {
        switch plan {
        case .notTraining: false
        case .none: !schedule.hasUsualWeek
        case .usual, .planned: true
        }
    }

    /// Whether `date` falls in the quiet hours, 22:00 to 06:00.
    public func isQuiet(_ date: Date) -> Bool {
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        let minutes = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
        return minutes >= Self.quietStart.minutesSinceMidnight
            || minutes < Self.quietEnd.minutesSinceMidnight
    }

    /// The meal reminder again in half an hour, if that is still before the session.
    public func snoozedMeal(for day: CalendarDay, time: ClockTime, now: Date) -> ScheduledReminder? {
        let session = day.at(time, in: calendar)
        // Whole minutes, so it lands where a calendar trigger can put it.
        let fire = now.addingTimeInterval(Double(Self.snoozeMinutes) * 60)
        let minute = Date(
            timeIntervalSinceReferenceDate: (fire.timeIntervalSinceReferenceDate / 60).rounded(.down) * 60
        )
        let minutesLeft = Int((session.timeIntervalSince(minute) / 60).rounded())
        guard minutesLeft >= 5 else { return nil }
        return ScheduledReminder(
            id: ReminderID(kind: .meal, day: day, isSnooze: true),
            fireDate: minute, time: time, minutesBefore: minutesLeft
        )
    }

    /// Whether a notification already on screen still says something true at `now`.
    /// `time` is the start time it was about. A question stays until its day is
    /// decided; a meal or start reminder until the session starts, is moved, or is off.
    public func isCurrent(_ id: ReminderID, time: ClockTime?, now: Date) -> Bool {
        let today = CalendarDay(now, calendar: calendar)
        guard id.day >= today, !trainedDays.contains(id.day), !restDays.contains(id.day)
        else { return false }
        let plan = schedule.plan(on: id.day)
        switch id.kind {
        case .ask:
            return settings.asksDaily && !answeredDays.contains(id.day) && isAskedAbout(plan)
        case .meal, .start:
            guard id.kind == .meal ? settings.remindsToEat : settings.remindsToStart,
                  plan.isTraining, let planned = plan.time, planned == time
            else { return false }
            return id.day.at(planned, in: calendar) > now
        }
    }

    /// How many questions in a row went unanswered, counting back from `now` to when
    /// asking began. Answering, logging a workout or taking a rest day ends the run.
    public func unansweredQuestions(now: Date) -> Int {
        guard settings.asksDaily else { return 0 }
        let since = settings.askingSince ?? .distantPast
        let today = CalendarDay(now, calendar: calendar)
        var count = 0
        for back in 0...Self.windowDays {
            let day = today.adding(days: -back)
            let plan = schedule.plan(on: day)
            guard let ask = question(
                about: day, plan: plan, firstEvent: firstEvent(on: day, plan: plan)
            ) else {
                if plan == .notTraining { break }
                continue
            }
            guard ask.fireDate <= now else { continue }
            guard ask.fireDate >= since else { break }
            if answeredDays.contains(day) || trainedDays.contains(day) || restDays.contains(day) {
                break
            }
            count += 1
        }
        return count
    }

    /// An hour after `time`, kept within the day.
    public static func later(than time: ClockTime) -> ClockTime {
        ClockTime(minutesSinceMidnight: time.minutesSinceMidnight + laterMinutes)
    }
}
