import BodVodCore
import Foundation
import UserNotifications

// Reminders that a workout is waiting, on the days and at the time you pick.
//
// Local notifications, like the rest alert: scheduled on the phone and nothing sent
// anywhere. Off until turned on in Settings, and asking for permission only then.

enum WorkoutReminders {
    static let storageKey = "workoutReminders.v1"
    private static let identifierPrefix = "bodvod.workout-reminder."

    /// The saved schedule, or the default (off) when none was saved or it can't be read.
    static var schedule: WorkoutReminderSchedule {
        guard let data = UserDefaults.standard.data(forKey: storageKey),
              let saved = try? JSONDecoder().decode(WorkoutReminderSchedule.self, from: data)
        else { return WorkoutReminderSchedule() }
        return saved
    }

    /// Save a schedule and put the phone's reminders in line with it. Returns
    /// `false` when reminders are on but notifications are not allowed.
    @discardableResult
    static func apply(_ schedule: WorkoutReminderSchedule) async -> Bool {
        if let data = try? JSONEncoder().encode(schedule) {
            UserDefaults.standard.set(data, forKey: storageKey)
        }
        // Without an app bundle there is no notification centre to talk to.
        guard Bundle.main.bundleIdentifier != nil else { return true }
        let center = UNUserNotificationCenter.current()
        let old = (1...7).map { identifierPrefix + String($0) }
        center.removePendingNotificationRequests(withIdentifiers: old)
        guard schedule.isOn, !schedule.weekdays.isEmpty else { return true }

        let settings = await center.notificationSettings()
        switch settings.authorizationStatus {
        case .notDetermined:
            let granted = (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
            guard granted else { return false }
        case .denied:
            return false
        default:
            break
        }

        for components in schedule.triggers {
            let content = UNMutableNotificationContent()
            content.title = "Today's workout is ready"
            content.body = "Open BodVod to see the plan. Skip it if today isn't the day."
            content.sound = .default
            let request = UNNotificationRequest(
                identifier: identifierPrefix + String(components.weekday ?? 0),
                content: content,
                trigger: UNCalendarNotificationTrigger(dateMatching: components, repeats: true)
            )
            try? await center.add(request)
        }
        return true
    }
}
