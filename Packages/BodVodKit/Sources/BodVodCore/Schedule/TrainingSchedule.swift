import Foundation

// When you plan to train: your usual days and time, and the days that differ.
//
// Plans are dates and clock times, not instants. "Tuesday at 18:00" stays Tuesday at
// 18:00 wherever you are and whichever way the clocks change, and every reminder time
// is worked out again from it each time the app looks (see `ReminderPlanner`).

/// A date on the calendar, with no time and no time zone: 4 November 2026.
///
/// Saved as "2026-11-04", in the Gregorian calendar whatever calendar the phone shows,
/// so a plan means the same day on any phone and in any export.
public struct CalendarDay: Hashable, Comparable, Sendable {
    public let year: Int
    public let month: Int
    public let day: Int

    /// `nil` for a date that does not exist, such as 30 February.
    public init?(year: Int, month: Int, day: Int) {
        guard (1...9999).contains(year), (1...12).contains(month),
              (1...Self.length(ofMonth: month, year: year)).contains(day)
        else { return nil }
        self.year = year
        self.month = month
        self.day = day
    }

    /// The day `date` falls on in `calendar`'s time zone.
    public init(_ date: Date, calendar: Calendar) {
        let parts = Self.gregorian(in: calendar.timeZone)
            .dateComponents([.year, .month, .day], from: date)
        self.init(unchecked: parts.year ?? 1970, parts.month ?? 1, parts.day ?? 1)
    }

    private init(unchecked year: Int, _ month: Int, _ day: Int) {
        self.year = min(max(year, 1), 9999)
        self.month = min(max(month, 1), 12)
        self.day = min(max(day, 1), Self.length(ofMonth: self.month, year: self.year))
    }

    /// Midnight at the start of the day, in `calendar`'s time zone.
    public func start(in calendar: Calendar) -> Date {
        Self.gregorian(in: calendar.timeZone)
            .date(from: DateComponents(year: year, month: month, day: day)) ?? .distantPast
    }

    /// The moment the clock reads `time` on this day, in `calendar`'s time zone. A time
    /// the clocks skip when they go forward comes out just after the jump.
    public func at(_ time: ClockTime, in calendar: Calendar) -> Date {
        let parts = DateComponents(
            year: year, month: month, day: day, hour: time.hour, minute: time.minute
        )
        return Self.gregorian(in: calendar.timeZone).date(from: parts) ?? start(in: calendar)
    }

    /// The day `days` later, or earlier for a negative number.
    public func adding(days: Int) -> CalendarDay {
        let utc = Self.gregorian(in: Self.utc)
        guard let noon = utc.date(from: DateComponents(year: year, month: month, day: day, hour: 12)),
              let moved = utc.date(byAdding: .day, value: days, to: noon)
        else { return self }
        return CalendarDay(moved, calendar: utc)
    }

    /// Days from this day to `other`: 1 for the next day, -1 for the one before.
    public func days(until other: CalendarDay) -> Int {
        let utc = Self.gregorian(in: Self.utc)
        return utc.dateComponents([.day], from: start(in: utc), to: other.start(in: utc)).day ?? 0
    }

    /// 1 for Sunday to 7 for Saturday, as `Calendar` counts them.
    public var weekday: Int {
        let utc = Self.gregorian(in: Self.utc)
        return utc.component(.weekday, from: start(in: utc))
    }

    /// "2026-11-04".
    public var isoString: String {
        "\(padded(year, 4))-\(padded(month, 2))-\(padded(day, 2))"
    }

    /// Reads "2026-11-04". `nil` for anything else, including a date that does not exist.
    public init?(isoString: String) {
        let parts = isoString.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 3, parts[0].count == 4, parts[1].count == 2, parts[2].count == 2,
              parts.allSatisfy({ $0.allSatisfy(\.isASCII) && $0.allSatisfy(\.isNumber) }),
              let year = Int(parts[0]), let month = Int(parts[1]), let day = Int(parts[2])
        else { return nil }
        self.init(year: year, month: month, day: day)
    }

    public static func < (lhs: Self, rhs: Self) -> Bool {
        (lhs.year, lhs.month, lhs.day) < (rhs.year, rhs.month, rhs.day)
    }

    static func length(ofMonth month: Int, year: Int) -> Int {
        switch month {
        case 2:
            (year % 4 == 0 && year % 100 != 0) || year % 400 == 0 ? 29 : 28
        case 4, 6, 9, 11:
            30
        default:
            31
        }
    }

    private static let utc = TimeZone(identifier: "UTC") ?? TimeZone(secondsFromGMT: 0) ?? .current

    private static func gregorian(in timeZone: TimeZone) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar
    }
}

extension CalendarDay: Codable {
    public init(from decoder: any Decoder) throws {
        let text = try decoder.singleValueContainer().decode(String.self)
        guard let day = CalendarDay(isoString: text) else {
            throw DecodingError.dataCorrupted(.init(
                codingPath: decoder.codingPath, debugDescription: "Not a date: \(text)"
            ))
        }
        self = day
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(isoString)
    }
}

/// A time on the clock, with no date: 18:00.
public struct ClockTime: Hashable, Comparable, Sendable {
    public let hour: Int
    public let minute: Int

    public init(hour: Int, minute: Int) {
        self.hour = min(max(hour, 0), 23)
        self.minute = min(max(minute, 0), 59)
    }

    /// Minutes after midnight, kept within the day.
    public init(minutesSinceMidnight minutes: Int) {
        let kept = min(max(minutes, 0), 24 * 60 - 1)
        self.init(hour: kept / 60, minute: kept % 60)
    }

    public var minutesSinceMidnight: Int { hour * 60 + minute }

    /// "18:00".
    public var isoString: String {
        "\(padded(hour, 2)):\(padded(minute, 2))"
    }

    /// Reads "18:00". `nil` for anything else, including a time that does not exist.
    public init?(isoString: String) {
        let parts = isoString.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 2, parts.allSatisfy({ $0.count == 2 }),
              parts.allSatisfy({ $0.allSatisfy(\.isASCII) && $0.allSatisfy(\.isNumber) }),
              let hour = Int(parts[0]), let minute = Int(parts[1]),
              (0...23).contains(hour), (0...59).contains(minute)
        else { return nil }
        self.init(hour: hour, minute: minute)
    }

    /// As the phone shows times: "18:00", or "6:00 PM".
    public func formatted(locale: Locale = .current) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .current
        let date = calendar.date(
            from: DateComponents(year: 2001, month: 1, day: 1, hour: hour, minute: minute)
        ) ?? Date(timeIntervalSinceReferenceDate: 0)
        return date.formatted(Date.FormatStyle(
            date: .omitted, time: .shortened, locale: locale,
            calendar: calendar, timeZone: calendar.timeZone
        ))
    }

    public static func < (lhs: Self, rhs: Self) -> Bool {
        lhs.minutesSinceMidnight < rhs.minutesSinceMidnight
    }
}

extension ClockTime: Codable {
    public init(from decoder: any Decoder) throws {
        let text = try decoder.singleValueContainer().decode(String.self)
        guard let time = ClockTime(isoString: text) else {
            throw DecodingError.dataCorrupted(.init(
                codingPath: decoder.codingPath, debugDescription: "Not a time: \(text)"
            ))
        }
        self = time
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(isoString)
    }
}

/// Morning person, evening person, or in between.
///
/// It decides only when BodVod asks about the day. Studies suggest strength gains look
/// much the same whether people train in the morning or the evening, so nothing about
/// the plan itself changes with it.
public enum MorningOrEvening: String, Codable, CaseIterable, Sendable {
    case morning
    case inBetween = "in_between"
    case evening

    public var displayName: String {
        switch self {
        case .morning: "Morning person"
        case .inBetween: "In between"
        case .evening: "Evening person"
        }
    }
}

/// A day that differs from your usual week: training at another time, on a day you
/// don't usually train, or not training on a day you usually do.
public struct PlannedDay: Codable, Sendable, Hashable {
    public let day: CalendarDay
    /// When you plan to start, or `nil` for not training that day.
    public let time: ClockTime?

    public init(day: CalendarDay, time: ClockTime?) {
        self.day = day
        self.time = time
    }
}

/// What is planned for one day.
public enum DayPlan: Hashable, Sendable {
    /// Not a usual day, and nothing planned for it.
    case none
    /// One of your usual days, at your usual time when you have one.
    case usual(ClockTime?)
    /// Planned for this day on its own.
    case planned(ClockTime)
    /// You said you are not training that day.
    case notTraining

    /// When the session starts, when there is a time.
    public var time: ClockTime? {
        switch self {
        case .usual(let time): time
        case .planned(let time): time
        case .none, .notTraining: nil
        }
    }

    public var isTraining: Bool {
        switch self {
        case .usual, .planned: true
        case .none, .notTraining: false
        }
    }
}

/// When you plan to train.
///
/// Part of your profile, so it travels in a backup like the rest of your training
/// setup. Which reminders hang off it is this phone's choice instead: see
/// ``ScheduleReminderSettings``.
public struct TrainingSchedule: Sendable, Hashable {
    /// The days you usually train, as `Calendar` weekdays: 1 is Sunday, 7 is Saturday.
    public var usualWeekdays: Set<Int> {
        didSet { usualWeekdays = usualWeekdays.filter((1...7).contains) }
    }
    /// When you usually start, if you have said.
    public var usualTime: ClockTime?
    /// Morning or evening person, once you have said.
    public var rhythm: MorningOrEvening?
    /// The days that differ from the usual week, one per day, in date order.
    public private(set) var changes: [PlannedDay]

    /// Most days kept in ``changes``. A plan for every day of the next four months fits.
    public static let changeLimit = 120
    /// How long a day's change is kept once it has passed. The calendar shows what you
    /// logged on past days, not what was planned, so nothing older is needed.
    public static let keptPastDays = 14

    public init(
        usualWeekdays: Set<Int> = [],
        usualTime: ClockTime? = nil,
        rhythm: MorningOrEvening? = nil,
        changes: [PlannedDay] = []
    ) {
        self.usualWeekdays = usualWeekdays.filter((1...7).contains)
        self.usualTime = usualTime
        self.rhythm = rhythm
        var byDay: [CalendarDay: PlannedDay] = [:]
        for change in changes {
            byDay[change.day] = change
        }
        self.changes = Array(byDay.values.sorted { $0.day < $1.day }.suffix(Self.changeLimit))
    }

    /// Whether you have picked the days you usually train.
    public var hasUsualWeek: Bool { !usualWeekdays.isEmpty }

    /// Whether anything is planned at all: a usual week, or a day planned on its own.
    public var isEmpty: Bool {
        !hasUsualWeek && !changes.contains { $0.time != nil }
    }

    /// What is planned for `day`.
    public func plan(on day: CalendarDay) -> DayPlan {
        if let change = changes.first(where: { $0.day == day }) {
            return change.time.map(DayPlan.planned) ?? .notTraining
        }
        return usualWeekdays.contains(day.weekday) ? .usual(usualTime) : .none
    }

    /// Whether `day` differs from the usual week.
    public func isChanged(_ day: CalendarDay) -> Bool {
        changes.contains { $0.day == day }
    }

    /// Plan `day` for `time`, or say you are not training with `nil`. A plan that
    /// matches the usual week is not kept as a change, so moving the usual time later
    /// moves that day with it.
    public mutating func set(_ time: ClockTime?, on day: CalendarDay) {
        var kept = changes.filter { $0.day != day }
        let isUsual = usualWeekdays.contains(day.weekday)
        if !(isUsual && time != nil && time == usualTime) {
            kept.append(PlannedDay(day: day, time: time))
        }
        changes = Array(kept.sorted { $0.day < $1.day }.suffix(Self.changeLimit))
    }

    /// Put `day` back to the usual week.
    public mutating func resetToUsual(_ day: CalendarDay) {
        changes.removeAll { $0.day == day }
    }

    /// Drop changes for days more than ``keptPastDays`` before `today`.
    public mutating func prune(before today: CalendarDay) {
        let oldest = today.adding(days: -Self.keptPastDays)
        changes.removeAll { $0.day < oldest }
    }

    /// What the schedule screen shows for `day`, given what was logged on it. A past
    /// plan with nothing logged shows nothing: a missed day is not marked.
    public func status(
        of day: CalendarDay, today: CalendarDay, workouts: Int, isRestDay: Bool
    ) -> DayStatus {
        if workouts > 0 { return .trained(workouts: workouts) }
        if isRestDay { return .rest }
        guard day >= today else { return .nothing }
        switch plan(on: day) {
        case .none: return .nothing
        case .notTraining: return .notTraining
        case .usual(let time): return .planned(time)
        case .planned(let time): return .planned(time)
        }
    }

    /// The next day from `day` on that a session is planned, within `limit` days.
    public func nextPlanned(from day: CalendarDay, within limit: Int = 14) -> CalendarDay? {
        (0...max(limit, 0)).lazy.map { day.adding(days: $0) }.first { plan(on: $0).isTraining }
    }

    /// The days of a week, starting on `firstWeekday` as the phone's calendar does.
    public static func week(startingOn firstWeekday: Int) -> [Int] {
        let first = (1...7).contains(firstWeekday) ? firstWeekday : 2
        return (0..<7).map { (first - 1 + $0) % 7 + 1 }
    }

    /// The seven days of the week `day` falls in, from `firstWeekday` on, as the week at
    /// the top of Today shows them.
    public static func days(ofWeekContaining day: CalendarDay, firstWeekday: Int) -> [CalendarDay] {
        let order = Self.week(startingOn: firstWeekday)
        let start = day.adding(days: -(order.firstIndex(of: day.weekday) ?? 0))
        return (0..<7).map { start.adding(days: $0) }
    }
}

/// What the schedule screen shows for a day.
public enum DayStatus: Hashable, Sendable {
    /// Workouts were logged that day.
    case trained(workouts: Int)
    /// You said it was a rest day.
    case rest
    /// A session is planned, at a time when there is one.
    case planned(ClockTime?)
    /// You said you are not training that day.
    case notTraining
    /// Nothing planned or logged.
    case nothing
}

extension TrainingSchedule: Codable {
    enum CodingKeys: String, CodingKey {
        case usualWeekdays, usualTime, rhythm, changes
    }

    /// Lenient, like the rest of the profile: a day that cannot be read is dropped
    /// rather than losing the whole schedule, and everything goes through the
    /// memberwise initialiser, so weekdays, duplicates and the limit are checked.
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let changes = (try? c.decodeIfPresent([Lossy<PlannedDay>].self, forKey: .changes)) ?? []
        self.init(
            usualWeekdays: (try? c.decodeIfPresent(Set<Int>.self, forKey: .usualWeekdays)) ?? [],
            usualTime: try? c.decodeIfPresent(ClockTime.self, forKey: .usualTime),
            rhythm: try? c.decodeIfPresent(MorningOrEvening.self, forKey: .rhythm),
            changes: changes.compactMap(\.value)
        )
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        if !usualWeekdays.isEmpty {
            try c.encode(usualWeekdays.sorted(), forKey: .usualWeekdays)
        }
        try c.encodeIfPresent(usualTime, forKey: .usualTime)
        try c.encodeIfPresent(rhythm, forKey: .rhythm)
        if !changes.isEmpty {
            try c.encode(changes, forKey: .changes)
        }
    }
}

/// `value` in decimal, with zeros in front to make it `width` digits.
private func padded(_ value: Int, _ width: Int) -> String {
    let digits = String(value)
    return String(repeating: "0", count: max(0, width - digits.count)) + digits
}

/// One element of a list that is dropped, rather than failing the list, when it
/// cannot be read.
struct Lossy<Value: Decodable>: Decodable {
    let value: Value?

    init(from decoder: any Decoder) throws {
        value = try? Value(from: decoder)
    }
}

/// One month of the calendar, for the schedule screen's grid.
public struct CalendarMonth: Hashable, Comparable, Sendable {
    public let year: Int
    public let month: Int

    public init(containing day: CalendarDay) {
        year = day.year
        month = day.month
    }

    /// The 1st of the month.
    public var first: CalendarDay {
        CalendarDay(year: year, month: month, day: 1) ?? CalendarDay(Date(), calendar: .current)
    }

    /// Every day of the month, in order.
    public var days: [CalendarDay] {
        (1...CalendarDay.length(ofMonth: month, year: year)).compactMap {
            CalendarDay(year: year, month: month, day: $0)
        }
    }

    public func adding(months: Int) -> CalendarMonth {
        let index = year * 12 + (month - 1) + months
        let kept = min(max(index, 12), 9999 * 12 + 11)
        return CalendarMonth(
            containing: CalendarDay(year: kept / 12, month: kept % 12 + 1, day: 1) ?? first
        )
    }

    /// The grid row by row, a week to a row starting on `firstWeekday`: `nil` for the
    /// blank cells before the 1st and after the last day.
    public func cells(firstWeekday: Int) -> [CalendarDay?] {
        let week = TrainingSchedule.week(startingOn: firstWeekday)
        let blanks = week.firstIndex(of: first.weekday) ?? 0
        var cells = [CalendarDay?](repeating: nil, count: blanks)
        cells += days.map { Optional($0) }
        while cells.count % 7 != 0 {
            cells.append(nil)
        }
        return cells
    }

    public static func < (lhs: Self, rhs: Self) -> Bool {
        (lhs.year, lhs.month) < (rhs.year, rhs.month)
    }
}
