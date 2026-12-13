import Foundation

/// Built-in habits have stable keys. Custom labels travel with the answer, so a
/// log can be restored without a separate catalogue of the user's habits.
public struct LifestyleHabit: RawRepresentable, CaseIterable, Identifiable, Hashable,
    Codable, CodingKeyRepresentable, Sendable
{
    public static let daylight = Self("daylight", "Morning daylight", "sun.max")
    public static let hydration = Self("hydration", "Stayed hydrated", "drop")
    public static let exercise = Self("exercise", "Exercise", "figure.run")
    public static let nap = Self("nap", "Nap", "bed.double")
    public static let lateCaffeine = Self("lateCaffeine", "Late caffeine", "cup.and.saucer")
    public static let alcohol = Self("alcohol", "Alcohol", "wineglass")
    public static let lateMeal = Self("lateMeal", "Late meal", "fork.knife")
    public static let screenBeforeBed = Self("screenBeforeBed", "Screens before bed", "iphone")
    public static let relaxation = Self("relaxation", "Wind-down time", "leaf")
    public static let stress = Self("stress", "High stress", "bolt")
    public static let travel = Self("travel", "Travel", "airplane")
    public static let soreness = Self("soreness", "Muscle soreness", "figure.cooldown")

    public static let allCases: [Self] = [
        .daylight, .hydration, .exercise, .nap, .lateCaffeine, .alcohol, .lateMeal,
        .screenBeforeBed, .relaxation, .stress, .travel, .soreness,
    ]
    public static let customNameLimit = 40
    private static let customPrefix = "custom:"

    public let rawValue: String
    public let displayName: String
    public let symbol: String
    public var isCustom: Bool { rawValue.hasPrefix(Self.customPrefix) }
    public var id: String { rawValue.lowercased() }

    private init(_ key: String, _ name: String, _ symbol: String) {
        rawValue = key
        displayName = name
        self.symbol = symbol
    }

    public init?(customName: String) {
        let name = customName.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard !name.isEmpty, name.count <= Self.customNameLimit,
              name.rangeOfCharacter(from: .controlCharacters) == nil,
              !Self.allCases.contains(where: { $0.displayName.lowercased() == name.lowercased() })
        else { return nil }
        self.init(Self.customPrefix + name, name, "tag")
    }

    public init?(rawValue: String) {
        if let habit = Self.allCases.first(where: { $0.rawValue == rawValue }) {
            self = habit
        } else {
            guard rawValue.hasPrefix(Self.customPrefix) else { return nil }
            self.init(customName: String(rawValue.dropFirst(Self.customPrefix.count)))
        }
    }

    public static func == (lhs: Self, rhs: Self) -> Bool { lhs.id == rhs.id }
    public func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

/// A time range entered by the user. Health readings never populate this type.
public struct ManualSleep: Codable, Hashable, Sendable {
    public let start: Date
    public let end: Date
    public var hours: Double { end.timeIntervalSince(start) / 3600 }

    /// Display and validate times in the original zone, even after travelling.
    public let timeZone: TimeZone
    var wakeDay: CalendarDay {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return CalendarDay(end, calendar: calendar)
    }

    public init?(start: Date, end: Date, timeZone: TimeZone = .current) {
        guard (60...86_400).contains(end.timeIntervalSince(start)) else { return nil }
        self.start = start
        self.end = end
        self.timeZone = timeZone
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        guard let value = try ManualSleep(
            start: c.decode(Date.self, forKey: .start),
            end: c.decode(Date.self, forKey: .end),
            timeZone: c.decode(TimeZone.self, forKey: .timeZone)
        ) else {
            throw DecodingError.dataCorruptedError(
                forKey: .end, in: c, debugDescription: "Sleep must span 1 minute to 24 hours."
            )
        }
        self = value
    }
}

/// A journal day, independent of the training check-in. A missing habit is
/// unanswered, so comparisons never count it as an explicit "no".
public struct LifestyleEntry: Identifiable, Codable, Hashable, Sendable {
    public static let noteLimit = 500
    public static let retentionDays = 400

    public let id: CalendarDay
    public var day: Date { id.start(in: .current) }
    public var habits: [LifestyleHabit: Bool]
    public var note: String
    public var manualSleep: ManualSleep?

    public var isEmpty: Bool {
        habits.isEmpty && note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && manualSleep == nil
    }

    public init(
        day: Date, habits: [LifestyleHabit: Bool] = [:], note: String = "",
        manualSleep: ManualSleep? = nil
    ) {
        id = CalendarDay(day, calendar: .current)
        self.habits = habits
        self.note = String(note.prefix(Self.noteLimit))
        self.manualSleep = manualSleep
    }

    enum CodingKeys: String, CodingKey {
        case id = "day"
        case habits, note, manualSleep
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(CalendarDay.self, forKey: .id)
        habits = try c.decodeIfPresent([LifestyleHabit: Bool].self, forKey: .habits) ?? [:]
        note = try c.decodeIfPresent(String.self, forKey: .note) ?? ""
        manualSleep = try c.decodeIfPresent(ManualSleep.self, forKey: .manualSleep)
        if let manualSleep, manualSleep.wakeDay != id {
            throw DecodingError.dataCorruptedError(
                forKey: .manualSleep, in: c, debugDescription: "Sleep must end on its journal day."
            )
        }
        note = String(note.prefix(Self.noteLimit))
    }
}

extension Array where Element == LifestyleEntry {
    public func entry(on date: Date) -> LifestyleEntry? {
        let day = CalendarDay(date, calendar: .current)
        return first { $0.id == day }
    }

    /// Last edit wins for each calendar day, including an edit clearing every field.
    /// Like weigh-ins, these live in the profile written with each settings change.
    func normalizedJournal() -> [LifestyleEntry] {
        var byDay: [CalendarDay: LifestyleEntry] = [:]
        for entry in self {
            byDay[entry.id] = entry.isEmpty ? nil : entry
        }
        return Array(byDay.values.sorted { $0.id > $1.id }.prefix(LifestyleEntry.retentionDays))
    }

    public func upserting(_ entry: LifestyleEntry) -> [LifestyleEntry]? {
        if let sleep = entry.manualSleep, sleep.wakeDay != entry.id { return nil }
        var edited = entry
        let trimmed = edited.note.trimmingCharacters(in: .whitespacesAndNewlines)
        edited.note = String(trimmed.prefix(LifestyleEntry.noteLimit))
        let result = (self + [edited]).normalizedJournal()
        guard edited.isEmpty || result.contains(where: { $0.id == edited.id }) else { return nil }
        return result
    }
}
