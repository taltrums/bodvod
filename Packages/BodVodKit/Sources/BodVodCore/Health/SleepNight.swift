import Foundation

/// Unspecified sleep has a measured duration but no reliable stage.
public enum SleepStage: Sendable, Hashable, CaseIterable {
    case awake, rem, core, deep, unspecified
}

/// A recorded interval. In-bed time on its own is not a sleep stage.
public struct SleepSegment: Sendable, Hashable {
    public let start: Date
    public let end: Date
    public let stage: SleepStage
    public let sources: Set<String>

    public init(start: Date, end: Date, stage: SleepStage, sources: Set<String> = []) {
        self.start = start
        self.end = end
        self.stage = stage
        self.sources = sources
    }
}

/// A main sleep session, labelled by the local day it ended. Like the rest of
/// HealthSnapshot, this exists only in memory and is rebuilt on each Health read.
public struct SleepNight: Sendable, Hashable, Identifiable {
    public static let historyDays = 30
    private static let maximumSpan: TimeInterval = 24 * 3600
    public let day: Date
    public let start: Date
    public let end: Date
    public let stageHours: [SleepStage: Double]
    public let sources: [String]
    /// Ordered, non-overlapping observations. Gaps mean no data, not awake time.
    public let segments: [SleepSegment]

    public var id: Date { day }
    public var hours: Double {
        SleepStage.allCases.filter { $0 != .awake }.reduce(0) { $0 + stageHours[$1, default: 0] }
    }

    public init(
        day: Date, start: Date, end: Date, stageHours: [SleepStage: Double],
        sources: [String], segments: [SleepSegment] = []
    ) {
        self.day = day
        self.start = start
        self.end = end
        self.stageHours = stageHours
        self.sources = sources
        self.segments = segments
    }

    /// Keep the longest sleep on each wake day. A gap of more than 90 minutes
    /// between asleep intervals starts a separate session, even if a device kept
    /// recording awake time. Trim awake time before sleep and after waking.
    public static func aggregate(
        _ samples: [SleepSegment], now: Date, calendar: Calendar = .current
    ) -> [SleepNight] {
        guard let firstDay = calendar.date(
            byAdding: .day, value: 1 - historyDays, to: calendar.startOfDay(for: now)
        ) else { return [] }
        let timeline = resolveOverlaps(samples, now: now)
        let asleep = timeline.indices.filter { timeline[$0].stage != .awake }
        guard var first = asleep.first else { return [] }
        var last = first
        var nights: [Date: SleepNight] = [:]

        func recordSession() {
            let start = timeline[first].start
            let end = timeline[last].end
            let day = calendar.startOfDay(for: end)
            guard day >= firstDay, end.timeIntervalSince(start) <= maximumSpan else { return }
            // A session starting this evening belongs to the coming night.
            // Its samples may arrive before the watch reports a wake time.
            let startHour = calendar.component(.hour, from: start)
            if start >= day, startHour >= 18 { return }
            let segments = timeline[first...last]
            var durations: [SleepStage: TimeInterval] = [:]
            var sources = Set<String>()
            for segment in segments {
                durations[segment.stage, default: 0] += segment.end.timeIntervalSince(segment.start)
                sources.formUnion(segment.sources)
            }
            let night = SleepNight(
                day: day, start: start, end: end, stageHours: durations.mapValues { $0 / 3600 },
                sources: sources.sorted(), segments: Array(segments)
            )
            // Health has no nap flag. Ignore short daytime-only recordings when
            // no night synced, but keep longer daytime sleep for shift workers.
            if start >= day, startHour >= 8, night.hours < 3 { return }
            if night.hours > (nights[day]?.hours ?? 0) { nights[day] = night }
        }

        for index in asleep.dropFirst() {
            if timeline[index].start.timeIntervalSince(timeline[last].end) > 90 * 60 {
                recordSession()
                first = index
            }
            last = index
        }
        recordSession()
        return nights.values.sorted { $0.day > $1.day }
    }

    /// Sweep the sample boundaries once. A detailed stage supersedes a blanket
    /// sleep record. Keep explicit wake periods and treat conflicting sleep
    /// stages as unspecified, independent of which device synced first.
    private static func resolveOverlaps(_ samples: [SleepSegment], now: Date) -> [SleepSegment] {
        var events: [(date: Date, index: Int, begins: Bool)] = []
        for (index, sample) in samples.enumerated() {
            // Discard malformed multi-day samples before they can join or mask
            // otherwise valid nights recorded by another device.
            guard sample.end.timeIntervalSince(sample.start) <= maximumSpan else { continue }
            let end = min(sample.end, now)
            guard sample.start < end else { continue }
            events.append((sample.start, index, true))
            events.append((end, index, false))
        }
        events.sort { $0.date < $1.date }
        var active = Set<Int>()
        var timeline: [SleepSegment] = []
        var previous = events.first?.date ?? now
        for event in events {
            if event.date > previous, !active.isEmpty {
                var stages = Set<SleepStage>()
                var sources = Set<String>()
                for index in active {
                    stages.insert(samples[index].stage)
                    sources.formUnion(samples[index].sources)
                }
                stages.remove(.unspecified)
                let stage: SleepStage
                if stages.contains(.awake) {
                    stage = .awake
                } else if stages.count == 1, let only = stages.first {
                    stage = only
                } else {
                    stage = .unspecified
                }
                var start = previous
                if let last = timeline.last, last.end == previous, last.stage == stage {
                    timeline.removeLast()
                    start = last.start
                    sources.formUnion(last.sources)
                }
                timeline.append(SleepSegment(
                    start: start, end: event.date, stage: stage, sources: sources
                ))
            }
            previous = event.date
            if event.begins {
                active.insert(event.index)
            } else {
                active.remove(event.index)
            }
        }
        return timeline
    }
}
