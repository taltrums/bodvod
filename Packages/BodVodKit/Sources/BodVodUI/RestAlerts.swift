import Foundation
import UserNotifications

// The rest timer's alert for when the phone is locked or BodVod is not on screen.
//
// A local notification scheduled when a rest starts and withdrawn when it is skipped,
// replaced, or the workout ends — so it only ever fires for the rest actually running.
// Local means local: it is scheduled on the phone, and nothing goes to a server.
//
// While BodVod is on screen the timer card and a tap of haptic feedback do the job,
// and iOS keeps a notification for the app in front to itself, so it never doubles up.

/// Schedules and withdraws the one rest alert.
@MainActor
enum RestAlerts {
    /// The rest the pending alert is for, or `nil` once it was withdrawn.
    private static var scheduledFor: Date?
    /// The last scheduling still running. Each waits for the one before it, so two
    /// rests started close together can never finish out of order and leave the
    /// older rest's alert standing.
    private static var inFlight: Task<Void, Never>?

    /// Alert when the rest ending at `date` is up, replacing any earlier one. Asks for
    /// permission the first time; does nothing when the setting is off or permission
    /// was refused.
    static func schedule(at date: Date, next exerciseName: String?) {
        guard RestAlertCenter.isEnabled else { return }
        scheduledFor = date
        let previous = inFlight
        inFlight = Task {
            await previous?.value
            // Replaced or withdrawn while waiting its turn: nothing to do.
            guard scheduledFor == date else { return }
            await RestAlertCenter.replace(at: date, next: exerciseName)
            // Withdrawn while it was being set up.
            if scheduledFor != date {
                RestAlertCenter.withdraw()
            }
        }
    }

    /// Withdraw the alert: the rest was skipped, or the workout is over.
    static func cancel() {
        scheduledFor = nil
        RestAlertCenter.withdraw()
    }
}

/// The notification centre side, kept off the main actor.
enum RestAlertCenter {
    /// The Settings switch, on by default.
    static let enabledKey = "restAlertsEnabled"
    private static let identifier = "bodvod.rest-timer"

    static var isEnabled: Bool {
        UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true
    }

    /// Notifications need an app bundle: without one — the engine run straight from
    /// `swift run` — the notification centre does not exist, and asking for it throws.
    private static var isAvailable: Bool {
        Bundle.main.bundleIdentifier != nil
    }

    static func replace(at date: Date, next exerciseName: String?) async {
        guard isAvailable else { return }
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [identifier])

        let settings = await center.notificationSettings()
        switch settings.authorizationStatus {
        case .notDetermined:
            let granted = (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
            guard granted else { return }
        case .denied:
            return
        default:
            break
        }

        let seconds = date.timeIntervalSinceNow
        guard seconds >= 1 else { return }

        let content = UNMutableNotificationContent()
        content.title = "Rest is up"
        content.body = exerciseName.map { "Next set: \($0)." } ?? "Time for your next set."
        content.sound = .default

        let request = UNNotificationRequest(
            identifier: identifier,
            content: content,
            trigger: UNTimeIntervalNotificationTrigger(timeInterval: seconds, repeats: false)
        )
        try? await center.add(request)
    }

    static func withdraw() {
        guard isAvailable else { return }
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [identifier])
        center.removeDeliveredNotifications(withIdentifiers: [identifier])
    }
}
