import Foundation

// The workout in progress, written down as it goes.
//
// A workout being logged lives in memory. iOS quits an app that has been in the
// background long enough — a phone in a pocket for an hour of training is exactly
// that — and until this existed every set logged so far went with it. So each change
// is written here, and the next launch picks the workout up where it was.
//
// A file of its own rather than a table in the database: the database is history,
// and a workout in progress is not history yet. Keeping it out means no schema
// change, nothing for records, recovery or exports to filter out, and a draft that
// cannot be read can never stop the log from loading.

/// A rest between sets: when it ends, how long it was in all, which exercise's set
/// started it, and why it was longer than planned when it was.
public struct RestPeriod: Codable, Sendable, Equatable {
    public var endsAt: Date
    public var seconds: Int
    public var note: String?
    /// The exercise whose set started it, so the timer sits in that exercise's card.
    /// `nil` in a draft written before rests were tied to an exercise.
    public var entryID: UUID?

    public init(endsAt: Date, seconds: Int, note: String? = nil, entryID: UUID? = nil) {
        self.endsAt = endsAt
        self.seconds = max(0, seconds)
        self.note = note
        self.entryID = entryID
    }

    private enum CodingKeys: String, CodingKey {
        case endsAt, seconds, note, entryID
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            endsAt: try container.decode(Date.self, forKey: .endsAt),
            seconds: try container.decodeIfPresent(Int.self, forKey: .seconds) ?? 0,
            note: try container.decodeIfPresent(String.self, forKey: .note),
            entryID: try container.decodeIfPresent(UUID.self, forKey: .entryID)
        )
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(endsAt, forKey: .endsAt)
        try container.encode(seconds, forKey: .seconds)
        try container.encodeIfPresent(note, forKey: .note)
        try container.encodeIfPresent(entryID, forKey: .entryID)
    }
}

/// The workout in progress and the state around it that is not in the session
/// itself.
public struct WorkoutDraft: Codable, Sendable, Equatable {
    /// A non-nil value means the watch owns set logging until sync or explicit take-back.
    public var garminUnits: UnitSystem?
    public var session: WorkoutSession
    /// Set when the workout already happened and is being written down after the
    /// fact; how long it lasted.
    public var pastWorkoutMinutes: Int?
    /// Gear said to be missing during this workout.
    public var missingGear: Set<Equipment>
    /// Exercises swapped out of this workout, so a stand-in is never the one just
    /// moved away from.
    public var swappedOut: Set<String>
    /// The rest that was running, if one was.
    public var rest: RestPeriod?
    /// Set when the workout was left longer than ``longBreak`` and you have not yet
    /// said whether you are carrying on. Kept, so the question is still there if the
    /// app closes again before it is answered.
    public var leftAt: Date?
    /// When this was written.
    public var savedAt: Date

    public init(
        session: WorkoutSession,
        garminUnits: UnitSystem? = nil,
        pastWorkoutMinutes: Int? = nil,
        missingGear: Set<Equipment> = [],
        swappedOut: Set<String> = [],
        rest: RestPeriod? = nil,
        leftAt: Date? = nil,
        savedAt: Date
    ) {
        self.session = session
        self.garminUnits = garminUnits
        self.pastWorkoutMinutes = pastWorkoutMinutes
        self.missingGear = missingGear
        self.swappedOut = swappedOut
        self.rest = rest
        self.leftAt = leftAt
        self.savedAt = savedAt
    }

    private enum CodingKeys: String, CodingKey {
        case session, garminUnits, pastWorkoutMinutes, missingGear, swappedOut, rest, leftAt, savedAt
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        // Unknown gear from a newer build is skipped rather than failing the draft.
        let gear = try container.decodeIfPresent([String].self, forKey: .missingGear) ?? []
        self.init(
            session: try container.decode(WorkoutSession.self, forKey: .session),
            garminUnits: try container.decodeIfPresent(UnitSystem.self, forKey: .garminUnits),
            pastWorkoutMinutes: try container.decodeIfPresent(Int.self, forKey: .pastWorkoutMinutes),
            missingGear: Set(gear.compactMap(Equipment.init(rawValue:))),
            swappedOut: Set(try container.decodeIfPresent([String].self, forKey: .swappedOut) ?? []),
            rest: try container.decodeIfPresent(RestPeriod.self, forKey: .rest),
            leftAt: try container.decodeIfPresent(Date.self, forKey: .leftAt),
            savedAt: try container.decodeIfPresent(Date.self, forKey: .savedAt) ?? .distantPast
        )
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(session, forKey: .session)
        try container.encodeIfPresent(garminUnits, forKey: .garminUnits)
        try container.encodeIfPresent(pastWorkoutMinutes, forKey: .pastWorkoutMinutes)
        if !missingGear.isEmpty {
            try container.encode(missingGear.map(\.rawValue).sorted(), forKey: .missingGear)
        }
        if !swappedOut.isEmpty {
            try container.encode(swappedOut.sorted(), forKey: .swappedOut)
        }
        try container.encodeIfPresent(rest, forKey: .rest)
        try container.encodeIfPresent(leftAt, forKey: .leftAt)
        try container.encode(savedAt, forKey: .savedAt)
    }
}

extension WorkoutDraft {
    /// How long a workout can sit untouched before coming back to it asks whether you
    /// are still going.
    ///
    /// Long enough for a rest, a phone call, or a drive between gyms; a night's sleep
    /// is longer. It only asks. A workout is never ended for you, but finishing one
    /// left since yesterday would make it last all night, so saving it as it stood
    /// when you left is offered too.
    public static let longBreak: TimeInterval = 6 * 3600

    /// This draft as it should come back at `now`, or `nil` when there is nothing to
    /// put back.
    ///
    /// Always put back as it was, every set logged in it included, however long ago
    /// it was left, unless it is already in `history`: then it was finished and only
    /// clearing the draft did not happen, so it is not put back to be finished twice.
    /// A rest that ran out meanwhile, or whose exercise is gone, is dropped. Left
    /// longer than ``longBreak`` it comes back with ``leftAt`` set, so you are asked
    /// whether you are carrying on. A clock that has gone backwards counts as no time.
    public func restored(history: [WorkoutSession], now: Date) -> WorkoutDraft? {
        if history.contains(where: { $0.id == session.id }) { return nil }
        var restored = self
        if let rest {
            let entryGone = rest.entryID.map { id in
                !session.entries.contains { $0.id == id }
            } ?? false
            if rest.endsAt <= now || entryGone { restored.rest = nil }
        }
        if restored.leftAt == nil, now.timeIntervalSince(savedAt) >= Self.longBreak {
            restored.leftAt = savedAt
        }
        return restored
    }

    /// When a workout saved without being finished can be said to have ended: a past
    /// workout after its stated length, otherwise when its last set was logged, or
    /// when it was left if nothing was. Never before it started.
    public var endedAt: Date {
        if let minutes = pastWorkoutMinutes {
            return session.startedAt.addingTimeInterval(TimeInterval(minutes * 60))
        }
        let lastSet = session.entries
            .flatMap(\.sets)
            .filter(\.isCompleted)
            .compactMap(\.completedAt)
            .max()
        return max(lastSet ?? leftAt ?? savedAt, session.startedAt)
    }
}

extension WorkoutSession {
    /// This workout as it goes into history: ended at `endedAt`, with only the sets
    /// that were done.
    ///
    /// Prescribed but never logged sets are dropped: kept, they would leave
    /// uncompleted sets in history, and every engine accessor filters on
    /// `isCompleted` anyway, so they would be invisible dead weight.
    public func finished(at endedAt: Date, sessionRPE: Double? = nil) -> WorkoutSession {
        var session = self
        session.endedAt = endedAt
        session.sessionRPE = sessionRPE
        for index in session.entries.indices {
            session.entries[index].sets.removeAll { !$0.isCompleted }
        }
        session.entries.removeAll { $0.sets.isEmpty }
        return session
    }
}

/// Where the workout in progress is kept between launches.
public protocol WorkoutDraftStore: Sendable {
    /// The draft, or `nil` when there is none. Throws when one is there but cannot
    /// be read, so the caller can decide to drop it.
    func load() async throws -> WorkoutDraft?
    /// Replace the draft.
    func save(_ draft: WorkoutDraft) async throws
    /// Remove the draft, if there is one.
    func clear() async throws
}

/// A draft kept in memory, for tests and the demo.
public actor InMemoryWorkoutDraftStore: WorkoutDraftStore {
    private var draft: WorkoutDraft?

    public init(draft: WorkoutDraft? = nil) {
        self.draft = draft
    }

    public func load() async throws -> WorkoutDraft? { draft }
    public func save(_ draft: WorkoutDraft) async throws { self.draft = draft }
    public func clear() async throws { draft = nil }
}

/// A draft kept as one JSON file, written whole and atomically on every save.
///
/// The file is small, a few kilobytes at most, so rewriting it is cheaper than
/// anything cleverer, and an atomic write means a launch never finds half a draft.
/// On iOS it gets the same Data Protection class as the database: readable while the
/// app has it, not once the phone locks.
public actor FileWorkoutDraftStore: WorkoutDraftStore {
    public let url: URL

    /// Larger than this is not a draft. A session of hundreds of sets is well under
    /// 100 KB; this only stops a damaged file from being read into memory whole.
    public static let maximumBytes = 4 * 1024 * 1024

    public init(url: URL) {
        self.url = url
    }

    /// The draft beside the database, in the platform's application-support directory.
    public static func standard(
        fileName: String = "bodvod-workout-in-progress.json"
    ) throws -> FileWorkoutDraftStore {
        let base = try FileManager.default.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
        let directory = base.appendingPathComponent("BodVod", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return FileWorkoutDraftStore(url: directory.appendingPathComponent(fileName))
    }

    public func load() async throws -> WorkoutDraft? {
        do {
            let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
            if let size = attributes[.size] as? Int, size > Self.maximumBytes {
                throw StoreError.corruptRecord(id: "draft", underlying: "File is too large")
            }
            let data = try Data(contentsOf: url)
            return try Self.decoder.decode(WorkoutDraft.self, from: data)
        } catch let error as DecodingError {
            throw StoreError.corruptRecord(id: "draft", underlying: String(describing: error))
        } catch let error as CocoaError where error.code == .fileNoSuchFile
            || error.code == .fileReadNoSuchFile {
            return nil
        }
    }

    public func save(_ draft: WorkoutDraft) async throws {
        let data = try Self.encoder.encode(draft)
        var options: Data.WritingOptions = [.atomic]
        #if os(iOS) || os(watchOS)
            options.insert(.completeFileProtectionUnlessOpen)
        #endif
        try data.write(to: url, options: options)
    }

    public func clear() async throws {
        do {
            try FileManager.default.removeItem(at: url)
        } catch let error as CocoaError where error.code == .fileNoSuchFile {
            return
        }
    }

    // The same conventions as the export container, so the file reads the same way.
    private static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }()

    private static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()
}
