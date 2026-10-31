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

/// A rest between sets: when it ends, how long it was in all, and why it was longer
/// than planned when it was.
public struct RestPeriod: Codable, Sendable, Equatable {
    public var endsAt: Date
    public var seconds: Int
    public var note: String?

    public init(endsAt: Date, seconds: Int, note: String? = nil) {
        self.endsAt = endsAt
        self.seconds = max(0, seconds)
        self.note = note
    }

    private enum CodingKeys: String, CodingKey {
        case endsAt, seconds, note
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            endsAt: try container.decode(Date.self, forKey: .endsAt),
            seconds: try container.decodeIfPresent(Int.self, forKey: .seconds) ?? 0,
            note: try container.decodeIfPresent(String.self, forKey: .note)
        )
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(endsAt, forKey: .endsAt)
        try container.encode(seconds, forKey: .seconds)
        try container.encodeIfPresent(note, forKey: .note)
    }
}

/// The workout in progress and the state around it that is not in the session
/// itself.
public struct WorkoutDraft: Codable, Sendable, Equatable {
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
    /// When this was written.
    public var savedAt: Date

    public init(
        session: WorkoutSession,
        pastWorkoutMinutes: Int? = nil,
        missingGear: Set<Equipment> = [],
        swappedOut: Set<String> = [],
        rest: RestPeriod? = nil,
        savedAt: Date
    ) {
        self.session = session
        self.pastWorkoutMinutes = pastWorkoutMinutes
        self.missingGear = missingGear
        self.swappedOut = swappedOut
        self.rest = rest
        self.savedAt = savedAt
    }

    private enum CodingKeys: String, CodingKey {
        case session, pastWorkoutMinutes, missingGear, swappedOut, rest, savedAt
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        // Unknown gear from a newer build is skipped rather than failing the draft.
        let gear = try container.decodeIfPresent([String].self, forKey: .missingGear) ?? []
        self.init(
            session: try container.decode(WorkoutSession.self, forKey: .session),
            pastWorkoutMinutes: try container.decodeIfPresent(Int.self, forKey: .pastWorkoutMinutes),
            missingGear: Set(gear.compactMap(Equipment.init(rawValue:))),
            swappedOut: Set(try container.decodeIfPresent([String].self, forKey: .swappedOut) ?? []),
            rest: try container.decodeIfPresent(RestPeriod.self, forKey: .rest),
            savedAt: try container.decodeIfPresent(Date.self, forKey: .savedAt) ?? .distantPast
        )
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(session, forKey: .session)
        try container.encodeIfPresent(pastWorkoutMinutes, forKey: .pastWorkoutMinutes)
        if !missingGear.isEmpty {
            try container.encode(missingGear.map(\.rawValue).sorted(), forKey: .missingGear)
        }
        if !swappedOut.isEmpty {
            try container.encode(swappedOut.sorted(), forKey: .swappedOut)
        }
        try container.encodeIfPresent(rest, forKey: .rest)
        try container.encode(savedAt, forKey: .savedAt)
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
        let manager = FileManager.default
        guard manager.fileExists(atPath: url.path) else { return nil }
        let attributes = try manager.attributesOfItem(atPath: url.path)
        if let size = attributes[.size] as? Int, size > Self.maximumBytes {
            throw StoreError.operationFailed("the workout in progress file is too large to be one")
        }
        let data = try Data(contentsOf: url)
        return try Self.decoder.decode(WorkoutDraft.self, from: data)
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
        let manager = FileManager.default
        guard manager.fileExists(atPath: url.path) else { return }
        try manager.removeItem(at: url)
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
