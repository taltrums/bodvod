import Foundation

/// When to remind you that a workout is waiting: which days of the week, at what
/// time. Off until you turn it on.
///
/// A fact about this phone rather than your training, like the rest alerts, so it
/// lives in the phone's settings and is not part of a backup or export. Reminders
/// are local notifications: scheduled on the phone, never sent from anywhere.
public struct WorkoutReminderSchedule: Codable, Sendable, Hashable {
    public var isOn: Bool
    /// Days to remind on, as `Calendar` weekdays: 1 is Sunday, 7 is Saturday.
    public var weekdays: Set<Int>
    public var hour: Int
    public var minute: Int

    public init(isOn: Bool = false, weekdays: Set<Int> = [2, 4, 6], hour: Int = 18, minute: Int = 0) {
        self.isOn = isOn
        self.weekdays = weekdays.filter((1...7).contains)
        self.hour = min(max(hour, 0), 23)
        self.minute = min(max(minute, 0), 59)
    }

    /// Days spread across the week for a number of training days, Monday first, so
    /// a three-day plan suggests Monday, Wednesday and Friday.
    public static func suggestedWeekdays(daysPerWeek: Int) -> Set<Int> {
        switch min(max(daysPerWeek, 1), 7) {
        case 1: [2]
        case 2: [2, 5]
        case 3: [2, 4, 6]
        case 4: [2, 3, 5, 6]
        case 5: [2, 3, 4, 5, 6]
        case 6: [2, 3, 4, 5, 6, 7]
        default: Set(1...7)
        }
    }

    /// One repeating trigger per chosen day, Monday first. Empty when off.
    public var triggers: [DateComponents] {
        guard isOn else { return [] }
        return weekdays.sorted { Self.mondayFirst($0) < Self.mondayFirst($1) }.map { day in
            var components = DateComponents()
            components.weekday = day
            components.hour = hour
            components.minute = minute
            return components
        }
    }

    /// Days in the order a week reads, Monday first.
    public static let weekOrder: [Int] = [2, 3, 4, 5, 6, 7, 1]

    private static func mondayFirst(_ weekday: Int) -> Int {
        weekOrder.firstIndex(of: weekday) ?? 0
    }

    /// One letter for each day, for compact day pickers.
    public static func initial(of weekday: Int) -> String {
        switch weekday {
        case 1, 7: "S"
        case 2: "M"
        case 3, 5: "T"
        case 4: "W"
        case 6: "F"
        default: "?"
        }
    }

    /// The day's full name, for accessibility.
    public static func name(of weekday: Int) -> String {
        switch weekday {
        case 1: "Sunday"
        case 2: "Monday"
        case 3: "Tuesday"
        case 4: "Wednesday"
        case 5: "Thursday"
        case 6: "Friday"
        case 7: "Saturday"
        default: "Unknown day"
        }
    }
}
