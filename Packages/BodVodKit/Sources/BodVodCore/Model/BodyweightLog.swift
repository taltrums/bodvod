import Foundation

/// One weigh-in: your bodyweight on a day.
public struct BodyweightEntry: Codable, Sendable, Hashable {
    /// The start of the day it was recorded on.
    public var day: Date
    public var kg: Double

    public init(day: Date, kg: Double) {
        self.day = day
        self.kg = kg
    }
}

extension UserProfile {
    /// Most weigh-ins kept: about a year of daily ones. The oldest go first.
    public static let bodyweightLogLimit = 400

    /// Set your bodyweight and note it in ``bodyweightLog`` for `date`'s day. One
    /// entry a day: a second change the same day replaces the first, so typing a
    /// number one digit at a time leaves only the finished number. A value outside
    /// ``bodyweightRangeKg`` is refused, returning `false`, and nothing changes.
    @discardableResult
    public mutating func recordBodyweight(_ kg: Double, on date: Date) -> Bool {
        guard setBodyweight(kg) else { return false }
        let day = Calendar.current.startOfDay(for: date)
        bodyweightLog.removeAll { $0.day == day }
        bodyweightLog.append(BodyweightEntry(day: day, kg: kg))
        bodyweightLog.sort { $0.day < $1.day }
        if bodyweightLog.count > Self.bodyweightLogLimit {
            bodyweightLog.removeFirst(bodyweightLog.count - Self.bodyweightLogLimit)
        }
        return true
    }

    /// Weigh-ins from the last `days` days before `date`, oldest first.
    public func bodyweightTrend(days: Int, before date: Date) -> [BodyweightEntry] {
        let start = Calendar.current.startOfDay(for: date)
            .addingTimeInterval(-Double(days) * 24 * 3600)
        return bodyweightLog.filter { $0.day >= start && $0.day <= date }
    }
}
