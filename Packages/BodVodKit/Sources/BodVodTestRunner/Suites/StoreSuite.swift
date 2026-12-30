import BodVodCore
import BodVodStore
import Foundation
import SQLite3

// Persistence tests.
//
// The harness is synchronous, so async store calls are bridged with a small
// semaphore helper. Not elegant, but real: the alternative is an async harness,
// which is a bigger change than these tests justify, and the bridge is confined
// to this file.

/// Run an async throwing operation from a synchronous test body.
private func waitFor<T: Sendable>(
    timeout: TimeInterval = 10,
    _ operation: @escaping @Sendable () async throws -> T
) throws -> T {
    let box = ResultBox<T>()
    let semaphore = DispatchSemaphore(value: 0)
    Task {
        do {
            box.store(.success(try await operation()))
        } catch {
            box.store(.failure(error))
        }
        semaphore.signal()
    }
    guard semaphore.wait(timeout: .now() + timeout) == .success else {
        throw StoreError.operationFailed("timed out after \(timeout)s")
    }
    return try box.take().get()
}

/// A lock-guarded slot, so the value can cross the Task boundary legally.
private final class ResultBox<T: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var result: Result<T, Error>?

    func store(_ value: Result<T, Error>) {
        lock.lock()
        result = value
        lock.unlock()
    }

    func take() throws -> Result<T, Error> {
        lock.lock()
        defer { lock.unlock() }
        guard let result else {
            throw StoreError.operationFailed("no result recorded")
        }
        return result
    }
}

/// A fresh path in the temp directory, deleted by the caller.
private func temporaryStoreURL() -> URL {
    FileManager.default.temporaryDirectory
        .appendingPathComponent("bodvod-tests-\(UUID().uuidString)")
        .appendingPathComponent("store.sqlite")
}

private func removeStore(at url: URL) {
    try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
}

private let storeEpoch = Date(timeIntervalSince1970: 1_750_000_000)

private func sampleSession(
    daysAgo: Double,
    exerciseID: String = "barbell-bench-press",
    reps: Int = 8,
    weightKg: Double = 100,
    rpe: Double? = 7
) -> WorkoutSession {
    let start = storeEpoch.addingTimeInterval(-daysAgo * 24 * 3600)
    return WorkoutSession(
        startedAt: start,
        endedAt: start.addingTimeInterval(3600),
        title: "Session",
        entries: [
            ExerciseEntry(
                exerciseID: exerciseID,
                order: 0,
                sets: [
                    SetRecord(kind: .warmup, reps: 10, weightKg: weightKg * 0.5, rir: 5,
                              isCompleted: true, completedAt: start),
                    SetRecord(kind: .working, reps: reps, weightKg: weightKg, rir: 2,
                              isCompleted: true, completedAt: start.addingTimeInterval(300)),
                ]
            )
        ],
        bodyweightKg: 78,
        sessionRPE: rpe,
        origin: .generated
    )
}

let storeSuite = TestSuite(
    "Store",
    [
        // MARK: - In-memory

        TestCase("in-memory store round-trips sessions") { t in
            let store = InMemoryWorkoutStore()
            let session = sampleSession(daysAgo: 2)

            try waitFor { try await store.save(session: session) }
            let loaded = try waitFor { try await store.loadSessions() }

            t.expectEqual(loaded.count, 1, "one session saved")
            t.expectEqual(loaded.first?.id, session.id, "same id back")
            t.expectEqual(loaded.first?.entries.count, 1, "entry survived")
            t.expectEqual(loaded.first?.entries.first?.sets.count, 2, "both sets survived")
        },

        TestCase("in-memory store can be made to fail on demand") { t in
            // An error path that cannot be triggered is an error path that is never
            // really tested, so the fake can be told to break.
            let store = InMemoryWorkoutStore()
            try waitFor { await store.setFailure(.operationFailed("injected")) }

            var threw = false
            do {
                _ = try waitFor { try await store.loadSessions() }
            } catch {
                threw = true
            }
            t.expect(threw, "an injected failure must surface")

            try waitFor { await store.setFailure(nil) }
            let loaded = try waitFor { try await store.loadSessions() }
            t.expectEqual(loaded.count, 0, "and clearing it restores normal service")
        },

        // MARK: - SQLite

        TestCase("an archive rolls back when saving its recovery settings fails") { t in
            let url = temporaryStoreURL()
            defer { removeStore(at: url) }
            let store = try SQLiteWorkoutStore(url: url)
            let original = UserProfile(goal: .strength)
            let archive = ExportArchive(
                exportedAt: storeEpoch, profile: UserProfile(goal: .hypertrophy),
                recovery: RecoveryProfile(scale: 1.4), sessions: [sampleSession(daysAgo: 1)]
            )
            try waitFor { try await store.save(profile: original) }

            var connection: OpaquePointer?
            let opened = sqlite3_open(url.path, &connection)
            defer { sqlite3_close(connection) }
            guard opened == SQLITE_OK else { t.fail("could not open test connection"); return }
            let trigger = """
                CREATE TRIGGER fail_recovery BEFORE INSERT ON settings
                WHEN NEW.key = 'recovery'
                BEGIN SELECT RAISE(ABORT, 'injected write failure'); END;
                """
            guard sqlite3_exec(connection, trigger, nil, nil, nil) == SQLITE_OK else {
                t.fail("could not install failure trigger")
                return
            }
            do {
                try waitFor { try await store.save(archive: archive) }
                t.fail("the injected write should fail")
            } catch {
                let profile = try waitFor { try await store.loadProfile() }
                let count = try waitFor { try await store.sessionCount() }
                t.expectEqual(profile, original, "profile write rolled back")
                t.expectEqual(count, 0, "session writes rolled back")
            }
            guard sqlite3_exec(connection, "DROP TRIGGER fail_recovery;", nil, nil, nil) == SQLITE_OK
            else { t.fail("could not remove failure trigger"); return }
            try waitFor { try await store.save(archive: archive) }
            let profile = try waitFor { try await store.loadProfile() }
            let recovery = try waitFor { try await store.loadRecoveryProfile() }
            let sessions = try waitFor { try await store.loadSessions() }
            t.expectEqual(profile, archive.profile, "profile is restored on retry")
            t.expectEqual(recovery, archive.recovery, "recovery is restored on retry")
            t.expectEqual(sessions, archive.sessions, "retry saves the session once")
        },

        TestCase("data survives closing and reopening the database") { t in
            // The whole point of persistence. Two separate store instances over one
            // file, with the first closed before the second opens.
            let url = temporaryStoreURL()
            defer { removeStore(at: url) }

            let sessions = [
                sampleSession(daysAgo: 9, reps: 8, weightKg: 95),
                sampleSession(daysAgo: 2, reps: 10, weightKg: 100),
            ]
            let profile = UserProfile(
                goal: .strength, experience: .advanced, units: .imperial,
                sessionMinutes: 75, daysPerWeek: 5, bodyweightKg: 81,
                priorityMuscles: [.sideDelts], recoveryScale: 1.4,
                lifestyleEntries: [LifestyleEntry(day: storeEpoch, habits: [.lateMeal: false])]
            )
            let recovery = RecoveryProfile(
                muscleHalfLifeHours: [.quads: 42], systemicHalfLifeHours: 30, scale: 1.4
            )

            do {
                let store = try SQLiteWorkoutStore(url: url)
                try waitFor { try await store.save(sessions: sessions) }
                try waitFor { try await store.save(profile: profile) }
                try waitFor { try await store.save(recovery: recovery) }
                try waitFor { await store.close() }
            }

            let reopened = try SQLiteWorkoutStore(url: url)
            let loaded = try waitFor { try await reopened.loadSessions() }
            t.expectEqual(loaded.count, 2, "both sessions came back")
            // Oldest first, as documented.
            t.expect(
                (loaded.first?.startedAt ?? .distantFuture)
                    < (loaded.last?.startedAt ?? .distantPast),
                "sessions are ordered oldest first"
            )
            t.expectEqual(loaded.first?.id, sessions[0].id, "the older one leads")

            guard let restoredProfile = try waitFor({ try await reopened.loadProfile() }) else {
                t.fail("profile did not survive")
                return
            }
            t.expectEqual(restoredProfile.goal, .strength, "goal survived")
            t.expectEqual(restoredProfile.experience, .advanced, "experience survived")
            t.expectEqual(restoredProfile.units, .imperial, "units survived")
            t.expectEqual(restoredProfile.lifestyleEntries, profile.lifestyleEntries, "journal survived")
            t.expectClose(restoredProfile.bodyweightKg ?? -1, 81, "bodyweight survived")
            t.expectClose(restoredProfile.recoveryScale, 1.4, "recovery scale survived")
            t.expect(
                restoredProfile.priorityMuscles.contains(.sideDelts),
                "priority muscles survived"
            )

            guard let restoredRecovery = try waitFor({
                try await reopened.loadRecoveryProfile()
            }) else {
                t.fail("recovery profile did not survive")
                return
            }
            t.expectClose(restoredRecovery.scale, 1.4, "scale survived")
            t.expectClose(
                restoredRecovery.muscleHalfLifeHours[.quads] ?? -1, 42,
                "per-muscle override survived"
            )
            try waitFor { await reopened.close() }
        },

        TestCase("every field of a session survives the trip") { t in
            let url = temporaryStoreURL()
            defer { removeStore(at: url) }
            let store = try SQLiteWorkoutStore(url: url)
            defer { try? waitFor { await store.close() } }

            let original = sampleSession(daysAgo: 1, reps: 6, weightKg: 82.5, rpe: 8.5)
            try waitFor { try await store.save(session: original) }
            guard let back = try waitFor({ try await store.loadSessions() }).first else {
                t.fail("nothing came back")
                return
            }

            t.expectEqual(back.id, original.id, "id")
            t.expectEqual(back.title, original.title, "title")
            t.expectClose(back.sessionRPE ?? -1, 8.5, "session RPE")
            t.expectClose(back.bodyweightKg ?? -1, 78, "bodyweight")
            t.expectEqual(back.origin, original.origin, "origin")
            // Dates go through ISO-8601, so sub-second precision is not preserved;
            // a second of tolerance is the honest assertion.
            t.expect(
                abs(back.startedAt.timeIntervalSince(original.startedAt)) < 1,
                "started at survived"
            )
            t.expect(back.endedAt != nil, "ended at survived")

            guard let entry = back.entries.first else {
                t.fail("entry lost")
                return
            }
            t.expectEqual(entry.exerciseID, "barbell-bench-press", "exercise slug")
            t.expectEqual(entry.sets.count, 2, "set count")
            // The warmup must still be a warmup — if kind were lost it would start
            // counting toward volume.
            t.expectEqual(entry.sets.first?.kind, .warmup, "warmup stayed a warmup")
            t.expectEqual(entry.sets.last?.kind, .working, "working stayed working")
            t.expectClose(entry.sets.last?.weightKg ?? -1, 82.5, "the half kilo survived")
            t.expectClose(entry.sets.last?.rir ?? -1, 2, "RIR survived")
            t.expectEqual(back.completedSetCount, 2, "both sets still count as completed")
        },

        TestCase("saving the same session twice updates rather than duplicates") { t in
            let url = temporaryStoreURL()
            defer { removeStore(at: url) }
            let store = try SQLiteWorkoutStore(url: url)
            defer { try? waitFor { await store.close() } }

            var session = sampleSession(daysAgo: 1)
            // Bound to a `let` before each save: a `var` cannot be captured by the
            // `@Sendable` closure that carries it across to the actor.
            let firstWrite = session
            try waitFor { try await store.save(session: firstWrite) }

            // Logging another set mid-workout means saving the same session again.
            session.entries[0].sets.append(
                SetRecord(kind: .working, reps: 7, weightKg: 100, rir: 1,
                          isCompleted: true, completedAt: storeEpoch)
            )
            session.sessionRPE = 9
            let secondWrite = session
            try waitFor { try await store.save(session: secondWrite) }

            let loaded = try waitFor { try await store.loadSessions() }
            t.expectEqual(loaded.count, 1, "still one session, not two")
            t.expectEqual(loaded.first?.entries.first?.sets.count, 3, "the new set is there")
            t.expectClose(loaded.first?.sessionRPE ?? -1, 9, "and the updated RPE")
        },

        TestCase("deleting removes one session and leaves the rest") { t in
            let url = temporaryStoreURL()
            defer { removeStore(at: url) }
            let store = try SQLiteWorkoutStore(url: url)
            defer { try? waitFor { await store.close() } }

            let keep = sampleSession(daysAgo: 5)
            let drop = sampleSession(daysAgo: 3)
            try waitFor { try await store.save(sessions: [keep, drop]) }
            t.expectEqual(try waitFor { try await store.sessionCount() }, 2, "two saved")

            try waitFor { try await store.deleteSession(id: drop.id) }
            let left = try waitFor { try await store.loadSessions() }
            t.expectEqual(left.count, 1, "one left")
            t.expectEqual(left.first?.id, keep.id, "and it is the right one")

            // Deleting something absent is not an error — it is already true.
            try waitFor { try await store.deleteSession(id: UUID()) }
            t.expectEqual(try waitFor { try await store.sessionCount() }, 1, "still one")
        },

        TestCase("date-range queries are resolved in SQL") { t in
            let url = temporaryStoreURL()
            defer { removeStore(at: url) }
            let store = try SQLiteWorkoutStore(url: url)
            defer { try? waitFor { await store.close() } }

            try waitFor {
                try await store.save(sessions: [
                    sampleSession(daysAgo: 30),
                    sampleSession(daysAgo: 5),
                    sampleSession(daysAgo: 1),
                ])
            }

            let week = try waitFor {
                try await store.loadSessions(
                    from: storeEpoch.addingTimeInterval(-7 * 24 * 3600),
                    to: storeEpoch
                )
            }
            t.expectEqual(week.count, 2, "only the two inside the window")

            let none = try waitFor {
                try await store.loadSessions(
                    from: storeEpoch.addingTimeInterval(-100 * 24 * 3600),
                    to: storeEpoch.addingTimeInterval(-60 * 24 * 3600)
                )
            }
            t.expect(none.isEmpty, "an empty window returns nothing, not everything")
        },

        TestCase("deleting everything really does") { t in
            let url = temporaryStoreURL()
            defer { removeStore(at: url) }
            let store = try SQLiteWorkoutStore(url: url)

            try waitFor { try await store.save(sessions: [sampleSession(daysAgo: 2)]) }
            try waitFor { try await store.save(profile: UserProfile()) }
            try waitFor { try await store.save(recovery: .default) }

            try waitFor { try await store.deleteEverything() }
            t.expectEqual(try waitFor { try await store.sessionCount() }, 0, "no sessions")
            t.expect(
                try waitFor { try await store.loadProfile() } == nil, "no profile"
            )
            t.expect(
                try waitFor { try await store.loadRecoveryProfile() } == nil, "no recovery profile"
            )

            // And it survives a reopen — the delete was committed, not just in memory.
            try waitFor { await store.close() }
            let reopened = try SQLiteWorkoutStore(url: url)
            t.expectEqual(
                try waitFor { try await reopened.sessionCount() }, 0,
                "still empty after reopening"
            )
            try waitFor { await reopened.close() }
        },

        TestCase("deleting everything leaves no recoverable residue on disk") { t in
            // Not a paraphrase of the previous test. `DELETE` unlinks rows but leaves
            // them in free pages: measured on a real database, 34 of 36 training
            // records were still recoverable with `strings` while the app reported zero
            // rows. So this reads the raw bytes rather than trusting the row count —
            // asserting `count == 0` is exactly the check that missed it.
            let url = temporaryStoreURL()
            defer { removeStore(at: url) }
            let store = try SQLiteWorkoutStore(url: url)

            // A weight distinctive enough that finding it in the file is unambiguous.
            let marker = "83.5"
            let sessions = (0..<12).map { index in
                sampleSession(daysAgo: Double(index), weightKg: 83.5)
            }
            try waitFor { try await store.save(sessions: sessions) }

            func residueCount() -> Int {
                var found = 0
                for suffix in ["", "-wal", "-shm"] {
                    let path = url.path + suffix
                    guard let data = FileManager.default.contents(atPath: path),
                          let text = String(data: data, encoding: .isoLatin1)
                    else { continue }
                    found += text.components(separatedBy: marker).count - 1
                }
                return found
            }

            let before = residueCount()
            t.expectGreater(before, 0, "the marker should be on disk before deleting")

            try waitFor { try await store.deleteEverything() }
            t.expectEqual(try waitFor { try await store.sessionCount() }, 0, "rows are gone")

            let after = residueCount()
            t.expectEqual(
                after, 0,
                "\(after) plaintext copies of \(marker) survived deleteEverything() — "
                    + "the checkpoint and VACUUM are not reclaiming free pages"
            )
            t.note("residue: \(before) occurrences before, \(after) after")
            try waitFor { await store.close() }
        },

        TestCase("deleting or editing one workout leaves no copy of it on disk") { t in
            // The single-workout version of the test above. A big session — dozens of
            // sets, so its payload spills onto overflow pages — carries a marker no
            // other session has. Without `secure_delete=ON` (off by default, `FAST` in
            // some builds) those pages were only unlinked, and the workout stayed readable in the file.
            let url = temporaryStoreURL()
            defer { removeStore(at: url) }
            let store = try SQLiteWorkoutStore(url: url)

            func bigSession(daysAgo: Double, note: String) -> WorkoutSession {
                let start = storeEpoch.addingTimeInterval(-daysAgo * 24 * 3600)
                return WorkoutSession(
                    startedAt: start,
                    endedAt: start.addingTimeInterval(3600),
                    title: "Session",
                    entries: (0..<8).map { index in
                        ExerciseEntry(
                            exerciseID: "barbell-bench-press",
                            order: index,
                            sets: (0..<6).map { _ in
                                SetRecord(
                                    kind: .working, reps: 8, weightKg: 80, rir: 2,
                                    isCompleted: true, completedAt: start, notes: note
                                )
                            }
                        )
                    },
                    bodyweightKg: 78
                )
            }

            let marker = "residue-probe-7Q4"
            let doomed = bigSession(daysAgo: 3, note: marker)
            let edited = bigSession(daysAgo: 5, note: marker)
            let others = (6..<14).map { bigSession(daysAgo: Double($0), note: "ordinary") }
            try waitFor { try await store.save(sessions: others + [doomed, edited]) }
            // As the app does on the way to the background.
            try waitFor { try await store.flush() }

            func residueCount() -> Int {
                var found = 0
                for suffix in ["", "-wal", "-shm"] {
                    guard let data = FileManager.default.contents(atPath: url.path + suffix),
                          let text = String(data: data, encoding: .isoLatin1)
                    else { continue }
                    found += text.components(separatedBy: marker).count - 1
                }
                return found
            }
            t.expectGreater(residueCount(), 0, "the marker is on disk to begin with")

            try waitFor { try await store.deleteSession(id: doomed.id) }
            var rewritten = edited
            for entry in rewritten.entries.indices {
                for set in rewritten.entries[entry].sets.indices {
                    rewritten.entries[entry].sets[set].notes = nil
                }
            }
            let saved = rewritten
            try waitFor { try await store.save(session: saved) }
            try waitFor { try await store.flush() }

            t.expectEqual(
                try waitFor { try await store.sessionCount() }, others.count + 1,
                "one workout deleted, one kept"
            )
            let after = residueCount()
            t.expectEqual(
                after, 0,
                "\(after) copies of a deleted or edited-away workout are still on disk"
            )
            try waitFor { await store.close() }
        },

        TestCase("a batch that repeats a saved session updates it") { t in
            let url = temporaryStoreURL()
            defer { removeStore(at: url) }
            let store = try SQLiteWorkoutStore(url: url)

            let first = sampleSession(daysAgo: 2)
            try waitFor { try await store.save(sessions: [first]) }
            try waitFor { try await store.save(sessions: [sampleSession(daysAgo: 1), first]) }
            t.expectEqual(
                try waitFor { try await store.sessionCount() }, 2,
                "a batch that repeats a saved session updates it rather than failing"
            )
            try waitFor { await store.close() }
        },

        // MARK: - Templates

        TestCase("templates round-trip and survive a reopen") { t in
            let url = temporaryStoreURL()
            defer { removeStore(at: url) }

            let template = WorkoutTemplate(
                name: "Push day",
                items: [
                    TemplateItem(exerciseID: "barbell-bench-press", order: 0, sets: 4, reps: 6),
                    TemplateItem(exerciseID: "dumbbell-shoulder-press", order: 1, sets: 3, reps: 10),
                ],
                createdAt: storeEpoch
            )

            do {
                let store = try SQLiteWorkoutStore(url: url)
                try waitFor { try await store.save(template: template) }
                try waitFor { await store.close() }
            }

            let reopened = try SQLiteWorkoutStore(url: url)
            defer { try? waitFor { await reopened.close() } }
            let loaded = try waitFor { try await reopened.loadTemplates() }

            t.expectEqual(loaded.count, 1, "the template came back")
            guard let back = loaded.first else { return }
            t.expectEqual(back.id, template.id, "same id")
            t.expectEqual(back.name, "Push day", "name survived")
            t.expectEqual(back.items.count, 2, "both items survived")
            t.expectEqual(back.items.first?.sets, 4, "set count survived")
            t.expectEqual(back.items.first?.reps, 6, "rep target survived")
            t.expectEqual(back.exerciseIDs, ["barbell-bench-press", "dumbbell-shoulder-press"],
                          "order preserved")
        },

        TestCase("saving a template twice updates rather than duplicating") { t in
            let url = temporaryStoreURL()
            defer { removeStore(at: url) }
            let store = try SQLiteWorkoutStore(url: url)
            defer { try? waitFor { await store.close() } }

            var template = WorkoutTemplate(
                name: "Leg day",
                items: [TemplateItem(exerciseID: "barbell-back-squat", order: 0)],
                createdAt: storeEpoch
            )
            // Bound to a `let` first: a `var` cannot cross into the `@Sendable` closure.
            let original = template
            try waitFor { try await store.save(template: original) }

            template.name = "Leg day (heavy)"
            let renamed = template
            try waitFor { try await store.save(template: renamed) }

            let loaded = try waitFor { try await store.loadTemplates() }
            t.expectEqual(loaded.count, 1, "still one template, not two")
            t.expectEqual(loaded.first?.name, "Leg day (heavy)", "the rename applied")

            try waitFor { try await store.deleteTemplate(id: renamed.id) }
            t.expect(
                try waitFor { try await store.loadTemplates() }.isEmpty, "and it deletes"
            )
        },

        TestCase("deleting everything removes templates too") { t in
            let url = temporaryStoreURL()
            defer { removeStore(at: url) }
            let store = try SQLiteWorkoutStore(url: url)
            defer { try? waitFor { await store.close() } }

            try waitFor {
                try await store.save(template: WorkoutTemplate(
                    name: "Anything",
                    items: [TemplateItem(exerciseID: "barbell-back-squat", order: 0)],
                    createdAt: storeEpoch
                ))
            }
            try waitFor { try await store.deleteEverything() }
            t.expect(
                try waitFor { try await store.loadTemplates() }.isEmpty,
                "templates are part of \"delete everything\""
            )
        },

        TestCase("a migration snapshot opens as the store it was taken from") { t in
            let url = temporaryStoreURL()
            defer { removeStore(at: url) }
            let snapshotURL = SQLiteWorkoutStore.migrationSnapshotURL(forDatabaseAt: url)

            let sessions = [
                sampleSession(daysAgo: 9, reps: 8, weightKg: 95),
                sampleSession(daysAgo: 2, reps: 10, weightKg: 100),
            ]
            do {
                let store = try SQLiteWorkoutStore(url: url)
                // Creating a store is a migration from version 0, which has nothing
                // worth copying.
                t.expect(
                    !FileManager.default.fileExists(atPath: snapshotURL.path),
                    "a brand-new store takes no snapshot"
                )
                try waitFor { try await store.save(sessions: sessions) }
                let written = try waitFor { try await store.writeMigrationSnapshot() }
                t.expectEqual(written, snapshotURL, "written where it is documented to be")
                // A later write must not reach the copy.
                try waitFor { try await store.save(session: sampleSession(daysAgo: 1)) }
                // A second snapshot replaces the first rather than failing on it.
                try waitFor { try await store.writeMigrationSnapshot() }
                try waitFor { try await store.deleteSession(id: sessions[0].id) }
                try waitFor { await store.close() }
            }

            let copy = try SQLiteWorkoutStore(url: snapshotURL)
            defer { try? waitFor { await copy.close() } }
            let loaded = try waitFor { try await copy.loadSessions() }
            t.expectEqual(loaded.count, 3, "the copy has every session up to the snapshot")
            t.expect(
                loaded.contains { $0.id == sessions[0].id },
                "and keeps one deleted after it"
            )
        },

        TestCase("deleting everything removes the migration snapshot") { t in
            let url = temporaryStoreURL()
            defer { removeStore(at: url) }
            let store = try SQLiteWorkoutStore(url: url)
            defer { try? waitFor { await store.close() } }

            try waitFor { try await store.save(session: sampleSession(daysAgo: 2)) }
            let snapshot = try waitFor { try await store.writeMigrationSnapshot() }
            t.expect(FileManager.default.fileExists(atPath: snapshot.path), "snapshot written")
            try waitFor { try await store.deleteEverything() }
            t.expect(
                !FileManager.default.fileExists(atPath: snapshot.path),
                "a full copy of the history must not outlive \"delete everything\""
            )
        },

        TestCase("an empty store reads as empty, not as an error") { t in
            let url = temporaryStoreURL()
            defer { removeStore(at: url) }
            let store = try SQLiteWorkoutStore(url: url)
            defer { try? waitFor { await store.close() } }

            t.expect(try waitFor { try await store.loadSessions() }.isEmpty, "no sessions")
            t.expect(try waitFor { try await store.loadProfile() } == nil, "no profile yet")
            t.expect(
                try waitFor { try await store.loadRecoveryProfile() } == nil,
                "no recovery profile yet"
            )
        },

        TestCase("a closed store refuses work instead of crashing") { t in
            let url = temporaryStoreURL()
            defer { removeStore(at: url) }
            let store = try SQLiteWorkoutStore(url: url)
            try waitFor { await store.close() }

            var threw = false
            do {
                _ = try waitFor { try await store.loadSessions() }
            } catch {
                threw = true
            }
            t.expect(threw, "using a closed store throws")

            // Closing twice must be safe — otherwise deinit after an explicit close
            // would double-free the handle.
            try waitFor { await store.close() }
            t.expect(true, "closing twice is safe")
        },

        TestCase("the engine runs off restored data identically") { t in
            // The real check: persistence is only correct if the engine cannot tell
            // the difference between fresh and reloaded sessions.
            let url = temporaryStoreURL()
            defer { removeStore(at: url) }
            let store = try SQLiteWorkoutStore(url: url)
            defer { try? waitFor { await store.close() } }

            let catalog = ExerciseCatalog.bundled
            let original = [
                sampleSession(daysAgo: 6, reps: 8, weightKg: 95),
                sampleSession(daysAgo: 2, reps: 12, weightKg: 100),
            ]
            try waitFor { try await store.save(sessions: original) }
            let restored = try waitFor { try await store.loadSessions() }

            let before = FatigueModel.state(
                at: storeEpoch, sessions: original, catalog: catalog
            )
            let after = FatigueModel.state(
                at: storeEpoch, sessions: restored, catalog: catalog
            )
            t.expectClose(after.systemic, before.systemic, tolerance: 1e-6, "systemic fatigue")
            t.expectClose(
                after.fatigue(for: .chest), before.fatigue(for: .chest),
                tolerance: 1e-6, "chest fatigue"
            )

            let volumeBefore = VolumeAccounting.trailingWeek(
                sessions: original, catalog: catalog, endingAt: storeEpoch
            )
            let volumeAfter = VolumeAccounting.trailingWeek(
                sessions: restored, catalog: catalog, endingAt: storeEpoch
            )
            t.expectClose(
                volumeAfter[.chest] ?? -1, volumeBefore[.chest] ?? -2,
                tolerance: 1e-6, "weekly chest volume"
            )

            guard let bench = catalog.exercise(id: "barbell-bench-press") else {
                t.fail("catalog is missing the bench press")
                return
            }
            let profile = UserProfile()
            let prescriptionBefore = ProgressionEngine.prescribe(
                exercise: bench, history: original, profile: profile,
                catalog: catalog, asOf: storeEpoch
            )
            let prescriptionAfter = ProgressionEngine.prescribe(
                exercise: bench, history: restored, profile: profile,
                catalog: catalog, asOf: storeEpoch
            )
            t.expectEqual(prescriptionAfter.reason, prescriptionBefore.reason, "same reason")
            t.expectEqual(prescriptionAfter.reps, prescriptionBefore.reps, "same reps")
            t.expectClose(
                prescriptionAfter.weightKg ?? -1, prescriptionBefore.weightKg ?? -2,
                tolerance: 1e-9, "same load"
            )
            t.note("prescription after reload: \(prescriptionAfter.summary())")
        },

        // MARK: - The workout in progress

        TestCase("a draft round-trips through its file") { t in
            let url = temporaryStoreURL().deletingLastPathComponent()
                .appendingPathComponent("in-progress.json")
            defer { removeStore(at: url) }
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true
            )
            let store = FileWorkoutDraftStore(url: url)

            var session = sampleSession(daysAgo: 0)
            session.endedAt = nil
            let draft = WorkoutDraft(
                session: session,
                pastWorkoutMinutes: 45,
                missingGear: [.flatBench, .barbell],
                swappedOut: ["dumbbell-bench-press"],
                rest: RestPeriod(endsAt: storeEpoch.addingTimeInterval(90), seconds: 120, note: "Longer"),
                savedAt: storeEpoch
            )
            t.expectEqual(try waitFor { try await store.load() }, nil, "nothing before the first save")
            try waitFor { try await store.save(draft) }
            let restored = try waitFor { try await store.load() }
            t.expectEqual(restored, draft, "the same draft comes back")
            t.expectEqual(restored?.session.entries.count, 1, "with its sets")

            let text = String(decoding: try Data(contentsOf: url), as: UTF8.self)
            t.expect(text.contains("\"missingGear\" : [\n    \"barbell\",\n    \"flat_bench\"\n  ]"), "gear is sorted: \(text)")
            t.expect(text.contains("2025-06-15T"), "dates are ISO-8601")

            try waitFor { try await store.clear() }
            t.expectEqual(try waitFor { try await store.load() }, nil, "nothing after clearing")
            t.expect(!FileManager.default.fileExists(atPath: url.path), "the file is gone")
            try waitFor { try await store.clear() }
        },

        TestCase("a draft that cannot be read throws rather than loading half of it") { t in
            let url = temporaryStoreURL().deletingLastPathComponent()
                .appendingPathComponent("in-progress.json")
            defer { removeStore(at: url) }
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true
            )
            try Data("{\"session\": 12}".utf8).write(to: url)
            let store = FileWorkoutDraftStore(url: url)
            do {
                _ = try waitFor { try await store.load() }
                t.fail("a broken draft loaded")
            } catch {
                t.note("refused: \(error)")
            }
        },

        TestCase("a draft decodes leniently and skips gear it does not know") { t in
            let json = """
            {"session": {"id": "6F3C0B9E-3C0E-4F6B-9A2B-1A2B3C4D5E6F",
                         "startedAt": "2025-06-15T10:00:00Z", "title": "T", "entries": []},
             "missingGear": ["flat_bench", "hoverboard"]}
            """
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            let draft = try decoder.decode(WorkoutDraft.self, from: Data(json.utf8))
            t.expectEqual(draft.missingGear, [.flatBench], "known gear kept, unknown skipped")
            t.expectEqual(draft.swappedOut, [], "missing keys default")
            t.expectEqual(draft.rest, nil, "no rest")
            t.expectEqual(draft.savedAt, .distantPast, "no saved-at")
        },

        TestCase("the in-memory draft store behaves like the file") { t in
            let store = InMemoryWorkoutDraftStore()
            t.expectEqual(try waitFor { try await store.load() }, nil, "empty")
            let draft = WorkoutDraft(session: sampleSession(daysAgo: 0), savedAt: storeEpoch)
            try waitFor { try await store.save(draft) }
            let saved = try waitFor { try await store.load() }
            t.expectEqual(saved, draft, "saved")
            try waitFor { try await store.clear() }
            t.expectEqual(try waitFor { try await store.load() }, nil, "cleared")
        },

        // MARK: - Coming back to a draft

        TestCase("a draft comes back however long it was left, and asks after a long break") { t in
            var session = sampleSession(daysAgo: 0)
            session.endedAt = nil
            let draft = WorkoutDraft(session: session, savedAt: storeEpoch)

            let soon = draft.restored(history: [], now: storeEpoch.addingTimeInterval(3600))
            t.expectEqual(soon?.session, session, "an hour later it is all there")
            t.expectEqual(soon?.leftAt, nil, "and nothing is asked")

            let backwards = draft.restored(history: [], now: storeEpoch.addingTimeInterval(-86_400))
            t.expectEqual(backwards?.leftAt, nil, "a clock gone backwards counts as no time")

            let weekLater = storeEpoch.addingTimeInterval(7 * 86_400)
            let late = draft.restored(history: [], now: weekLater)
            t.expectEqual(late?.session, session, "a week later every set is still there")
            t.expectEqual(late?.leftAt, storeEpoch, "and it asks, from when it was left")

            // Asked once and saved: the question keeps its first time.
            var asked = draft
            asked.leftAt = storeEpoch
            asked.savedAt = weekLater
            let again = asked.restored(history: [], now: weekLater.addingTimeInterval(60))
            t.expectEqual(again?.leftAt, storeEpoch, "still asking after another relaunch")
        },

        TestCase("a draft already in history is not put back") { t in
            let session = sampleSession(daysAgo: 0)
            let draft = WorkoutDraft(session: session, savedAt: storeEpoch)
            let restored = draft.restored(history: [session], now: storeEpoch)
            t.expectEqual(restored, nil, "finished once is enough")
        },

        TestCase("a rest comes back only while it runs and its exercise is there") { t in
            var session = sampleSession(daysAgo: 0)
            session.endedAt = nil
            let entryID = session.entries[0].id
            let running = RestPeriod(
                endsAt: storeEpoch.addingTimeInterval(90), seconds: 120, entryID: entryID
            )
            let draft = WorkoutDraft(session: session, rest: running, savedAt: storeEpoch)

            let still = draft.restored(history: [], now: storeEpoch.addingTimeInterval(30))
            t.expectEqual(still?.rest, running, "still counting")
            let over = draft.restored(history: [], now: storeEpoch.addingTimeInterval(120))
            t.expectEqual(over?.rest, nil, "ran out while the app was away")

            var orphan = draft
            orphan.rest?.entryID = UUID()
            let gone = orphan.restored(history: [], now: storeEpoch.addingTimeInterval(30))
            t.expectEqual(gone?.rest, nil, "its exercise is gone")

            var older = draft
            older.rest?.entryID = nil
            let untied = older.restored(history: [], now: storeEpoch.addingTimeInterval(30))
            t.expect(untied?.rest != nil, "a rest from before rests had an exercise is kept")
        },

        TestCase("a draft left long ago ends at its last set, not when it was found") { t in
            var session = sampleSession(daysAgo: 0)
            session.endedAt = nil
            let lastSet = storeEpoch.addingTimeInterval(300)
            let draft = WorkoutDraft(
                session: session, leftAt: storeEpoch.addingTimeInterval(900),
                savedAt: storeEpoch.addingTimeInterval(86_400)
            )
            t.expectEqual(draft.endedAt, lastSet, "the last logged set")

            var nothingLogged = session
            for index in nothingLogged.entries[0].sets.indices {
                nothingLogged.entries[0].sets[index].isCompleted = false
                nothingLogged.entries[0].sets[index].completedAt = nil
            }
            let untouched = WorkoutDraft(
                session: nothingLogged, leftAt: storeEpoch.addingTimeInterval(900),
                savedAt: storeEpoch.addingTimeInterval(86_400)
            )
            t.expectEqual(untouched.endedAt, storeEpoch.addingTimeInterval(900), "when it was left")

            let past = WorkoutDraft(session: session, pastWorkoutMinutes: 50, savedAt: storeEpoch)
            t.expectEqual(past.endedAt, storeEpoch.addingTimeInterval(3000), "a past workout keeps its length")
        },

        TestCase("finishing keeps only the sets done") { t in
            var session = sampleSession(daysAgo: 0)
            session.entries[0].sets.append(SetRecord(kind: .working, reps: 8, weightKg: 100, rir: 2))
            session.entries.append(ExerciseEntry(
                exerciseID: "barbell-row", order: 1,
                sets: [SetRecord(kind: .working, reps: 8, weightKg: 60, rir: 2)]
            ))
            let end = storeEpoch.addingTimeInterval(1800)
            let finished = session.finished(at: end, sessionRPE: 8)
            t.expectEqual(finished.endedAt, end, "ends when asked")
            t.expectEqual(finished.sessionRPE, 8, "with its rating")
            t.expectEqual(finished.entries.count, 1, "an exercise with nothing done is dropped")
            t.expectEqual(finished.entries[0].sets.count, 2, "only the sets done")
        },

        TestCase("a saved finish replaces rather than adds, so a retry is never doubled") { t in
            let store = InMemoryWorkoutStore()
            let session = sampleSession(daysAgo: 0)
            try waitFor { await store.setFailure(.operationFailed("disk full")) }
            var threw = false
            do { try waitFor { try await store.save(session: session) } } catch { threw = true }
            t.expect(threw, "the first try fails")
            try waitFor { await store.setFailure(nil) }
            try waitFor { try await store.save(session: session) }
            try waitFor { try await store.save(session: session) }
            let loaded = try waitFor { try await store.loadSessions() }
            t.expectEqual(loaded.count, 1, "two retries, one workout")
        },

        TestCase("a rest keeps its exercise through the draft file") { t in
            let entryID = UUID()
            let rest = RestPeriod(endsAt: storeEpoch, seconds: 90, entryID: entryID)
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            let back = try decoder.decode(RestPeriod.self, from: try encoder.encode(rest))
            t.expectEqual(back, rest, "round trip")
            let older = try decoder.decode(
                RestPeriod.self, from: Data(#"{"endsAt": "2025-06-15T10:00:00Z", "seconds": 90}"#.utf8)
            )
            t.expectEqual(older.entryID, nil, "a rest saved before it had an exercise still reads")
        },
    ]
)
