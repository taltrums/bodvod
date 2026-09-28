import Foundation

/// iOS Data Protection for the files that hold training history.
///
/// `completeUnlessOpen`: readable while the app holds the database open, unreadable
/// once the phone locks — so a lost or stolen locked phone does not hand over the
/// log. `.complete` was rejected because it would break any write while locked;
/// `.completeUntilFirstUserAuthentication`, the iOS default, stays readable for the
/// rest of the boot after a single unlock, which is the gap this closes.
///
/// **The sidecars are the point.** SQLite creates `-wal` and `-shm` after the main
/// file and they inherit nothing from it, and in WAL mode the `-wal` file is where
/// recent writes actually live. Protecting `bodvod.sqlite` alone protects the
/// container and not the contents. So the class is set on the directory too — new
/// files created in it inherit the directory's class — and re-applied to every file
/// that exists whenever the store flushes.
public enum StoreProtection {
    /// Suffixes of every file SQLite may create beside a database.
    public static let sidecarSuffixes = ["-wal", "-shm", "-journal"]

    /// The database file and every sidecar it may have, whether or not they exist.
    public static func files(forDatabaseAt url: URL) -> [URL] {
        [url] + sidecarSuffixes.map { URL(fileURLWithPath: url.path + $0) }
    }

    /// Whether this platform enforces Data Protection classes at all. macOS does not
    /// for an unsandboxed app, so there this is a documented no-op.
    public static var isSupported: Bool {
        #if os(iOS) || os(watchOS)
            return true
        #else
            return false
        #endif
    }

    /// Set `completeUnlessOpen` on the database's directory and on every database
    /// file that currently exists. Returns the files it protected; empty where the
    /// platform has no Data Protection.
    @discardableResult
    public static func apply(
        toDatabaseAt url: URL, fileManager: FileManager = .default
    ) throws -> [URL] {
        #if os(iOS) || os(watchOS)
            let attributes: [FileAttributeKey: Any] = [
                .protectionKey: FileProtectionType.completeUnlessOpen,
            ]
            try fileManager.setAttributes(
                attributes, ofItemAtPath: url.deletingLastPathComponent().path
            )
            var protected: [URL] = []
            for file in files(forDatabaseAt: url) where fileManager.fileExists(atPath: file.path) {
                try fileManager.setAttributes(attributes, ofItemAtPath: file.path)
                protected.append(file)
            }
            return protected
        #else
            return []
        #endif
    }
}
