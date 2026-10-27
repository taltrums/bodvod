import Foundation
import Observation
import UserNotifications

struct ScheduledWorkout: Identifiable, Codable, Hashable, Sendable {
    var id: UUID
    var startsAt: Date
    var title: String
    var notes: String

    init(id: UUID = UUID(), startsAt: Date, title: String = "Workout", notes: String = "") {
        self.id = id
        self.startsAt = startsAt
        self.title = title.isEmpty ? "Workout" : title
        self.notes = notes
    }
}

enum PreferredWorkoutTime: String, Codable, CaseIterable, Sendable {
    case morning
    case evening

    var title: String {
        switch self {
        case .morning: "Morning"
        case .evening: "Evening"
        }
    }

    var suggestedHour: Int {
        switch self {
        case .morning: 7
        case .evening: 18
        }
    }

    var promptHour: Int {
        switch self {
        case .morning: 6
        case .evening: 19
        }
    }

    var promptMinute: Int {
        switch self {
        case .morning: 30
        case .evening: 0
        }
    }

    var promptTitle: String {
        switch self {
        case .morning: "Planning a workout today?"
        case .evening: "Planning a workout tomorrow?"
        }
    }

    var promptBody: String {
        switch self {
        case .morning: "Choose a time for the gym, or take a rest day."
        case .evening: "Choose a time for tomorrow, or take a rest day."
        }
    }
}

struct WorkoutCalendarPreferences: Codable, Sendable, Hashable {
    var mealReminderEnabled = false
    var workoutReminderEnabled = false
    var planningPromptEnabled = false
    var preferredTime: PreferredWorkoutTime = .evening
}

@MainActor
@Observable
final class WorkoutCalendarStore {
    static let shared = WorkoutCalendarStore()

    private(set) var workouts: [ScheduledWorkout]
    private(set) var preferences: WorkoutCalendarPreferences
    private(set) var notificationsBlocked = false

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var notificationTask: Task<Void, Never>?

    private let workoutsKey = "workoutCalendar.workouts.v1"
    private let preferencesKey = "workoutCalendar.preferences.v1"
    private let dismissedPromptKey = "workoutCalendar.dismissedPromptDay.v1"
    private let notificationPrefix = "bodvod.workout-calendar."

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: "workoutCalendar.workouts.v1"),
           let saved = try? JSONDecoder().decode([ScheduledWorkout].self, from: data)
        {
            workouts = saved.sorted { $0.startsAt < $1.startsAt }
        } else {
            workouts = []
        }
        if let data = defaults.data(forKey: "workoutCalendar.preferences.v1"),
           let saved = try? JSONDecoder().decode(WorkoutCalendarPreferences.self, from: data)
        {
            preferences = saved
        } else {
            preferences = WorkoutCalendarPreferences()
        }
    }

    var planningDate: Date {
        let today = Calendar.current.startOfDay(for: Date())
        let offset = preferences.preferredTime == .evening ? 1 : 0
        return Calendar.current.date(byAdding: .day, value: offset, to: today) ?? today
    }

    func hasWorkout(on date: Date) -> Bool {
        workouts.contains { Calendar.current.isDate($0.startsAt, inSameDayAs: date) }
    }

    func promptWasDismissed(for date: Date) -> Bool {
        guard let dismissed = defaults.object(forKey: dismissedPromptKey) as? Date else {
            return false
        }
        return Calendar.current.isDate(dismissed, inSameDayAs: date)
    }

    func dismissPrompt(for date: Date) {
        defaults.set(Calendar.current.startOfDay(for: date), forKey: dismissedPromptKey)
    }

    func save(_ workout: ScheduledWorkout) {
        workouts.removeAll { $0.id == workout.id }
        workouts.append(workout)
        workouts.sort { $0.startsAt < $1.startsAt }
        persistWorkouts()
        Task { await refreshNotifications(requestPermission: true) }
    }

    func remove(_ workout: ScheduledWorkout) {
        workouts.removeAll { $0.id == workout.id }
        persistWorkouts()
        Task { await refreshNotifications(requestPermission: false) }
    }

    func clearWorkouts() {
        workouts = []
        defaults.removeObject(forKey: dismissedPromptKey)
        persistWorkouts()
        Task { await refreshNotifications(requestPermission: false) }
    }

    func updatePreferences(_ updated: WorkoutCalendarPreferences) {
        preferences = updated
        if let data = try? JSONEncoder().encode(updated) {
            defaults.set(data, forKey: preferencesKey)
        }
        Task {
            await refreshNotifications(
                requestPermission: updated.mealReminderEnabled
                    || updated.workoutReminderEnabled
                    || updated.planningPromptEnabled
            )
        }
    }

    func refreshNotifications(requestPermission: Bool) async {
        let previous = notificationTask
        let task = Task { [weak self] in
            await previous?.value
            await self?.reconcileNotifications(requestPermission: requestPermission)
        }
        notificationTask = task
        await task.value
    }

    private func reconcileNotifications(requestPermission: Bool) async {
        guard Bundle.main.bundleIdentifier != nil else { return }
        let center = UNUserNotificationCenter.current()
        let existing = await center.pendingNotificationRequests()
            .filter { $0.identifier.hasPrefix(notificationPrefix) }
            .map(\.identifier)
        center.removePendingNotificationRequests(withIdentifiers: existing)

        let hasFutureWorkoutReminder = workouts.contains { $0.startsAt > Date() }
            && (preferences.mealReminderEnabled || preferences.workoutReminderEnabled)
        let hasPlanningPrompts = preferences.planningPromptEnabled
        guard hasFutureWorkoutReminder || hasPlanningPrompts else {
            notificationsBlocked = false
            return
        }

        let settings = await center.notificationSettings()
        switch settings.authorizationStatus {
        case .notDetermined:
            guard requestPermission else { return }
            let granted = (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
            guard granted else {
                notificationsBlocked = true
                return
            }
        case .denied:
            notificationsBlocked = true
            return
        default:
            break
        }
        notificationsBlocked = false

        let now = Date()
        for workout in workouts where workout.startsAt > now {
            if preferences.mealReminderEnabled,
               let mealTime = Calendar.current.date(byAdding: .hour, value: -2, to: workout.startsAt),
               mealTime > now
            {
                await schedule(
                    id: "\(notificationPrefix)\(workout.id.uuidString).meal",
                    title: "Time for a pre-workout meal",
                    body: "If it suits you, have a meal with carbs and protein before your workout.",
                    at: mealTime,
                    center: center
                )
            }
            if preferences.workoutReminderEnabled,
               let startReminder = Calendar.current.date(byAdding: .minute, value: -30, to: workout.startsAt),
               startReminder > now
            {
                await schedule(
                    id: "\(notificationPrefix)\(workout.id.uuidString).start",
                    title: "Workout in 30 minutes",
                    body: "\(workout.title) starts at \(workout.startsAt.formatted(date: .omitted, time: .shortened)).",
                    at: startReminder,
                    center: center
                )
            }
        }

        if preferences.planningPromptEnabled {
            for offset in 0..<7 {
                guard let promptDay = Calendar.current.date(byAdding: .day, value: offset, to: Calendar.current.startOfDay(for: now)) else {
                    continue
                }
                let targetDay = preferences.preferredTime == .evening
                    ? Calendar.current.date(byAdding: .day, value: 1, to: promptDay) ?? promptDay
                    : promptDay
                guard !hasWorkout(on: targetDay),
                      let promptDate = Calendar.current.date(
                        bySettingHour: preferences.preferredTime.promptHour,
                        minute: preferences.preferredTime.promptMinute,
                        second: 0,
                        of: promptDay
                      ),
                      promptDate > now
                else { continue }
                await schedule(
                    id: "\(notificationPrefix)planning.\(Int(Calendar.current.startOfDay(for: promptDay).timeIntervalSince1970))",
                    title: preferences.preferredTime.promptTitle,
                    body: preferences.preferredTime.promptBody,
                    at: promptDate,
                    center: center
                )
            }
        }
    }

    private func persistWorkouts() {
        if let data = try? JSONEncoder().encode(workouts) {
            defaults.set(data, forKey: workoutsKey)
        }
    }

    private func schedule(
        id: String,
        title: String,
        body: String,
        at date: Date,
        center: UNUserNotificationCenter
    ) async {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        var components = Calendar.current.dateComponents(
            [.year, .month, .day, .hour, .minute],
            from: date
        )
        components.calendar = Calendar.current
        let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
        let request = UNNotificationRequest(identifier: id, content: content, trigger: trigger)
        try? await center.add(request)
    }
}
