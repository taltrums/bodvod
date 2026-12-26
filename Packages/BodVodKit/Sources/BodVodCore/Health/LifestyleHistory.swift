import Foundation

extension SleepNight {
    /// Only samples during recorded sleep count. The existing 24-hour estimate
    /// for planning also includes daytime samples, so it cannot stand in here.
    public static func overnightAverages(
        _ samples: [(date: Date, value: Double)], nights: [SleepNight]
    ) -> [Date: Double] {
        var result: [Date: Double] = [:]
        for night in nights {
            let values = samples.compactMap { sample -> Double? in
                guard sample.date >= night.start, sample.date < night.end,
                      sample.value.isFinite, sample.value > 0,
                      night.segments.contains(where: {
                          $0.stage != .awake && $0.start <= sample.date && sample.date < $0.end
                      }) else { return nil }
                return sample.value
            }
            if !values.isEmpty {
                result[night.day] = values.reduce(0, +) / Double(values.count)
            }
        }
        return result
    }
}

/// One wake day. A manual edit replaces the night's duration. Watch stages and
/// overnight HRV belong to the original interval and cannot describe an edit.
public struct LifestyleDay: Identifiable, Sendable {
    public let id: CalendarDay
    public let day: Date
    public let entry: LifestyleEntry?
    public let night: SleepNight?
    public let overnightHRV: Double?
    public let restingHeartRate: Double?
    public let checkIn: ReadinessReport?

    public var hours: Double? { entry?.manualSleep?.hours ?? night?.hours }
    public var start: Date? { entry?.manualSleep?.start ?? night?.start }
    public var end: Date? { entry?.manualSleep?.end ?? night?.end }

    public init(day: Date, profile: UserProfile) {
        let date = Calendar.current.startOfDay(for: day)
        self.id = CalendarDay(date, calendar: .current)
        self.day = date
        let log = profile.lifestyleEntries.entry(on: date)
        entry = log
        let health = profile.health
        night = log?.manualSleep == nil ? health?.sleepNights.first { $0.day == date } : nil
        overnightHRV = night == nil ? nil : health?.overnightHRV[date]
        restingHeartRate = health?.dailyRestingHeartRate[date]
        checkIn = profile.readiness(on: date)
    }
}

public enum LifestyleMetric: CaseIterable, Sendable {
    case sleep, hrv, restingHeartRate, readiness

    func value(on day: LifestyleDay) -> Double? {
        switch self {
        case .sleep: day.hours
        case .hrv: day.overnightHRV
        case .restingHeartRate: day.restingHeartRate
        case .readiness: day.checkIn.map { Double($0.feeling) }
        }
    }
}

/// A descriptive comparison. Both groups need several real measurements,
/// and a skipped question or missing outcome contributes to neither group.
public struct HabitComparison: Identifiable, Sendable {
    public static let minimumPerGroup = 5
    public let habit: LifestyleHabit
    public var id: LifestyleHabit { habit }
    public private(set) var yesCount = 0
    public private(set) var noCount = 0
    private var yesTotal = 0.0
    private var noTotal = 0.0

    public var averages: (yes: Double, no: Double)? {
        guard min(yesCount, noCount) >= Self.minimumPerGroup else { return nil }
        return (yesTotal / Double(yesCount), noTotal / Double(noCount))
    }

    fileprivate init(habit: LifestyleHabit) { self.habit = habit }

    fileprivate mutating func add(_ value: Double, for answer: Bool) {
        if answer {
            yesCount += 1
            yesTotal += value
        } else {
            noCount += 1
            noTotal += value
        }
    }
}

/// The last 30 wake days in calendar order, including gaps. The day before
/// the earliest result is also eligible as a habit log.
public struct LifestyleHistory: Sendable {
    public let days: [LifestyleDay]
    private let entries: [CalendarDay: LifestyleEntry]

    public init(profile: UserProfile, through date: Date) {
        let today = CalendarDay(date, calendar: .current)
        let first = today.adding(days: 1 - SleepNight.historyDays)
        days = (0..<SleepNight.historyDays).map { offset in
            LifestyleDay(day: first.adding(days: offset).start(in: .current), profile: profile)
        }
        let earliestLog = first.adding(days: -1)
        entries = Dictionary(
            profile.lifestyleEntries.filter { $0.id >= earliestLog && $0.id < today }.map { ($0.id, $0) },
            uniquingKeysWith: { original, _ in original }
        )
    }

    public func comparisons(for metric: LifestyleMetric) -> [HabitComparison] {
        var groups: [LifestyleHabit: HabitComparison] = [:]
        for day in days {
            guard let entry = entries[day.id.adding(days: -1)] else { continue }
            let value = metric.value(on: day)
            for (habit, answer) in entry.habits {
                var group = groups[habit] ?? HabitComparison(habit: habit)
                if let value, value.isFinite && value > 0 { group.add(value, for: answer) }
                groups[habit] = group
            }
        }
        return groups.values.sorted {
            if ($0.averages != nil) != ($1.averages != nil) { return $0.averages != nil }
            return $0.habit.displayName.localizedStandardCompare($1.habit.displayName) == .orderedAscending
        }
    }
}
