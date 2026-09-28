import Foundation

/// A value on a date, for a line over time.
public struct TrendPoint: Identifiable, Sendable, Hashable {
    /// The workout it came from. Not the date: two workouts can share an instant.
    public let id: UUID
    public let date: Date
    public let value: Double

    public init(id: UUID, date: Date, value: Double) {
        self.id = id
        self.date = date
        self.value = value
    }
}

/// One lift's strength over time.
public struct StrengthTrend: Identifiable, Sendable, Hashable {
    public let exercise: Exercise
    /// The best estimated one-rep max of each workout it was done in, oldest first.
    public let points: [TrendPoint]
    public var id: String { exercise.id }

    /// Latest minus first, when there are at least two points.
    public var change: Double? {
        guard points.count >= 2, let first = points.first, let last = points.last else { return nil }
        return last.value - first.value
    }
}

/// One calendar week of training.
public struct WeekSummary: Identifiable, Sendable, Hashable {
    /// The first instant of the week, in the calendar it was built with.
    public let start: Date
    public let sessions: Int
    /// Effective sets across every muscle — the same count weekly volume uses.
    public let effectiveSets: Double
    public var id: Date { start }
}

/// Progress over weeks and months, worked out from the log.
///
/// Like records, nothing here is stored: correct a set in history and the trends
/// correct with it.
public enum Trends {
    /// Workouts needed before a lift gets a line: one point is not a trend.
    public static let minimumPoints = 2

    /// The best estimated one-rep max from each workout an exercise was done in, oldest
    /// first. Workouts with nothing estimable for it are skipped, and workouts that
    /// started at the same instant — an import can produce them — make one point, the
    /// better of the two, rather than a vertical jump in the line.
    public static func strength(
        of exercise: Exercise,
        in sessions: [WorkoutSession],
        bodyweightKg: Double? = nil
    ) -> [TrendPoint] {
        let points = sessions
            .sorted { $0.startedAt < $1.startedAt }
            .compactMap { session -> TrendPoint? in
                let sets = session.entries
                    .filter { $0.exerciseID == exercise.id }
                    .flatMap(\.completedWorkingSets)
                    .map { (set: $0, exercise: exercise) }
                guard let best = OneRepMax.best(
                    sets: sets, bodyweightKg: session.bodyweightKg ?? bodyweightKg
                ) else { return nil }
                return TrendPoint(id: session.id, date: session.startedAt, value: best.valueKg)
            }

        var merged: [TrendPoint] = []
        for point in points {
            if let last = merged.last, last.date == point.date {
                if point.value > last.value {
                    merged[merged.count - 1] = point
                }
            } else {
                merged.append(point)
            }
        }
        return merged
    }

    /// The lifts worth drawing, most-logged first: every exercise with an estimate in
    /// at least ``minimumPoints`` workouts since `start`. Ties go to the name.
    public static func strengthTrends(
        in sessions: [WorkoutSession],
        catalog: ExerciseCatalog,
        since start: Date,
        bodyweightKg: Double? = nil,
        limit: Int = 6
    ) -> [StrengthTrend] {
        let recent = sessions.filter { $0.startedAt >= start }
        var seen = Set<String>()
        let ids = recent.flatMap(\.exerciseIDs).filter { seen.insert($0).inserted }

        let trends = ids.compactMap { id -> StrengthTrend? in
            guard let exercise = catalog.exercise(id: id) else { return nil }
            let points = strength(of: exercise, in: recent, bodyweightKg: bodyweightKg)
            guard points.count >= minimumPoints else { return nil }
            return StrengthTrend(exercise: exercise, points: points)
        }
        return Array(
            trends
                .sorted {
                    $0.points.count != $1.points.count
                        ? $0.points.count > $1.points.count
                        : $0.exercise.name < $1.exercise.name
                }
                .prefix(max(0, limit))
        )
    }

    /// The `count` calendar weeks ending with the one containing `date`, oldest first.
    /// Weeks with no training are included, as zeros — a gap is part of the story.
    public static func weeks(
        _ count: Int,
        endingAt date: Date,
        sessions: [WorkoutSession],
        catalog: ExerciseCatalog,
        calendar: Calendar = .current
    ) -> [WeekSummary] {
        guard count > 0, let current = calendar.dateInterval(of: .weekOfYear, for: date) else {
            return []
        }
        return (0..<count).reversed().compactMap { back -> WeekSummary? in
            guard let start = calendar.date(byAdding: .weekOfYear, value: -back, to: current.start),
                  let week = calendar.dateInterval(of: .weekOfYear, for: start)
            else { return nil }
            // Workouts count in the week they started; sets in the week they were done,
            // exactly as weekly volume counts them — so a session that runs past
            // midnight into a new week is not lost from both. `weeklyVolume` includes
            // its end, so stop just short of the next week.
            let started = sessions.count { week.start <= $0.startedAt && $0.startedAt < week.end }
            let volume = VolumeAccounting.weeklyVolume(
                sessions: sessions, catalog: catalog,
                from: week.start, to: week.end.addingTimeInterval(-0.001)
            )
            return WeekSummary(
                start: week.start,
                sessions: started,
                effectiveSets: volume.values.reduce(0, +)
            )
        }
    }

    /// Bodyweight as recorded on each workout, oldest first — one point a day, the
    /// day's last.
    public static func bodyweight(
        in sessions: [WorkoutSession],
        since start: Date,
        calendar: Calendar = .current
    ) -> [TrendPoint] {
        var byDay: [Date: (id: UUID, date: Date, kg: Double)] = [:]
        for session in sessions where session.startedAt >= start {
            guard let kg = session.bodyweightKg, kg.isFinite, kg > 0 else { continue }
            let day = calendar.startOfDay(for: session.startedAt)
            if let kept = byDay[day], kept.date > session.startedAt { continue }
            byDay[day] = (id: session.id, date: session.startedAt, kg: kg)
        }
        return byDay.values
            .sorted { $0.date < $1.date }
            .map { TrendPoint(id: $0.id, date: $0.date, value: $0.kg) }
    }
}
