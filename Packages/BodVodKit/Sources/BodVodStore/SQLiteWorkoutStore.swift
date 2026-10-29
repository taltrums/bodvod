import BodVodCore
import BodVodSecurity
import Foundation
import SQLite3

/// A `WorkoutStore` backed by hand-rolled SQLite.
///
/// Hand-rolled and not SwiftData, whose macros would make the core un-compilable
/// without Xcode; and not CloudKit, which would mean your training data leaving the
/// device. SQLite ships with the OS, so there is no third-party dependency to audit
/// or trust — the same reason the package has none.
///
/// **Sessions are stored as JSON payloads with their dates lifted out into real
/// columns.** Not a fully normalised sessions/entries/sets schema, deliberately:
///
/// - The engine always consumes whole sessions. `FatigueModel`, `VolumeAccounting`,
///   and `ProgressionEngine` each walk the complete list, so there is no query that
///   a normalised schema would make possible and this one does not.
/// - The JSON shape is already the export format, already schema-versioned, and
///   already covered by round-trip tests. Normalising would mean a second encoding
///   of the same model, kept in step by hand.
/// - `started_at` and `ended_at` are still real indexed columns, so date-range
///   queries are real queries rather than a full scan and filter.
///
/// If a future feature genuinely needs to query inside a session — "every set above
/// 90% of estimated max", say — that is the point to normalise, and the payload can
/// be migrated into tables then.
///
/// An actor because a `sqlite3` handle must not be touched from two threads at
/// once. Letting the compiler enforce that beats a comment asking people not to.
public actor SQLiteWorkoutStore: WorkoutStore {
    /// Schema version of the *database layout*, distinct from
    /// ``BodVod/schemaVersion``, which versions the encoded model. They move
    /// independently: adding a table is not a change to the payload format.
    public static let databaseSchemaVersion: Int32 = 1

    private var handle: SQLiteHandle?
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder

    public let url: URL

    // MARK: Lifecycle

    /// Open or create a store at `url`, creating parent directories as needed.
    public init(url: URL) throws {
        self.url = url

        encoder = JSONEncoder()
        // Sorted keys so a payload rewritten with unchanged content produces
        // identical bytes — which keeps backups and diffs meaningful.
        encoder.outputFormatting = [.sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601

        let directory = url.deletingLastPathComponent()
        try? FileManager.default.createDirectory(
            at: directory, withIntermediateDirectories: true
        )

        var db: OpaquePointer?
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX
        guard sqlite3_open_v2(url.path, &db, flags, nil) == SQLITE_OK, let db else {
            let message = db.map { String(cString: sqlite3_errmsg($0)) } ?? "unknown"
            sqlite3_close(db)
            throw StoreError.cannotOpen(message)
        }
        handle = SQLiteHandle(pointer: db)

        // Before anything writes: a damaged file must be refused as it is, not
        // "repaired" by a migration or a WAL switch that rewrites its header.
        try Self.checkIntegrity(db)
        try Self.configure(db)
        try Self.migrate(db, snapshotTo: Self.migrationSnapshotURL(forDatabaseAt: url))

        // Data Protection on the file and its sidecars. Best-effort rather than
        // fatal: an unprotected store that still saves is better than a phone that
        // silently falls back to memory and loses the next workout.
        _ = try? StoreProtection.apply(toDatabaseAt: url)
    }

    /// The store in the platform's application-support directory.
    public static func standard(fileName: String = "bodvod.sqlite") throws -> SQLiteWorkoutStore {
        let base = try FileManager.default.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
        return try SQLiteWorkoutStore(url: base.appendingPathComponent("BodVod/\(fileName)"))
    }

    deinit {
        // Closing here is only legal because `SQLiteHandle` is `Sendable`: an
        // actor's deinit is nonisolated and cannot touch non-Sendable isolated
        // state, which a bare `OpaquePointer?` is.
        handle?.close()
    }

    /// Checkpoint the write-ahead log into the main database file.
    ///
    /// Without this the WAL is never folded back in during normal use, and the steady
    /// state is lopsided: a ~4 KB `bodvod.sqlite` beside a ~150 KB `bodvod.sqlite-wal`
    /// holding almost all the actual training data. That is not a durability problem —
    /// WAL is durable — but it matters for everything downstream. Any future file
    /// protection has to be applied to `-wal` and `-shm` separately, since SQLite
    /// creates them after the main file and they inherit nothing from it, so leaving
    /// the data over there is an easy way to protect 4 KB and miss 150.
    ///
    /// Failures are non-fatal: a checkpoint that does not happen costs tidiness, not
    /// data, so it is not worth failing an app-backgrounding over.
    public func flush() async throws {
        guard let handle, !handle.isClosed else { return }
        try? Self.exec(handle.pointer, "PRAGMA wal_checkpoint(TRUNCATE);")
        // Sidecars can appear after open, so protection is re-applied on the way out.
        _ = try? StoreProtection.apply(toDatabaseAt: url)
    }

    /// Close early. Idempotent, and safe to call before deinit.
    ///
    /// Checkpoints first, so a closed store leaves the database file complete rather
    /// than a stub plus a sidecar.
    public func close() {
        if let handle, !handle.isClosed {
            try? Self.exec(handle.pointer, "PRAGMA wal_checkpoint(TRUNCATE);")
        }
        handle?.close()
        handle = nil
    }

    // MARK: Integrity

    /// `PRAGMA quick_check`: a structural check of every page, cheap enough to run on
    /// every open for a database this size.
    ///
    /// Without it, corruption surfaced as a scatter of decode failures, or not at all
    /// until the numbers were quietly wrong. A file that is not a SQLite database at
    /// all fails here too, since preparing any statement against it reports so.
    private static func checkIntegrity(_ db: OpaquePointer) throws {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, "PRAGMA quick_check;", -1, &statement, nil) == SQLITE_OK
        else {
            throw StoreError.corruptDatabase(errorMessage(db))
        }
        defer { sqlite3_finalize(statement) }

        var problems: [String] = []
        var result = sqlite3_step(statement)
        while result == SQLITE_ROW {
            if let text = sqlite3_column_text(statement, 0) {
                let line = String(cString: text)
                if line != "ok", problems.count < 5 {
                    problems.append(line)
                }
            }
            result = sqlite3_step(statement)
        }
        guard result == SQLITE_DONE else {
            throw StoreError.corruptDatabase(errorMessage(db))
        }
        guard problems.isEmpty else {
            throw StoreError.corruptDatabase(problems.joined(separator: "; "))
        }
    }

    // MARK: Schema

    private static func configure(_ db: OpaquePointer) throws {
        // WAL survives a crash mid-write without losing the whole file, which for a
        // training log means not losing months to one bad shutdown.
        try exec(db, "PRAGMA journal_mode=WAL;")
        try exec(db, "PRAGMA foreign_keys=ON;")
        // Durability over speed. A workout log is written a few times a minute at
        // most; there is nothing to gain by risking the last write.
        try exec(db, "PRAGMA synchronous=FULL;")
        // Deleted and overwritten content is zeroed, not just unlinked. SQLite's default
        // is off, and some builds use `FAST`, which only zeroes what costs no extra
        // I/O, so it is set explicitly. Without it a deleted or edited workout's
        // overflow pages — any session past a few kilobytes — stayed on disk in plain
        // text until something happened to reuse them. Measured against a copy of this schema with a 7 KB session: 23
        // copies of it survived a delete and a checkpoint under `FAST`, none under
        // `ON`. The cost is a few extra page writes on a store written a few times a
        // minute.
        try exec(db, "PRAGMA secure_delete=ON;")
    }

    private static func migrate(_ db: OpaquePointer, snapshotTo snapshotURL: URL) throws {
        let current = try userVersion(db)

        guard current <= databaseSchemaVersion else {
            throw StoreError.unsupportedSchema(
                found: Int(current), supported: Int(databaseSchemaVersion)
            )
        }
        guard current < databaseSchemaVersion else { return }

        // A store that already holds data is copied aside before its layout changes,
        // so a migration that turns out wrong in the field still leaves the old file
        // to recover from. Version 0 is a fresh file with nothing in it to keep.
        //
        // Fatal on purpose: if there is not room for a copy, there is not reliably
        // room for the migration either, and the untouched file is the safer thing
        // to leave behind. The next launch tries again.
        if current > 0 {
            try writeSnapshot(db, to: snapshotURL)
        }

        // One transaction, so a crash or a failed step leaves the file at the old
        // version rather than half-migrated. `user_version` is transactional.
        try exec(db, "BEGIN IMMEDIATE TRANSACTION;")
        do {
            try applyMigrations(db, from: current)
            try exec(db, "COMMIT;")
        } catch {
            try? exec(db, "ROLLBACK;")
            throw error
        }
    }

    private static func applyMigrations(_ db: OpaquePointer, from current: Int32) throws {
        if current < 1 {
            try exec(db, """
                CREATE TABLE IF NOT EXISTS sessions (
                    id             TEXT    PRIMARY KEY NOT NULL,
                    started_at     REAL    NOT NULL,
                    ended_at       REAL,
                    model_version  INTEGER NOT NULL,
                    payload        TEXT    NOT NULL
                );
                """)
            // Every engine read is date-ordered or date-bounded.
            try exec(db, "CREATE INDEX IF NOT EXISTS sessions_started_at "
                + "ON sessions(started_at);")
            try exec(db, """
                CREATE TABLE IF NOT EXISTS settings (
                    key     TEXT PRIMARY KEY NOT NULL,
                    payload TEXT NOT NULL
                );
                """)
            try exec(db, "PRAGMA user_version=1;")
        }
    }

    // MARK: Migration snapshot

    /// Where the copy taken before a schema migration is kept: beside the database,
    /// so it shares the directory's Data Protection class.
    public static func migrationSnapshotURL(forDatabaseAt url: URL) -> URL {
        URL(fileURLWithPath: url.path + "-before-migration")
    }

    /// Copy the database as it is now to ``migrationSnapshotURL(forDatabaseAt:)``,
    /// replacing any earlier copy. Returns where it went.
    ///
    /// Opening the copy with ``init(url:)`` gives the store as it was at this
    /// moment. Taken automatically before every migration of a store that already
    /// holds data.
    @discardableResult
    public func writeMigrationSnapshot() throws -> URL {
        let target = Self.migrationSnapshotURL(forDatabaseAt: url)
        try Self.writeSnapshot(try db(), to: target)
        return target
    }

    /// `VACUUM INTO` rather than copying the files: it reads through SQLite, so the
    /// copy is one consistent, self-contained database whether the latest writes are
    /// in the main file or still in the WAL, and freed pages are not carried across.
    ///
    /// The copy holds the same plaintext as the database and gets the same
    /// protection class. Only one is kept, and ``deleteEverything()`` removes it.
    private static func writeSnapshot(_ db: OpaquePointer, to target: URL) throws {
        let fileManager = FileManager.default
        // `VACUUM INTO` refuses to overwrite a non-empty file.
        if fileManager.fileExists(atPath: target.path) {
            try fileManager.removeItem(at: target)
        }
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, "VACUUM INTO ?;", -1, &statement, nil) == SQLITE_OK
        else { throw StoreError.operationFailed(errorMessage(db)) }
        defer { sqlite3_finalize(statement) }
        bindText(statement, 1, target.path)
        guard sqlite3_step(statement) == SQLITE_DONE else {
            let message = errorMessage(db)
            try? fileManager.removeItem(at: target)
            throw StoreError.operationFailed("could not snapshot before migrating: \(message)")
        }
        _ = try? StoreProtection.apply(toDatabaseAt: target)
    }

    private static func userVersion(_ db: OpaquePointer) throws -> Int32 {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, "PRAGMA user_version;", -1, &statement, nil) == SQLITE_OK
        else { throw StoreError.operationFailed(errorMessage(db)) }
        defer { sqlite3_finalize(statement) }
        guard sqlite3_step(statement) == SQLITE_ROW else { return 0 }
        return sqlite3_column_int(statement, 0)
    }

    // MARK: Primitives

    private static func errorMessage(_ db: OpaquePointer) -> String {
        String(cString: sqlite3_errmsg(db))
    }

    private static func exec(_ db: OpaquePointer, _ sql: String) throws {
        var raw: UnsafeMutablePointer<CChar>?
        guard sqlite3_exec(db, sql, nil, nil, &raw) == SQLITE_OK else {
            let message = raw.map { String(cString: $0) } ?? errorMessage(db)
            sqlite3_free(raw)
            throw StoreError.operationFailed(message)
        }
    }

    private func db() throws -> OpaquePointer {
        guard let handle, !handle.isClosed else {
            throw StoreError.cannotOpen("store is closed")
        }
        return handle.pointer
    }

    /// Prepare, bind, step, finalise — the shape every statement here needs.
    private func run(_ sql: String, bind: (OpaquePointer?) -> Void = { _ in }) throws {
        let db = try db()
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else {
            throw StoreError.operationFailed(Self.errorMessage(db))
        }
        defer { sqlite3_finalize(statement) }
        bind(statement)
        let code = sqlite3_step(statement)
        guard code == SQLITE_DONE || code == SQLITE_ROW else {
            throw StoreError.operationFailed(Self.errorMessage(db))
        }
    }

    private func queryText(_ sql: String, bind: (OpaquePointer?) -> Void = { _ in }) throws
        -> [String]
    {
        let db = try db()
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else {
            throw StoreError.operationFailed(Self.errorMessage(db))
        }
        defer { sqlite3_finalize(statement) }
        bind(statement)

        var rows: [String] = []
        while true {
            let code = sqlite3_step(statement)
            if code == SQLITE_ROW {
                if let raw = sqlite3_column_text(statement, 0) {
                    rows.append(String(cString: raw))
                }
            } else if code == SQLITE_DONE {
                break
            } else {
                throw StoreError.operationFailed(Self.errorMessage(db))
            }
        }
        return rows
    }

    /// `SQLITE_TRANSIENT`: tell SQLite to copy the bound bytes, since the Swift
    /// string backing them is gone the moment this call returns.
    private static func bindText(_ statement: OpaquePointer?, _ index: Int32, _ value: String) {
        _ = value.withCString { pointer in
            sqlite3_bind_text(statement, index, pointer, -1, SQLITE_TRANSIENT_HANDLE)
        }
    }

    // MARK: Sessions

    public func loadSessions() async throws -> [WorkoutSession] {
        let payloads = try queryText(
            "SELECT payload FROM sessions ORDER BY started_at ASC;"
        )
        return try payloads.map { payload in
            do {
                return try decoder.decode(WorkoutSession.self, from: Data(payload.utf8))
            } catch {
                throw StoreError.corruptRecord(
                    id: "session", underlying: String(describing: error)
                )
            }
        }
    }

    public func save(session: WorkoutSession) async throws {
        try write(session: session)
    }

    /// The upsert itself, synchronous so a batch can run it inside a transaction with
    /// no suspension point in between: an `await` there would let another call onto
    /// the actor mid-transaction, and SQLite would reject its `BEGIN` or, worse, fold
    /// its write into this one's.
    private func write(session: WorkoutSession) throws {
        let payload = String(decoding: try encoder.encode(session), as: UTF8.self)
        try run(
            """
            INSERT INTO sessions (id, started_at, ended_at, model_version, payload)
            VALUES (?1, ?2, ?3, ?4, ?5)
            ON CONFLICT(id) DO UPDATE SET
                started_at = excluded.started_at,
                ended_at = excluded.ended_at,
                model_version = excluded.model_version,
                payload = excluded.payload;
            """
        ) { statement in
            Self.bindText(statement, 1, session.id.uuidString)
            sqlite3_bind_double(statement, 2, session.startedAt.timeIntervalSince1970)
            if let ended = session.endedAt {
                sqlite3_bind_double(statement, 3, ended.timeIntervalSince1970)
            } else {
                sqlite3_bind_null(statement, 3)
            }
            sqlite3_bind_int(statement, 4, Int32(BodVod.schemaVersion))
            Self.bindText(statement, 5, payload)
        }
    }

    /// Batch save in one transaction, so a partial write cannot leave half a block
    /// of training in the file.
    public func save(sessions: [WorkoutSession]) async throws {
        guard !sessions.isEmpty else { return }
        let db = try db()
        try Self.exec(db, "BEGIN IMMEDIATE TRANSACTION;")
        do {
            for session in sessions {
                try write(session: session)
            }
            try Self.exec(db, "COMMIT;")
        } catch {
            try? Self.exec(db, "ROLLBACK;")
            throw error
        }
    }

    /// Delete one session for good.
    ///
    /// `secure_delete` zeroes the freed space, but in WAL mode it does that in new
    /// copies of the pages, written to the log. Until a checkpoint copies those back,
    /// the main file still holds the old pages, and so does any earlier frame in the
    /// log. So it checkpoints straight away rather than leaving the workout readable
    /// until the app next leaves the foreground. A failed checkpoint costs nothing but
    /// that delay — the next `flush` does it — so it does not fail a delete that has
    /// happened.
    public func deleteSession(id: UUID) async throws {
        try run("DELETE FROM sessions WHERE id = ?1;") { statement in
            Self.bindText(statement, 1, id.uuidString)
        }
        checkpointAfterDelete()
    }

    /// Fold the log into the main file now, so what was just deleted is gone from
    /// both. Best effort, for the reason given on ``deleteSession(id:)``.
    private func checkpointAfterDelete() {
        guard let handle, !handle.isClosed else { return }
        try? Self.exec(handle.pointer, "PRAGMA wal_checkpoint(TRUNCATE);")
    }

    /// Sessions overlapping a date range, resolved in SQL rather than by loading
    /// everything and filtering — the reason the dates are real columns.
    public func loadSessions(from start: Date, to end: Date) async throws -> [WorkoutSession] {
        let payloads = try queryText(
            """
            SELECT payload FROM sessions
            WHERE started_at >= ?1 AND started_at <= ?2
            ORDER BY started_at ASC;
            """
        ) { statement in
            sqlite3_bind_double(statement, 1, start.timeIntervalSince1970)
            sqlite3_bind_double(statement, 2, end.timeIntervalSince1970)
        }
        return try payloads.map { payload in
            do {
                return try decoder.decode(WorkoutSession.self, from: Data(payload.utf8))
            } catch {
                throw StoreError.corruptRecord(
                    id: "session", underlying: String(describing: error)
                )
            }
        }
    }

    public func sessionCount() async throws -> Int {
        let rows = try queryText("SELECT CAST(COUNT(*) AS TEXT) FROM sessions;")
        return rows.first.flatMap(Int.init) ?? 0
    }

    // MARK: Settings

    private func loadSetting<T: Decodable>(_ key: String, as type: T.Type) throws -> T? {
        let rows = try queryText("SELECT payload FROM settings WHERE key = ?1;") { statement in
            Self.bindText(statement, 1, key)
        }
        guard let payload = rows.first else { return nil }
        do {
            return try decoder.decode(type, from: Data(payload.utf8))
        } catch {
            throw StoreError.corruptRecord(id: key, underlying: String(describing: error))
        }
    }

    private func saveSetting<T: Encodable>(_ key: String, _ value: T) throws {
        let payload = String(decoding: try encoder.encode(value), as: UTF8.self)
        try run(
            """
            INSERT INTO settings (key, payload) VALUES (?1, ?2)
            ON CONFLICT(key) DO UPDATE SET payload = excluded.payload;
            """
        ) { statement in
            Self.bindText(statement, 1, key)
            Self.bindText(statement, 2, payload)
        }
    }

    public func loadProfile() async throws -> UserProfile? {
        try loadSetting("profile", as: UserProfile.self)
    }

    public func save(profile: UserProfile) async throws {
        try saveSetting("profile", profile)
    }

    public func loadRecoveryProfile() async throws -> RecoveryProfile? {
        try loadSetting("recovery", as: RecoveryProfile.self)
    }

    public func save(recovery: RecoveryProfile) async throws {
        try saveSetting("recovery", recovery)
    }

    // MARK: Templates
    //
    // Stored as a single JSON array under one settings key rather than in a table of
    // their own. Same reasoning as sessions-as-payloads, and stronger here: templates
    // number in the handful, are always read wholesale, and there is no query a table
    // would enable. Using the existing `settings` table also means no schema migration
    // for a feature that adds no new access pattern.
    //
    // If templates ever need to be queried individually — "which templates use the
    // deadlift" — that is the point to promote them to a table.

    public func loadTemplates() async throws -> [WorkoutTemplate] {
        try readTemplates()
    }

    public func save(template: WorkoutTemplate) async throws {
        try updateTemplates { all in
            all.removeAll { $0.id == template.id }
            all.append(template)
        }
    }

    public func deleteTemplate(id: UUID) async throws {
        try updateTemplates { all in
            all.removeAll { $0.id == id }
        }
        checkpointAfterDelete()
    }

    private func readTemplates() throws -> [WorkoutTemplate] {
        let stored = try loadSetting("templates", as: [WorkoutTemplate].self) ?? []
        return stored.sorted { $0.createdAt < $1.createdAt }
    }

    /// Read, change, and write the template list as one transaction with no
    /// suspension point inside it, so two changes can never interleave and one
    /// quietly undo the other.
    private func updateTemplates(_ change: (inout [WorkoutTemplate]) -> Void) throws {
        let db = try db()
        try Self.exec(db, "BEGIN IMMEDIATE TRANSACTION;")
        do {
            var all = try readTemplates()
            change(&all)
            try saveSetting("templates", all.sorted { $0.createdAt < $1.createdAt })
            try Self.exec(db, "COMMIT;")
        } catch {
            try? Self.exec(db, "ROLLBACK;")
            throw error
        }
    }

    // MARK: The workout in progress
    //
    // Under one settings key too, and for the same reasons: there is only ever one, it
    // is always read whole, and it needs no schema migration. Not in the sessions
    // table, which is history — everything that reads history would otherwise have to
    // learn to skip it.
    //
    // A payload that cannot be read is reported and left alone, like an unreadable
    // profile: a later build may read it. Starting another workout replaces it.

    public func loadActiveWorkout() async throws -> ActiveWorkout? {
        try loadSetting("activeWorkout", as: ActiveWorkout.self)
    }

    public func save(activeWorkout: ActiveWorkout?) async throws {
        guard let activeWorkout else {
            try run("DELETE FROM settings WHERE key = 'activeWorkout';")
            // A discarded workout should not stay readable in the log until the app
            // next leaves the foreground, for the reason given on `deleteSession`.
            checkpointAfterDelete()
            return
        }
        try saveSetting("activeWorkout", activeWorkout)
    }

    public func deleteEverything() async throws {
        let db = try db()
        try Self.exec(db, "BEGIN IMMEDIATE TRANSACTION;")
        do {
            try Self.exec(db, "DELETE FROM sessions;")
            try Self.exec(db, "DELETE FROM settings;")
            try Self.exec(db, "COMMIT;")
        } catch {
            try? Self.exec(db, "ROLLBACK;")
            throw error
        }

        // `DELETE` unlinks rows; it does not reclaim their pages. Measured on a real
        // database before `secure_delete` was turned on, 34 of 36 training records were
        // still recoverable with `strings` *after* this method returned and while
        // `SELECT count(*)` reported zero. `secure_delete=ON` now zeroes the freed
        // space, and `VACUUM` stays anyway: it also returns the file to its smallest
        // size, so the length of the file says nothing about how much was deleted.
        //
        // Both statements run outside the transaction because neither is permitted
        // inside one, and **the order matters**: `VACUUM` first, then checkpoint.
        //
        // Checkpointing first looks right and does nothing. In WAL mode `VACUUM`
        // writes the rebuilt database into the WAL, so the main file keeps its old
        // pages until a checkpoint moves the compacted version across. The first
        // version of this fix had the two the other way round and left every record
        // recoverable — the regression test in `StoreSuite` caught it, which is why
        // that test reads the raw file bytes instead of trusting the row count.
        //
        // Failures here are deliberately not swallowed: a delete that silently leaves
        // data behind is exactly the outcome this method exists to prevent.
        try Self.exec(db, "VACUUM;")
        try Self.exec(db, "PRAGMA wal_checkpoint(TRUNCATE);")

        // A migration snapshot is a full copy of the history this just deleted.
        let snapshot = Self.migrationSnapshotURL(forDatabaseAt: url)
        if FileManager.default.fileExists(atPath: snapshot.path) {
            try FileManager.default.removeItem(at: snapshot)
        }
    }
}

/// Owner of the raw `sqlite3` handle, responsible for closing it exactly once.
///
/// Exists because an actor's `deinit` is nonisolated and so cannot access
/// non-Sendable isolated state — a bare `OpaquePointer?` included. Giving the
/// pointer an owner that *is* `Sendable` lets the actor close it on the way out,
/// and puts the close in one place rather than on every exit path.
///
/// `@unchecked Sendable` is sound here because every access goes through the owning
/// actor, which serialises it; the flag records that the compiler is being asked to
/// take that on trust, and why.
final class SQLiteHandle: @unchecked Sendable {
    let pointer: OpaquePointer
    private(set) var isClosed = false

    init(pointer: OpaquePointer) {
        self.pointer = pointer
    }

    func close() {
        guard !isClosed else { return }
        isClosed = true
        sqlite3_close(pointer)
    }

    deinit {
        close()
    }
}

/// `SQLITE_TRANSIENT` is a macro cast from -1, which does not survive into Swift.
private let SQLITE_TRANSIENT_HANDLE = unsafeBitCast(
    -1, to: sqlite3_destructor_type.self
)
