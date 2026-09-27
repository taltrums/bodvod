import BodVodCore
import BodVodSecurity
import BodVodStore
import CryptoKit
import Foundation

// The security layer: sealed backups, recovery keys, the database integrity check,
// Data Protection coverage, and the app-lock policy.
//
// The real Keychain is not exercised here. The data-protection keychain needs an
// entitlement this unsigned test runner does not have, so key handling is tested
// through `InMemoryBackupKeyStore`, which shares the `BackupKeyStore` contract.

private let securityEpoch = Date(timeIntervalSince1970: 1_750_000_000)

/// Bytes 0…31, and its recovery key — worked out independently in Python while the
/// encoding was designed, so this is a real known-answer test.
private let fixedKey = Data((0..<32).map { UInt8($0) })
private let fixedRecoveryKey =
    "000G4-0R40M-30E20-9185G-R38E1-W8124-GK2GA-HC5RR-34D1P-70X3R-FP638"

private func securityTempURL() -> URL {
    FileManager.default.temporaryDirectory
        .appendingPathComponent("bodvod-security-\(UUID().uuidString)")
        .appendingPathComponent("store.sqlite")
}

private func removeDirectory(of url: URL) {
    try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
}

/// Expect `body` to throw exactly `expected`.
private func expectArchiveError(
    _ t: TestContext,
    _ expected: EncryptedArchiveError,
    _ label: String,
    _ body: () throws -> Void
) {
    do {
        try body()
        t.fail("\(label): expected \(expected), but it succeeded")
    } catch let error as EncryptedArchiveError {
        t.expectEqual(error, expected, label)
    } catch {
        t.fail("\(label): expected \(expected), got \(error)")
    }
}

let securitySuite = TestSuite(
    "Security",
    [
        // MARK: - Sealed backups

        TestCase("a sealed backup round-trips and reveals nothing of what it holds") { t in
            let key = SymmetricKey(data: fixedKey)
            let plaintext = Data(#"{"sessions":["barbell-bench-press 100 kg"]}"#.utf8)
            let sealed = try EncryptedArchive.seal(plaintext, using: key)

            t.expect(sealed.prefix(8) == BodVodSecurity.archiveMagic, "starts BODVOD + v1")
            t.expect(EncryptedArchive.isArchive(sealed), "recognised as an archive")
            t.expect(!EncryptedArchive.isArchive(plaintext), "plain JSON is not an archive")
            t.expect(
                sealed.range(of: Data("bench".utf8)) == nil,
                "none of the plaintext survives into the file"
            )

            let opened = try EncryptedArchive.open(sealed, using: key)
            t.expectEqual(opened, plaintext, "opens to exactly what was sealed")

            let again = try EncryptedArchive.seal(plaintext, using: key)
            t.expect(again != sealed, "a fresh nonce every time, so no two backups match")
        },

        TestCase("a tampered, relabelled, cut-short, or wrongly keyed backup is refused") { t in
            let key = SymmetricKey(data: fixedKey)
            let sealed = try EncryptedArchive.seal(Data("history".utf8), using: key)

            var flipped = sealed
            flipped[flipped.count - 20] ^= 0x01
            expectArchiveError(t, .wrongKeyOrTampered, "one flipped bit") {
                _ = try EncryptedArchive.open(flipped, using: key)
            }

            // The header is authenticated, so it cannot be relabelled either.
            var relabelled = sealed
            relabelled[6] = 0
            expectArchiveError(t, .wrongKeyOrTampered, "version byte changed") {
                _ = try EncryptedArchive.open(relabelled, using: key)
            }

            var future = sealed
            future[6] = 2
            expectArchiveError(
                t, .unsupportedFormat(found: 2, supported: 1), "a newer format"
            ) {
                _ = try EncryptedArchive.open(future, using: key)
            }

            expectArchiveError(t, .wrongKeyOrTampered, "another key") {
                _ = try EncryptedArchive.open(sealed, using: SymmetricKey(size: .bits256))
            }
            expectArchiveError(t, .truncated, "cut short") {
                _ = try EncryptedArchive.open(Data(sealed.prefix(20)), using: key)
            }
            expectArchiveError(t, .notAnArchive, "plain JSON") {
                _ = try EncryptedArchive.open(Data("{}".utf8), using: key)
            }
        },

        // MARK: - Recovery keys

        TestCase("recovery keys survive handwriting and catch typos") { t in
            t.expectEqual(RecoveryKey.string(for: fixedKey), fixedRecoveryKey, "known answer")
            try t.expectEqual(RecoveryKey.key(from: fixedRecoveryKey), fixedKey, "reads back")

            // Lower case, spaces for hyphens, O for zero, l for one: all still read.
            let sloppy = fixedRecoveryKey.lowercased()
                .replacingOccurrences(of: "-", with: " ")
                .replacingOccurrences(of: "0", with: "o")
                .replacingOccurrences(of: "1", with: "l")
            try t.expectEqual(RecoveryKey.key(from: sloppy), fixedKey, "handwriting-tolerant")

            let groups = fixedRecoveryKey.split(separator: "-")
            t.expectEqual(groups.count, 11, "eleven groups")
            t.expect(groups.allSatisfy { $0.count == 5 }, "of five characters each")

            // Every single-character slip that changes the key fails the checksum
            // (checked exhaustively when the format was designed); here, a few.
            let typo = "Z" + fixedRecoveryKey.dropFirst()
            expectArchiveError(t, .invalidRecoveryKey, "one wrong character") {
                _ = try RecoveryKey.key(from: typo)
            }
            expectArchiveError(t, .invalidRecoveryKey, "a group missing") {
                _ = try RecoveryKey.key(from: String(fixedRecoveryKey.dropLast(6)))
            }
            expectArchiveError(t, .invalidRecoveryKey, "a letter outside the alphabet") {
                _ = try RecoveryKey.key(from: "U" + fixedRecoveryKey.dropFirst())
            }

            for _ in 0..<20 {
                let key = SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
                let text = RecoveryKey.string(for: key)
                try t.expectEqual(RecoveryKey.key(from: text), key, "random key round-trips")
            }
        },

        TestCase("a new phone opens a backup only with the recovery key, then adopts it") { t in
            let history = Data("two years of squats".utf8)

            let phone = BackupKeyManager(store: InMemoryBackupKeyStore())
            let hadKey = try phone.hasKey()
            t.expect(!hadKey, "no key before the first backup")
            let backup = try phone.seal(history)
            let hasKeyNow = try phone.hasKey()
            t.expect(hasKeyNow, "the first backup made one")
            let first = try phone.currentKey()
            let second = try phone.currentKey()
            t.expectEqual(first, second, "and it stays the same")
            let reopened = try phone.open(backup)
            t.expectEqual(reopened, history, "its own key opens its own backup")
            let recovery = try phone.recoveryKey()

            let newPhone = BackupKeyManager(store: InMemoryBackupKeyStore())
            expectArchiveError(t, .noKeyOnThisDevice, "a new phone without the key") {
                _ = try newPhone.open(backup)
            }
            let newHasKey = try newPhone.hasKey()
            t.expect(!newHasKey, "trying to open a backup never creates a key")

            let recovered = try newPhone.open(backup, recoveryKey: recovery)
            t.expectEqual(recovered, history, "the recovery key opens it")

            try newPhone.adopt(recoveryKey: recovery)
            let afterAdopt = try newPhone.open(backup)
            t.expectEqual(afterAdopt, history, "after adopting, its own key opens it")
            let sameKey = try newPhone.recoveryKey()
            t.expectEqual(sameKey, recovery, "and the written-down key stays valid")

            let otherPhone = BackupKeyManager(store: InMemoryBackupKeyStore())
            _ = try otherPhone.currentKey()
            expectArchiveError(t, .wrongKeyOrTampered, "a phone with a different key") {
                _ = try otherPhone.open(backup)
            }
            expectArchiveError(t, .notAnArchive, "plain JSON to a phone with no key") {
                _ = try newPhone.open(Data("{}".utf8))
            }
        },

        TestCase("an encrypted backup carries a whole export") { t in
            let session = WorkoutSession(
                startedAt: securityEpoch,
                endedAt: securityEpoch.addingTimeInterval(3600),
                entries: [
                    ExerciseEntry(
                        exerciseID: "barbell-bench-press",
                        order: 0,
                        sets: [
                            SetRecord(
                                kind: .working, reps: 5, weightKg: 100, rir: 2,
                                isCompleted: true, completedAt: securityEpoch
                            ),
                        ]
                    ),
                ],
                bodyweightKg: 80
            )
            let json = try DataTransfer.export(
                profile: UserProfile(), recovery: .default, sessions: [session],
                exportedAt: securityEpoch
            )

            let keys = BackupKeyManager(store: InMemoryBackupKeyStore())
            let sealed = try keys.seal(json)
            let archive = try DataTransfer.archive(from: keys.open(sealed))
            t.expectEqual(archive.sessions.map(\.id), [session.id], "the session comes back")
            t.expectEqual(
                archive.sessions.first?.entries.first?.sets.first?.weightKg, 100,
                "with its numbers"
            )
        },

        // MARK: - The database file

        TestCase("a damaged database is refused as damaged, and left untouched") { t in
            let url = securityTempURL()
            defer { removeDirectory(of: url) }
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true
            )
            let garbage = Data((0..<4096).map { UInt8(truncatingIfNeeded: $0 &* 31 &+ 7) })
            try garbage.write(to: url)

            do {
                _ = try SQLiteWorkoutStore(url: url)
                t.fail("opened a file that is not a database")
            } catch let error as StoreError {
                if case .corruptDatabase = error {
                    t.expect(true, "refused with a clear diagnostic")
                } else {
                    t.fail("expected corruptDatabase, got \(error)")
                }
            } catch {
                t.fail("expected a StoreError, got \(error)")
            }

            let after = try Data(contentsOf: url)
            t.expectEqual(after, garbage, "the file is byte-for-byte as it was")
        },

        TestCase("a healthy database passes its integrity check on every open") { t in
            let url = securityTempURL()
            defer { removeDirectory(of: url) }
            _ = try SQLiteWorkoutStore(url: url)
            _ = try SQLiteWorkoutStore(url: url)
            t.expect(FileManager.default.fileExists(atPath: url.path), "created and reopened")
        },

        TestCase("Data Protection covers the sidecars, not just the database") { t in
            let names = StoreProtection.files(
                forDatabaseAt: URL(fileURLWithPath: "/tmp/BodVod/bodvod.sqlite")
            ).map(\.lastPathComponent)
            t.expectEqual(
                names,
                ["bodvod.sqlite", "bodvod.sqlite-wal", "bodvod.sqlite-shm", "bodvod.sqlite-journal"],
                "the -wal file is where recent writes live"
            )

            let url = securityTempURL()
            defer { removeDirectory(of: url) }
            _ = try SQLiteWorkoutStore(url: url)
            let protected = try StoreProtection.apply(toDatabaseAt: url)
            if StoreProtection.isSupported {
                t.expect(protected.contains(url), "the database itself is protected")
            } else {
                t.expect(protected.isEmpty, "a documented no-op where there is no Data Protection")
            }
        },

        // MARK: - App lock

        TestCase("the app lock asks only when it should") { t in
            let now = securityEpoch
            var policy = AppLockPolicy()
            t.expect(!policy.isEnabled, "off by default")
            t.expect(
                !policy.shouldLock(backgroundedAt: now.addingTimeInterval(-3600), now: now),
                "never while off"
            )

            policy.isEnabled = true
            t.expectEqual(policy.timeout, .oneMinute, "a minute by default")
            t.expect(!policy.shouldLock(backgroundedAt: nil, now: now), "not without leaving")
            t.expect(
                !policy.shouldLock(backgroundedAt: now.addingTimeInterval(-30), now: now),
                "a quick switch to a music app does not lock"
            )
            t.expect(
                policy.shouldLock(backgroundedAt: now.addingTimeInterval(-60), now: now),
                "a minute away does"
            )
            t.expect(
                policy.shouldLock(backgroundedAt: now.addingTimeInterval(120), now: now),
                "a clock wound backwards locks rather than dodging the timeout"
            )

            policy.timeout = .immediately
            t.expect(policy.shouldLock(backgroundedAt: now, now: now), "immediately means immediately")

            let decoded = try JSONDecoder().decode(
                AppLockPolicy.self, from: JSONEncoder().encode(policy)
            )
            t.expectEqual(decoded, policy, "the setting survives being saved")
        },
    ]
)
