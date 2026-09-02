import Foundation

/// Where a workout came from. Recorded so that analytics can tell whether
/// generated sessions actually produce better results for you than programmed
/// ones — a question no other tracker lets you answer about yourself.
public enum SessionOrigin: Codable, Sendable, Hashable {
    /// Built by the workout generator.
    case generated
    /// A day from a structured program.
    case program(programID: String, week: Int, day: Int)
    /// Instantiated from a saved template.
    case template(templateID: UUID)
    /// Built by hand in the app.
    case freestyle
    /// Brought in from another app or a file.
    case imported(source: String)
}

/// A single training session.
public struct WorkoutSession: Identifiable, Codable, Sendable, Hashable {
    public var id: UUID
    public var startedAt: Date
    /// `nil` while the workout is still in progress.
    public var endedAt: Date?
    public var title: String
    public var entries: [ExerciseEntry]

    /// Bodyweight at the time of training, in kilograms. Needed to make sense of
    /// bodyweight lifts: 8 pull-ups at 70 kg and 8 at 85 kg are not equal work.
    public var bodyweightKg: Double?

    /// Session RPE, 1...10 — how hard the whole session felt.
    ///
    /// One number per workout, asked once at the end. It is a cheap, well-validated
    /// check on the fatigue model: if the model says you are fresh and you keep
    /// reporting 9s, the model is wrong about you and gets recalibrated.
    public var sessionRPE: Double?

    public var notes: String?
    public var origin: SessionOrigin

    public init(
        id: UUID = UUID(),
        startedAt: Date,
        endedAt: Date? = nil,
        title: String = "",
        entries: [ExerciseEntry] = [],
        bodyweightKg: Double? = nil,
        sessionRPE: Double? = nil,
        notes: String? = nil,
        origin: SessionOrigin = .freestyle
    ) {
        self.id = id
        self.startedAt = startedAt
        self.endedAt = endedAt
        self.title = title
        self.entries = entries
        self.bodyweightKg = bodyweightKg
        self.sessionRPE = sessionRPE
        self.notes = notes
        self.origin = origin
    }
}

extension WorkoutSession {
    enum CodingKeys: String, CodingKey {
        case id, startedAt, endedAt, title, entries, bodyweightKg, sessionRPE, notes, origin
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        startedAt = try c.decode(Date.self, forKey: .startedAt)
        endedAt = try c.decodeIfPresent(Date.self, forKey: .endedAt)
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
        entries = try c.decodeIfPresent([ExerciseEntry].self, forKey: .entries) ?? []
        bodyweightKg = try c.decodeIfPresent(Double.self, forKey: .bodyweightKg)
        sessionRPE = try c.decodeIfPresent(Double.self, forKey: .sessionRPE)
        notes = try c.decodeIfPresent(String.self, forKey: .notes)
        origin = try c.decodeIfPresent(SessionOrigin.self, forKey: .origin) ?? .freestyle
    }

    public var isInProgress: Bool { endedAt == nil }

    public var duration: TimeInterval? {
        guard let endedAt else { return nil }
        return endedAt.timeIntervalSince(startedAt)
    }

    /// Entries in performing order.
    public var orderedEntries: [ExerciseEntry] {
        entries.sorted { $0.order < $1.order }
    }

    public var totalVolumeLoadKg: Double {
        entries.reduce(0) { $0 + $1.totalVolumeLoadKg }
    }

    public var completedSetCount: Int {
        entries.reduce(0) { $0 + $1.completedSetCount }
    }

    /// Every completed set paired with the entry it belongs to. The workhorse
    /// accessor for analytics and the fatigue model.
    public var completedSets: [(entry: ExerciseEntry, set: SetRecord)] {
        entries.flatMap { entry in
            entry.sets
                .filter { $0.isCompleted && $0.kind.countsTowardVolume }
                .map { (entry: entry, set: $0) }
        }
    }

    /// Exercise slugs used, in order, deduplicated.
    public var exerciseIDs: [String] {
        var seen = Set<String>()
        return orderedEntries.compactMap { seen.insert($0.exerciseID).inserted ? $0.exerciseID : nil }
    }

    /// Groups of entries that form supersets, keyed by group number.
    public var supersetGroups: [Int: [ExerciseEntry]] {
        Dictionary(grouping: entries.filter { $0.supersetGroup != nil }) {
            $0.supersetGroup ?? -1
        }
    }
}

// MARK: - SessionOrigin coding

// Hand-written so the JSON stays readable and stable: `{"kind":"generated"}`
// rather than Swift's default enum-with-payload encoding, which produces nested
// single-key objects that are unpleasant to read and awkward to hand-edit. Your
// exports are meant to be legible.
extension SessionOrigin {
    private enum CodingKeys: String, CodingKey {
        case kind, programID, week, day, templateID, source
    }

    private enum Kind: String, Codable {
        case generated, program, template, freestyle, imported
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let kind = try c.decode(Kind.self, forKey: .kind)
        switch kind {
        case .generated:
            self = .generated
        case .program:
            self = .program(
                programID: try c.decode(String.self, forKey: .programID),
                week: try c.decodeIfPresent(Int.self, forKey: .week) ?? 1,
                day: try c.decodeIfPresent(Int.self, forKey: .day) ?? 1
            )
        case .template:
            self = .template(templateID: try c.decode(UUID.self, forKey: .templateID))
        case .freestyle:
            self = .freestyle
        case .imported:
            self = .imported(source: try c.decodeIfPresent(String.self, forKey: .source) ?? "unknown")
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .generated:
            try c.encode(Kind.generated, forKey: .kind)
        case let .program(programID, week, day):
            try c.encode(Kind.program, forKey: .kind)
            try c.encode(programID, forKey: .programID)
            try c.encode(week, forKey: .week)
            try c.encode(day, forKey: .day)
        case let .template(templateID):
            try c.encode(Kind.template, forKey: .kind)
            try c.encode(templateID, forKey: .templateID)
        case .freestyle:
            try c.encode(Kind.freestyle, forKey: .kind)
        case let .imported(source):
            try c.encode(Kind.imported, forKey: .kind)
            try c.encode(source, forKey: .source)
        }
    }
}
