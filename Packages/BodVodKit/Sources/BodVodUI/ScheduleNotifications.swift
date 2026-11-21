import BodVodCore
import Foundation
import UserNotifications

// The schedule's reminders on the phone: the switches and answers kept in the phone's
// settings, and keeping the notification centre in line with the plan.
//
// Local notifications, like the rest alert: scheduled on the phone and nothing sent
// anywhere. Which reminders and when is decided in Core (`ReminderPlanner`); this file
// stores what it needs and talks to the notification centre.

/// What the schedule's reminders keep on this phone.
enum ScheduleStorage {
    static let settingsKey = "scheduleReminders.v1"
    static let answersKey = "scheduleAnswers.v1"
    static let answeredKey = "scheduleAnsweredDays.v1"
    static let dayToPlanKey = "scheduleDayToPlan.v1"
    static let timeSuggestionDismissedKey = "scheduleTimeSuggestionDismissed.v1"

    /// Posted on the main thread after a reminder's button was tapped, so an open app
    /// can write the answer in straight away.
    static let didAnswer = Notification.Name("BodVodScheduleReminderAnswered")

    /// Answered days are kept this long, for counting unanswered questions.
    static let answeredRetentionDays = 30
    /// Most answers waiting for the app to open. Far more than a fortnight of reminders
    /// can produce.
    static let answerLimit = 60

    /// Answers are written by the notification delegate, off the main actor, and taken
    /// by the app on it. Each change reads and writes the list under this lock.
    private static let lock = NSLock()

    static var settings: ScheduleReminderSettings {
        get { read(ScheduleReminderSettings.self, settingsKey) ?? ScheduleReminderSettings() }
        set { write(newValue, settingsKey) }
    }

    /// Whether the switches were ever saved on this phone.
    static var hasSettings: Bool {
        UserDefaults.standard.data(forKey: settingsKey) != nil
    }

    /// Keep an answer for the app to write into the plan.
    static func queue(_ answer: ScheduleAnswer) {
        locked {
            let answers = (read([ScheduleAnswer].self, answersKey) ?? []) + [answer]
            write(Array(answers.suffix(answerLimit)), answersKey)
        }
    }

    /// The answers waiting, in the order they were given, and forget them.
    static func takeAnswers() -> [ScheduleAnswer] {
        locked {
            let answers = read([ScheduleAnswer].self, answersKey) ?? []
            UserDefaults.standard.removeObject(forKey: answersKey)
            return answers
        }
    }

    /// Days already answered about, from a notification or by planning them in the app.
    static var answeredDays: Set<CalendarDay> {
        Set(read([CalendarDay].self, answeredKey) ?? [])
    }

    static func markAnswered(_ day: CalendarDay, today: CalendarDay) {
        locked {
            let oldest = today.adding(days: -answeredRetentionDays)
            var days = Set(read([CalendarDay].self, answeredKey) ?? []).filter { $0 >= oldest }
            days.insert(day)
            write(days.sorted(), answeredKey)
        }
    }

    /// A day to open the time picker for, from "Other time…", "Pick a time…", or a tap
    /// on a question. Taken once.
    static func takeDayToPlan() -> CalendarDay? {
        locked {
            let day = UserDefaults.standard.string(forKey: dayToPlanKey).flatMap(CalendarDay.init(isoString:))
            UserDefaults.standard.removeObject(forKey: dayToPlanKey)
            return day
        }
    }

    static func setDayToPlan(_ day: CalendarDay) {
        locked {
            UserDefaults.standard.set(day.isoString, forKey: dayToPlanKey)
        }
    }

    /// The day "Not now" was last tapped on the usual time suggestion.
    static var timeSuggestionDismissed: CalendarDay? {
        get {
            UserDefaults.standard.string(forKey: timeSuggestionDismissedKey)
                .flatMap(CalendarDay.init(isoString:))
        }
        set { UserDefaults.standard.set(newValue?.isoString, forKey: timeSuggestionDismissedKey) }
    }

    private static func locked<T>(_ body: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body()
    }

    private static func read<Value: Decodable>(_ type: Value.Type, _ key: String) -> Value? {
        guard let data = UserDefaults.standard.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    private static func write<Value: Encodable>(_ value: Value, _ key: String) {
        if let data = try? JSONEncoder().encode(value) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }
}

/// Whether BodVod may show notifications: one answer for the rest alert and the
/// schedule's reminders alike.
enum NotificationPermission {
    /// `asking` shows the system's question the first time; it is only ever passed for a
    /// switch someone just turned on.
    static func isAllowed(asking: Bool) async -> Bool {
        // Without an app bundle there is no notification centre to ask.
        guard Bundle.main.bundleIdentifier != nil else { return true }
        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        switch settings.authorizationStatus {
        case .notDetermined:
            guard asking else { return false }
            return (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
        case .denied:
            return false
        default:
            return true
        }
    }
}

/// The notification centre side of the schedule's reminders, kept off the main actor
/// like the rest alert's.
enum ScheduleNotificationCenter {
    private static var isAvailable: Bool {
        Bundle.main.bundleIdentifier != nil
    }

    /// Groups the schedule's notifications together in Notification Center.
    private static let thread = "bodvod.schedule"

    /// The buttons each kind of reminder offers. Registered at launch, before any
    /// notification can arrive.
    static func registerCategories() {
        guard isAvailable else { return }
        let categories = ReminderCategory.allCases.map { category in
            UNNotificationCategory(
                identifier: category.rawValue,
                actions: category.buttons.map { button in
                    UNNotificationAction(
                        identifier: button.action.rawValue,
                        title: button.title,
                        // Answering needs the phone unlocked, so nobody can change your
                        // plan from a locked phone.
                        options: button.action.opensApp ? [.foreground] : [.authenticationRequired]
                    )
                },
                intentIdentifiers: [],
                options: []
            )
        }
        UNUserNotificationCenter.current().setNotificationCategories(Set(categories))
    }

    /// Put the waiting reminders in line with the planner, changing only what differs and
    /// only BodVod's own schedule reminders: never everything at once, which could also
    /// take the rest alert, and which iOS has been seen to finish after the adds that
    /// follow it. Notifications already on screen that are no longer true are taken down.
    static func sync(_ planner: ReminderPlanner, now: Date) async {
        guard isAvailable else { return }
        let center = UNUserNotificationCenter.current()
        let wanted = Dictionary(
            planner.reminders(now: now).map { ($0.id.string, $0) }, uniquingKeysWith: { first, _ in first }
        )

        var stale: [String] = []
        var unchanged: Set<String> = []
        for request in await center.pendingNotificationRequests() {
            guard let id = ReminderID(request.identifier) else { continue }
            if id.isSnooze {
                // Snoozed by a tap, so not something the planner makes: it stays while
                // the session it is about still stands.
                if !planner.isCurrent(id, time: time(in: request.content), now: now) {
                    stale.append(request.identifier)
                }
            } else if let reminder = wanted[request.identifier] {
                if matches(request, reminder) {
                    unchanged.insert(request.identifier)
                }
            } else {
                stale.append(request.identifier)
            }
        }
        if !stale.isEmpty {
            center.removePendingNotificationRequests(withIdentifiers: stale)
        }

        // Never asks: permission is asked for only when a switch is turned on.
        if await NotificationPermission.isAllowed(asking: false) {
            for (identifier, reminder) in wanted where !unchanged.contains(identifier) {
                try? await center.add(request(for: reminder))
            }
        }

        let outOfDate = await center.deliveredNotifications().compactMap { delivered -> String? in
            let request = delivered.request
            guard let id = ReminderID(request.identifier) else { return nil }
            return planner.isCurrent(id, time: time(in: request.content), now: now)
                ? nil : request.identifier
        }
        if !outOfDate.isEmpty {
            center.removeDeliveredNotifications(withIdentifiers: outOfDate)
        }
    }

    /// Schedule reminders, replacing any waiting with the same identifiers.
    static func add(_ reminders: [ScheduledReminder]) async {
        guard isAvailable, !reminders.isEmpty, await NotificationPermission.isAllowed(asking: false)
        else { return }
        let center = UNUserNotificationCenter.current()
        for reminder in reminders {
            try? await center.add(request(for: reminder))
        }
    }

    /// Withdraw a day's meal and start reminders, waiting or on screen.
    static func withdrawSession(on day: CalendarDay) {
        guard isAvailable else { return }
        let identifiers = [
            ReminderID(kind: .meal, day: day),
            ReminderID(kind: .meal, day: day, isSnooze: true),
            ReminderID(kind: .start, day: day),
        ].map(\.string)
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: identifiers)
        center.removeDeliveredNotifications(withIdentifiers: identifiers)
    }

    private static func request(for reminder: ScheduledReminder) -> UNNotificationRequest {
        let content = UNMutableNotificationContent()
        let words = reminder.text(timeText: reminder.time?.formatted())
        content.title = words.title
        content.body = words.body
        content.sound = .default
        content.categoryIdentifier = reminder.category.rawValue
        content.threadIdentifier = thread
        // What the buttons need when they are tapped with BodVod closed.
        var info = ["day": reminder.day.isoString]
        if let time = reminder.time {
            info["time"] = time.isoString
        }
        content.userInfo = info

        // A date on the clock rather than a delay, so it keeps to the local time if the
        // phone changes time zone before it goes off.
        let parts = Calendar.current.dateComponents(
            [.year, .month, .day, .hour, .minute], from: reminder.fireDate
        )
        return UNNotificationRequest(
            identifier: reminder.id.string,
            content: content,
            trigger: UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)
        )
    }

    /// Whether a waiting request already says and does exactly what `reminder` would.
    private static func matches(_ request: UNNotificationRequest, _ reminder: ScheduledReminder) -> Bool {
        guard let trigger = request.trigger as? UNCalendarNotificationTrigger,
              let next = trigger.nextTriggerDate(),
              abs(next.timeIntervalSince(reminder.fireDate)) < 1
        else { return false }
        let words = reminder.text(timeText: reminder.time?.formatted())
        return request.content.title == words.title
            && request.content.body == words.body
            && request.content.categoryIdentifier == reminder.category.rawValue
            && time(in: request.content) == reminder.time
    }

    private static func time(in content: UNNotificationContent) -> ClockTime? {
        (content.userInfo["time"] as? String).flatMap(ClockTime.init(isoString:))
    }
}

/// Answers from the reminders' buttons.
///
/// The notification centre's delegate, set before launch finishes, which iOS needs for
/// a button to reach the app. Not tied to the main actor: iOS calls it on a queue of
/// its own, and with BodVod closed it runs before anything has loaded. So it writes the
/// answer down for the app to pick up when it opens, and puts that day's reminders
/// right itself from what the notification says.
///
/// It leaves out `willPresent` on purpose: without it, iOS keeps a notification for the
/// app on screen to itself, which is what stops the rest alert doubling up the timer.
final class NotificationResponder: NSObject, UNUserNotificationCenterDelegate, Sendable {
    static let shared = NotificationResponder()

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse
    ) async {
        let request = response.notification.request
        let action = ReminderAction(rawValue: response.actionIdentifier)
        let tapped = response.actionIdentifier == UNNotificationDefaultActionIdentifier
        // A tap on the notification itself, or a button that opens the app, goes to the
        // screen it is about rather than wherever BodVod was left.
        if tapped || action?.opensApp == true,
           let destination = NotificationTaps.destination(for: request.identifier) {
            NotificationTaps.record(destination)
            await MainActor.run {
                NotificationCenter.default.post(name: NotificationTaps.didTap, object: nil)
            }
        }
        guard let id = ReminderID(request.identifier) else { return }
        let time = (request.content.userInfo["time"] as? String).flatMap(ClockTime.init(isoString:))
        await Self.answer(id, time: time, action: action, tapped: tapped, now: Date())
        await MainActor.run {
            NotificationCenter.default.post(name: ScheduleStorage.didAnswer, object: nil)
        }
    }

    static func answer(
        _ id: ReminderID, time: ClockTime?, action: ReminderAction?, tapped: Bool, now: Date
    ) async {
        let calendar = Calendar.current
        let today = CalendarDay(now, calendar: calendar)
        let settings = ScheduleStorage.settings
        let day = id.day

        /// The day's meal and start reminders for a session at `time`.
        func sessionReminders(at time: ClockTime) -> [ScheduledReminder] {
            var schedule = TrainingSchedule()
            schedule.set(time, on: day)
            return ReminderPlanner(
                schedule: schedule, settings: settings, calendar: calendar, answeredDays: [day]
            ).reminders(for: day, now: now)
        }

        switch action {
        case .yes:
            ScheduleStorage.queue(ScheduleAnswer(day: day, choice: .yes, time: time))
            ScheduleStorage.markAnswered(day, today: today)
            if let time {
                await ScheduleNotificationCenter.add(sessionReminders(at: time))
            }
        case .notTraining:
            ScheduleStorage.queue(ScheduleAnswer(day: day, choice: .notTraining, time: time))
            ScheduleStorage.markAnswered(day, today: today)
            ScheduleNotificationCenter.withdrawSession(on: day)
        case .later:
            guard let time else { return }
            ScheduleStorage.queue(ScheduleAnswer(day: day, choice: .later, time: time))
            ScheduleStorage.markAnswered(day, today: today)
            ScheduleNotificationCenter.withdrawSession(on: day)
            await ScheduleNotificationCenter.add(sessionReminders(at: ReminderPlanner.later(than: time)))
        case .snooze:
            guard let time else { return }
            let planner = ReminderPlanner(
                schedule: TrainingSchedule(), settings: settings, calendar: calendar
            )
            if let snoozed = planner.snoozedMeal(for: day, time: time, now: now) {
                await ScheduleNotificationCenter.add([snoozed])
            }
        case .otherTime, .pickTime:
            ScheduleStorage.setDayToPlan(day)
        case nil:
            // A tap on a question opens the time picker for its day; a tap on anything
            // else just opens the app.
            if tapped, id.kind == .ask {
                ScheduleStorage.setDayToPlan(day)
            }
        }
    }
}

/// The screen a tapped notification opens.
enum NotificationDestination: Sendable, Equatable {
    /// Today, where the day's plan is.
    case today
    /// The workout in progress.
    case workout
    /// The workout if one is in progress, otherwise Today, where it starts.
    case startWorkout
}

/// Where the last tapped notification asked to go, until the app opens it.
///
/// Written by the notification delegate, which iOS calls on a queue of its own and,
/// with BodVod closed, before the app has loaded. Kept in memory: a tap launches the
/// app, so it is the same run that reads it.
enum NotificationTaps {
    /// Posted on the main thread after a notification was tapped.
    static let didTap = Notification.Name("BodVodNotificationTapped")

    private static let lock = NSLock()
    nonisolated(unsafe) private static var pending: NotificationDestination?

    static func destination(for identifier: String) -> NotificationDestination? {
        if identifier == RestAlertCenter.identifier { return .workout }
        guard let id = ReminderID(identifier) else { return nil }
        switch id.kind {
        case .ask, .meal: return .today
        case .start: return .startWorkout
        }
    }

    static func record(_ destination: NotificationDestination) {
        lock.lock()
        defer { lock.unlock() }
        pending = destination
    }

    /// The waiting destination, taken once.
    static func take() -> NotificationDestination? {
        lock.lock()
        defer { lock.unlock() }
        let destination = pending
        pending = nil
        return destination
    }
}

/// Sets notifications up before launch finishes: the reminders' buttons, and who
/// answers them. Called from the app's `init`.
public enum NotificationSetup {
    @MainActor
    public static func install() {
        guard Bundle.main.bundleIdentifier != nil else { return }
        UNUserNotificationCenter.current().delegate = NotificationResponder.shared
        ScheduleNotificationCenter.registerCategories()
    }
}
