import Foundation

/// Why an import was refused.
public enum ArchiveError: Error, Sendable, CustomStringConvertible {
    /// Written by a newer version of the app than this one.
    case unsupportedSchema(found: Int, supported: Int)
    /// Larger than the cap, refused before decoding.
    case tooLarge(bytes: Int, limit: Int)
    /// More sessions than the cap.
    case tooManySessions(count: Int, limit: Int)
    /// Not a BodVod archive, or structurally broken.
    case malformed(String)

    public var description: String {
        switch self {
        case let .unsupportedSchema(found, supported):
            "This file is schema v\(found); this version understands v\(supported). "
                + "Update the app rather than risk misreading your history."
        case let .tooLarge(bytes, limit):
            "That file is \(bytes / 1_000_000) MB; the limit is \(limit / 1_000_000) MB."
        case let .tooManySessions(count, limit):
            "That file holds \(count) sessions; the limit is \(limit)."
        case let .malformed(detail):
            "That does not look like a BodVod export: \(detail)"
        }
    }
}

/// Everything needed to move your training history to another device, or to get it
/// back after reinstalling.
///
/// **Plain, readable JSON, unencrypted by design.** Data ownership means being able to
/// open your own file without this app — a backup you cannot read without the thing
/// that wrote it is the app's data, not yours. Protecting the file in transit is the
/// job of wherever you put it (AirDrop, iCloud Drive, a USB stick), not of a format
/// that would lock you out of your own log.
///
/// The encrypted `.bodvod` backup in `BodVodSecurity` is this same file, sealed with
/// AES-GCM under a key kept on the device. Opening one yields exactly this JSON, which
/// then goes through the same validation as a plain import.
public struct ExportArchive: Codable, Sendable {
    /// Matches ``BodVod/schemaVersion`` at the time of export.
    public let schemaVersion: Int
    public let exportedAt: Date
    public private(set) var profile: UserProfile
    public let recovery: RecoveryProfile
    /// Oldest first.
    public let sessions: [WorkoutSession]
    /// Only exercises the user created. Catalog entries are referenced by slug and
    /// never inlined, so improving a catalog entry retroactively improves imported
    /// history too.
    public let customExercises: [Exercise]

    // MARK: Limits
    //
    // Checked before allocation, so a crafted file cannot exhaust memory. A real
    // history of ten years at five sessions a week is roughly 2,600 sessions and a
    // few megabytes, so these are generous by two orders of magnitude and will only
    // ever be hit by something malformed or malicious.

    public static let maximumBytes = 64 * 1_000_000
    public static let maximumSessions = 50_000

    public init(
        schemaVersion: Int = BodVod.schemaVersion,
        exportedAt: Date,
        profile: UserProfile,
        recovery: RecoveryProfile,
        sessions: [WorkoutSession],
        customExercises: [Exercise] = []
    ) {
        self.schemaVersion = schemaVersion
        self.exportedAt = exportedAt
        self.profile = profile
        self.recovery = recovery
        // Deterministic ordering, so two exports of unchanged data are byte-identical
        // and therefore diffable.
        self.sessions = sessions.sorted { $0.startedAt < $1.startedAt }
        self.customExercises = customExercises.sorted { $0.id < $1.id }
    }

    /// Personal records are deliberately **absent**.
    ///
    /// They are derived from the sessions by ``RecordDetector`` rather than stored, so
    /// exporting them would ship a second copy of something already in the file — and
    /// a copy that can disagree with the log it came from. Recomputing on import is
    /// both cheaper and impossible to get wrong. (`docs/DATA-FORMAT.md` originally
    /// listed a `personalRecords` key for this reason; it does not exist.)
    public var sessionCount: Int { sessions.count }

    /// The journal is history even though it lives on the profile. Replace
    /// matching days and retain local days missing from the file, including
    /// every day when restoring a backup from before the journal was added.
    public func mergingLifestyle(from current: UserProfile) -> Self {
        var merged = self
        merged.profile.lifestyleEntries =
            (current.lifestyleEntries + profile.lifestyleEntries).normalizedJournal()
        return merged
    }
}

/// Reading and writing transfer files.
public enum DataTransfer {
    /// Suggested filename, dated so successive exports do not overwrite each other.
    public static func suggestedFileName(for date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        return "bodvod-\(formatter.string(from: date)).json"
    }

    static func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        // Sorted keys and pretty printing: this file is meant to be opened and read,
        // and sorted keys are what make two exports byte-comparable.
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }

    static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }

    // MARK: Export

    public static func export(
        profile: UserProfile,
        recovery: RecoveryProfile,
        sessions: [WorkoutSession],
        customExercises: [Exercise] = [],
        exportedAt: Date
    ) throws -> Data {
        let archive = ExportArchive(
            exportedAt: exportedAt,
            profile: profile,
            recovery: recovery,
            sessions: sessions,
            customExercises: customExercises
        )
        return try encoder().encode(archive)
    }

    // MARK: Import

    /// Validate and decode a transfer file.
    ///
    /// Order matters and follows `docs/SECURITY.md`: **size first, then schema
    /// version, then structure.** Refusing on size before decoding is what stops a
    /// crafted file exhausting memory, and refusing a newer schema outright is what
    /// stops a partial read — a half-imported history is worse than a failed import,
    /// because you will not notice until the numbers have been wrong for months.
    ///
    /// Nothing is written anywhere by this function. Validation completes before the
    /// caller has anything it could persist.
    public static func archive(from data: Data) throws -> ExportArchive {
        guard data.count <= ExportArchive.maximumBytes else {
            throw ArchiveError.tooLarge(
                bytes: data.count, limit: ExportArchive.maximumBytes
            )
        }

        // Read the version alone first, so a newer file is refused before the full
        // decode gets a chance to misinterpret fields it does not understand.
        struct VersionProbe: Decodable {
            let schemaVersion: Int
        }
        let probe: VersionProbe
        do {
            probe = try decoder().decode(VersionProbe.self, from: data)
        } catch {
            throw ArchiveError.malformed("no schemaVersion field")
        }
        guard probe.schemaVersion <= BodVod.schemaVersion else {
            throw ArchiveError.unsupportedSchema(
                found: probe.schemaVersion, supported: BodVod.schemaVersion
            )
        }

        let archive: ExportArchive
        do {
            archive = try decoder().decode(ExportArchive.self, from: data)
        } catch {
            throw ArchiveError.malformed(String(describing: error))
        }

        guard archive.sessions.count <= ExportArchive.maximumSessions else {
            throw ArchiveError.tooManySessions(
                count: archive.sessions.count, limit: ExportArchive.maximumSessions
            )
        }

        return archive
    }

    // MARK: Merging

    /// What an import would change, computed before anything is written.
    public struct MergePlan: Sendable {
        /// Sessions in the file that this device does not have.
        public let added: [WorkoutSession]
        /// Sessions present on both, where the file's copy differs.
        public let updated: [WorkoutSession]
        /// Sessions present on both and identical.
        public let unchanged: Int
        /// Sessions on this device that the file does not mention. Never touched.
        public let untouched: Int

        public var isEmpty: Bool { added.isEmpty && updated.isEmpty }
        public var changeCount: Int { added.count + updated.count }
    }

    /// Work out what importing would do, without doing it.
    ///
    /// **Merge, never replace.** Importing on a device that already has history must
    /// not throw that history away — restoring a two-year-old backup should not delete
    /// last week. Sessions are matched by `id`, which is a UUID minted once at creation
    /// and preserved through every save, so the same workout is recognised across
    /// devices while two genuinely different workouts never collide.
    ///
    /// Returned as a plan rather than applied directly so the UI can say "this adds 34
    /// sessions and updates 2" before the user commits to it.
    public static func plan(
        importing archive: ExportArchive,
        into existing: [WorkoutSession]
    ) -> MergePlan {
        var byID: [UUID: WorkoutSession] = [:]
        for session in existing {
            byID[session.id] = session
        }

        var added: [WorkoutSession] = []
        var updated: [WorkoutSession] = []
        var unchanged = 0

        for incoming in archive.sessions {
            if let mine = byID[incoming.id] {
                if mine == incoming {
                    unchanged += 1
                } else {
                    updated.append(incoming)
                }
            } else {
                added.append(incoming)
            }
        }

        let incomingIDs = Set(archive.sessions.map(\.id))
        let untouched = existing.count { !incomingIDs.contains($0.id) }

        return MergePlan(
            added: added, updated: updated, unchanged: unchanged, untouched: untouched
        )
    }

    /// Apply a plan, returning the merged history oldest-first.
    ///
    /// The file wins on conflict, because the user chose to import it — but only for
    /// sessions the file actually contains. Anything local it does not mention survives
    /// untouched.
    public static func merged(
        importing archive: ExportArchive,
        into existing: [WorkoutSession]
    ) -> [WorkoutSession] {
        var byID: [UUID: WorkoutSession] = [:]
        for session in existing {
            byID[session.id] = session
        }
        for incoming in archive.sessions {
            byID[incoming.id] = incoming
        }
        return byID.values.sorted { $0.startedAt < $1.startedAt }
    }
}
