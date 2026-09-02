import BodVodCore
import Foundation

/// Namespace for the security layer: encrypted backups, key storage, and
/// on-disk protection classes.
///
/// Kept in its own module so `BodVodCore` — the training engine — never needs to
/// link CryptoKit or the Keychain. That separation keeps the engine trivially
/// testable and makes the code that touches secrets small enough to read in
/// one sitting, which is the whole point of a security boundary.
///
/// Implementation lands in M4. See `docs/SECURITY.md` for the design.
public enum BodVodSecurity {
    /// Format version of the `.bodvod` encrypted archive container.
    ///
    /// Independent of ``BodVod/schemaVersion``: the envelope (how bytes are
    /// sealed) can change without the payload shape changing, and vice versa.
    public static let archiveFormatVersion = 1

    /// Magic bytes at the head of every `.bodvod` archive, so a truncated,
    /// corrupted, or simply unrelated file is rejected before any decryption
    /// is attempted.
    public static let archiveMagic = Data("BODVOD\u{1}\u{0}".utf8)
}
