import BodVodCore
import Foundation
import UserNotifications

// The old "Remind me to train": a repeating notification on the days and at the time
// you picked. The daily question about your schedule replaced it, and this is what is
// left of it: reading what an earlier version saved, once, so the app can carry it over.

enum LegacyWorkoutReminders {
    static let storageKey = "workoutReminders.v1"
    private static let identifierPrefix = "bodvod.workout-reminder."

    /// The saved reminder, taken once: what was saved is forgotten and its repeating
    /// notifications are withdrawn, since the daily question takes over from them.
    /// `nil` when nothing was ever saved. One that can't be read comes back off.
    static func take() -> WorkoutReminderSchedule? {
        guard let data = UserDefaults.standard.data(forKey: storageKey) else { return nil }
        UserDefaults.standard.removeObject(forKey: storageKey)
        // Without an app bundle there is no notification centre to talk to.
        if Bundle.main.bundleIdentifier != nil {
            UNUserNotificationCenter.current().removePendingNotificationRequests(
                withIdentifiers: (1...7).map { identifierPrefix + String($0) }
            )
        }
        return (try? JSONDecoder().decode(WorkoutReminderSchedule.self, from: data))
            ?? WorkoutReminderSchedule()
    }
}
