import Foundation

/// Why a store operation failed.
///
/// Concrete cases rather than a bare `Error`, because the app has to be able to
/// tell "your data is fine, this write failed" from "the file is from a newer
/// version and I refuse to guess at it" — those need different words to the user.
public enum StoreError: Error, Sendable, CustomStringConvertible {
    /// The store could not be opened or created.
    case cannotOpen(String)
    /// A read or write failed.
    case operationFailed(String)
    /// The file was written by a schema version this build does not understand.
    ///
    /// Refusing is the whole point: a half-read training history is worse than a
    /// failed load, because you will not notice until the numbers have been quietly
    /// wrong for months.
    case unsupportedSchema(found: Int, supported: Int)
    /// Stored bytes could not be decoded.
    case corruptRecord(id: String, underlying: String)
    /// The database file itself is damaged, or is not a database at all.
    ///
    /// Found by an integrity check when the store opens, so it surfaces as one clear
    /// diagnostic instead of a scatter of decode failures later. The file is left
    /// exactly as it was, so it can still be recovered.
    case corruptDatabase(String)

    public var description: String {
        switch self {
        case let .cannotOpen(detail):
            "Could not open the workout store: \(detail)"
        case let .operationFailed(detail):
            "Store operation failed: \(detail)"
        case let .unsupportedSchema(found, supported):
            "This data is schema v\(found); this build understands v\(supported). "
                + "Refusing to read it rather than risk misreading your history."
        case let .corruptRecord(id, underlying):
            "Record \(id) could not be read: \(underlying)"
        case let .corruptDatabase(detail):
            "The workout database is damaged (\(detail)). It has been left untouched so "
                + "it can be recovered."
        }
    }
}

/// Somewhere to keep training history.
///
/// A protocol so the engine and the UI never learn where data lives, and so tests
/// can run against memory rather than a file. `Sendable` and `async` throughout
/// because the real implementation serialises access to a database handle and the
/// UI must not block on it.
///
/// Deliberately whole-session granularity: the engine consumes entire sessions —
/// `FatigueModel`, `VolumeAccounting`, and `ProgressionEngine` all walk the full
/// list — so a finer-grained API would exist only to be immediately undone by
/// every caller.
public protocol WorkoutStore: Sendable {
    /// Every session, oldest first.
    func loadSessions() async throws -> [WorkoutSession]
    /// Insert or replace one session.
    func save(session: WorkoutSession) async throws
    /// Insert or replace many, as one transaction where the store supports it.
    func save(sessions: [WorkoutSession]) async throws
    func deleteSession(id: UUID) async throws

    func loadProfile() async throws -> UserProfile?
    func save(profile: UserProfile) async throws

    func loadRecoveryProfile() async throws -> RecoveryProfile?
    func save(recovery: RecoveryProfile) async throws

    /// Saved workout templates.
    func loadTemplates() async throws -> [WorkoutTemplate]
    func save(template: WorkoutTemplate) async throws
    func deleteTemplate(id: UUID) async throws

    /// The workout in progress, saved after every change so it outlives the app being
    /// closed. Apart from the history: it is not training history until it is
    /// finished, and then it is saved as a session like any other.
    func loadActiveWorkout() async throws -> ActiveWorkout?
    /// Replace the saved workout in progress, or with `nil` remove it.
    func save(activeWorkout: ActiveWorkout?) async throws

    /// Push anything pending to durable storage and compact whatever the
    /// implementation defers.
    ///
    /// Exists because a write-ahead log is a *deferred* write by design. A store can be
    /// perfectly durable and still keep most of its bytes in a sidecar file
    /// indefinitely, which matters for anything that later protects, backs up, or
    /// inspects the main database. Call it when the app is leaving the foreground.
    ///
    /// Optional to implement — for an in-memory store there is nothing to flush.
    func flush() async throws

    /// Remove everything.
    ///
    /// Implementations must make this mean it. A plain SQL `DELETE` unlinks rows
    /// while leaving them recoverable in free pages, so a store backed by a database
    /// has to reclaim those too — `SQLiteWorkoutStore` checkpoints and `VACUUM`s for
    /// exactly this reason. Reporting zero rows while the bytes are still on disk is
    /// the failure this method exists to prevent, and it is not a failure the caller
    /// can detect.
    func deleteEverything() async throws
}

extension WorkoutStore {
    /// Nothing to flush by default.
    public func flush() async throws {}

    /// Default batch save, for stores with no transaction support of their own.
    public func save(sessions: [WorkoutSession]) async throws {
        for session in sessions {
            try await save(session: session)
        }
    }
}

/// An in-memory store, for tests and for previewing without touching disk.
///
/// An actor rather than a class with a lock: the compiler then enforces the
/// serialisation instead of a reviewer having to notice a missing `lock()`.
public actor InMemoryWorkoutStore: WorkoutStore {
    private var sessions: [UUID: WorkoutSession] = [:]
    private var profile: UserProfile?
    private var recovery: RecoveryProfile?
    private var templates: [UUID: WorkoutTemplate] = [:]
    private var activeWorkout: ActiveWorkout?

    /// Set to have every operation throw, so error paths can be tested. Nothing
    /// exercises a failure branch that cannot be triggered.
    public var failureToInject: StoreError?

    public init(sessions: [WorkoutSession] = []) {
        for session in sessions {
            self.sessions[session.id] = session
        }
    }

    public func setFailure(_ error: StoreError?) {
        failureToInject = error
    }

    /// Set to have only saving a session to history throw, so a failed finish can be
    /// tested with the saved workout in progress still readable and writable.
    public var sessionSaveFailure: StoreError?

    public func setSessionSaveFailure(_ error: StoreError?) {
        sessionSaveFailure = error
    }

    private func checkInjectedFailure() throws {
        if let failureToInject { throw failureToInject }
    }

    public func loadSessions() async throws -> [WorkoutSession] {
        try checkInjectedFailure()
        return sessions.values.sorted { $0.startedAt < $1.startedAt }
    }

    public func save(session: WorkoutSession) async throws {
        try checkInjectedFailure()
        if let sessionSaveFailure { throw sessionSaveFailure }
        sessions[session.id] = session
    }

    public func deleteSession(id: UUID) async throws {
        try checkInjectedFailure()
        sessions[id] = nil
    }

    public func loadProfile() async throws -> UserProfile? {
        try checkInjectedFailure()
        return profile
    }

    public func save(profile: UserProfile) async throws {
        try checkInjectedFailure()
        self.profile = profile
    }

    public func loadRecoveryProfile() async throws -> RecoveryProfile? {
        try checkInjectedFailure()
        return recovery
    }

    public func save(recovery: RecoveryProfile) async throws {
        try checkInjectedFailure()
        self.recovery = recovery
    }

    public func loadTemplates() async throws -> [WorkoutTemplate] {
        try checkInjectedFailure()
        return templates.values.sorted { $0.createdAt < $1.createdAt }
    }

    public func save(template: WorkoutTemplate) async throws {
        try checkInjectedFailure()
        templates[template.id] = template
    }

    public func deleteTemplate(id: UUID) async throws {
        try checkInjectedFailure()
        templates[id] = nil
    }

    public func loadActiveWorkout() async throws -> ActiveWorkout? {
        try checkInjectedFailure()
        return activeWorkout
    }

    public func save(activeWorkout: ActiveWorkout?) async throws {
        try checkInjectedFailure()
        self.activeWorkout = activeWorkout
    }

    public func deleteEverything() async throws {
        try checkInjectedFailure()
        sessions.removeAll()
        templates.removeAll()
        profile = nil
        recovery = nil
        activeWorkout = nil
    }
}
