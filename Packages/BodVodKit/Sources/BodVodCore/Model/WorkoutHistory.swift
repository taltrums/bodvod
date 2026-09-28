import Foundation

/// A calendar month of logged workouts, for the history list.
public struct HistoryMonth: Identifiable, Sendable, Hashable {
    /// The first instant of the month, in the calendar it was grouped with.
    public let start: Date
    /// Newest first.
    public let sessions: [WorkoutSession]

    public var id: Date { start }

    /// Working sets logged across the month. Warm-ups are left out, as they are from
    /// every other count.
    public var setCount: Int {
        sessions.reduce(0) { $0 + $1.completedSets.count }
    }
}

/// Past workouts, arranged for reading back.
public enum WorkoutHistory {
    /// Newest first. Ties — two sessions stamped with the same instant, which an
    /// import can produce — fall back to the id, so the order never shuffles between
    /// launches.
    public static func newestFirst(_ sessions: [WorkoutSession]) -> [WorkoutSession] {
        sessions.sorted {
            $0.startedAt != $1.startedAt
                ? $0.startedAt > $1.startedAt
                : $0.id.uuidString < $1.id.uuidString
        }
    }

    /// Grouped by the calendar month each workout started in, newest month first.
    public static func months(
        _ sessions: [WorkoutSession],
        calendar: Calendar = .current
    ) -> [HistoryMonth] {
        var byMonth: [Date: [WorkoutSession]] = [:]
        for session in sessions {
            let start = calendar.dateInterval(of: .month, for: session.startedAt)?.start
                ?? session.startedAt
            byMonth[start, default: []].append(session)
        }
        return byMonth.keys.sorted(by: >).map { start in
            HistoryMonth(start: start, sessions: newestFirst(byMonth[start] ?? []))
        }
    }
}
