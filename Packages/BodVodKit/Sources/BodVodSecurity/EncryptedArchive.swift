import CryptoKit
import Foundation

/// Why a sealed backup could not be written or opened.
public enum EncryptedArchiveError: Error, Sendable, Equatable, CustomStringConvertible {
    /// The file does not start with the `.bodvod` magic bytes.
    case notAnArchive
    /// Sealed by a newer envelope format than this build understands.
    case unsupportedFormat(found: Int, supported: Int)
    /// Shorter than even an empty sealed payload.
    case truncated
    /// Larger than any real backup, refused before decryption.
    case tooLarge(bytes: Int, limit: Int)
    /// Authentication failed: sealed with a different key, or altered since.
    ///
    /// AES-GCM cannot tell those two apart, and neither can anyone else — which is
    /// the property that makes tampering detectable rather than silently decrypted
    /// into garbage.
    case wrongKeyOrTampered
    /// There is no backup key on this device yet, so only a recovery key can open it.
    case noKeyOnThisDevice
    /// The recovery key is malformed or fails its checksum — almost always a typo.
    case invalidRecoveryKey
    /// The Keychain refused a read or write.
    case keychain(status: Int32)

    public var description: String {
        switch self {
        case .notAnArchive:
            "That is not a BodVod encrypted backup."
        case let .unsupportedFormat(found, supported):
            "This backup uses format v\(found); this version understands v\(supported). "
                + "Update the app to open it."
        case .truncated:
            "That backup is incomplete — the file was cut short."
        case let .tooLarge(bytes, limit):
            "That file is \(bytes / 1_000_000) MB; the limit is \(limit / 1_000_000) MB."
        case .wrongKeyOrTampered:
            "This backup was sealed with a different key, or has been changed since it "
                + "was made. Enter the recovery key from the device that made it."
        case .noKeyOnThisDevice:
            "This device has no backup key yet. Enter the recovery key from the device "
                + "that made the backup."
        case .invalidRecoveryKey:
            "That recovery key is not valid — check it for typos."
        case let .keychain(status):
            "The Keychain refused the request (status \(status))."
        }
    }
}

/// The `.bodvod` envelope: AES-GCM sealed bytes behind a versioned header.
///
/// ```
/// "BODVOD" ‖ format version (UInt16, little-endian) ‖ nonce (12) ‖ ciphertext ‖ tag (16)
/// ```
///
/// - **Authenticated encryption.** AES-256-GCM from CryptoKit, so a flipped bit or a
///   swapped key fails loudly instead of decrypting into garbage.
/// - **The header is authenticated too**, as associated data. Nobody can relabel a v1
///   archive as another version without the open failing.
/// - **The magic is checked before any decryption**, so an unrelated or truncated file
///   is rejected with a clear reason.
/// - **A fresh random nonce per seal**, so sealing the same history twice never
///   produces the same bytes.
///
/// The payload is whatever the caller seals — in practice the same readable JSON
/// export, so opening a backup yields exactly what a plain export would have been.
public enum EncryptedArchive {
    static let magicPrefix = Data("BODVOD".utf8)
    static let headerLength = magicPrefix.count + 2
    /// Nonce plus tag: the size of a sealed empty payload.
    static let sealOverhead = 12 + 16

    /// Generous by two orders of magnitude, like the plain export's own cap.
    public static let maximumBytes = 64 * 1_000_000 + 1024

    /// Whether data looks like a `.bodvod` archive. Checks the magic only.
    public static func isArchive(_ data: Data) -> Bool {
        data.count >= magicPrefix.count && data.prefix(magicPrefix.count) == magicPrefix
    }

    static func header(version: Int) -> Data {
        var header = magicPrefix
        let value = UInt16(clamping: version)
        header.append(UInt8(value & 0xFF))
        header.append(UInt8(value >> 8))
        return header
    }

    /// Seal `plaintext` under `key` (256-bit).
    public static func seal(_ plaintext: Data, using key: SymmetricKey) throws -> Data {
        let header = Self.header(version: BodVodSecurity.archiveFormatVersion)
        let box = try AES.GCM.seal(plaintext, using: key, authenticating: header)
        guard let combined = box.combined else { throw EncryptedArchiveError.truncated }
        return header + combined
    }

    /// Check size, magic, length, and version — everything short of decrypting.
    ///
    /// In that order: size first so nothing large is examined, magic before anything
    /// is read as a version, and the version before any key is tried.
    public static func validateEnvelope(_ archive: Data) throws {
        guard archive.count <= maximumBytes else {
            throw EncryptedArchiveError.tooLarge(bytes: archive.count, limit: maximumBytes)
        }
        guard isArchive(archive) else { throw EncryptedArchiveError.notAnArchive }
        guard archive.count >= headerLength + sealOverhead else {
            throw EncryptedArchiveError.truncated
        }
        let start = archive.startIndex + magicPrefix.count
        let version = Int(archive[start]) | Int(archive[start + 1]) << 8
        guard version <= BodVodSecurity.archiveFormatVersion else {
            throw EncryptedArchiveError.unsupportedFormat(
                found: version, supported: BodVodSecurity.archiveFormatVersion
            )
        }
    }

    /// Check the envelope, then decrypt and authenticate.
    public static func open(_ archive: Data, using key: SymmetricKey) throws -> Data {
        try validateEnvelope(archive)

        // Copied into a fresh `Data` so indices start at zero whatever slice came in.
        let bytes = Data(archive)
        let header = bytes.prefix(headerLength)
        do {
            let box = try AES.GCM.SealedBox(combined: bytes.dropFirst(headerLength))
            return try AES.GCM.open(box, using: key, authenticating: header)
        } catch {
            throw EncryptedArchiveError.wrongKeyOrTampered
        }
    }
}

/// The backup key as text a person can write down, and back again.
///
/// Losing years of training history with a lost phone is a far likelier harm than
/// anyone stealing it, and the key lives in the Keychain as `ThisDeviceOnly` — so
/// without a copy you can read, a backup could never be opened anywhere else.
/// Encryption that can permanently destroy your own data is a bug.
///
/// Crockford base32 over the 32 key bytes plus a two-byte checksum (the start of the
/// key's SHA-256): 55 characters in groups of five. Crockford because it has no
/// I, L, O, or U and reads `O` as zero and `I`/`L` as one, so handwriting survives; the
/// checksum turns a mistyped character into a clear "check for typos" instead of a
/// baffling decryption failure.
public enum RecoveryKey {
    static let alphabet = Array("0123456789ABCDEFGHJKMNPQRSTVWXYZ")
    static let keyLength = 32
    static let checksumLength = 2
    static let characterCount = 55
    static let groupLength = 5

    /// Format a 32-byte key as `XXXXX-XXXXX-…`.
    public static func string(for key: Data) -> String {
        let payload = key + Data(SHA256.hash(data: key).prefix(checksumLength))
        let characters = encode(payload)
        return stride(from: 0, to: characters.count, by: groupLength)
            .map { String(characters[$0..<min($0 + groupLength, characters.count)]) }
            .joined(separator: "-")
    }

    /// Parse a recovery key typed by a person. Case, spaces, and hyphens do not
    /// matter; `O` reads as zero and `I`/`L` as one.
    public static func key(from text: String) throws -> Data {
        var values: [UInt8] = []
        for character in text.uppercased() {
            if character == "-" || character.isWhitespace { continue }
            let normalised: Character = switch character {
            case "O": "0"
            case "I", "L": "1"
            default: character
            }
            guard let index = alphabet.firstIndex(of: normalised) else {
                throw EncryptedArchiveError.invalidRecoveryKey
            }
            values.append(UInt8(index))
        }
        guard values.count == characterCount else {
            throw EncryptedArchiveError.invalidRecoveryKey
        }

        let payload = decode(values)
        guard payload.count >= keyLength + checksumLength else {
            throw EncryptedArchiveError.invalidRecoveryKey
        }
        let key = payload.prefix(keyLength)
        let checksum = payload.dropFirst(keyLength).prefix(checksumLength)
        guard Data(SHA256.hash(data: key).prefix(checksumLength)) == Data(checksum) else {
            throw EncryptedArchiveError.invalidRecoveryKey
        }
        return Data(key)
    }

    static func encode(_ bytes: Data) -> [Character] {
        var output: [Character] = []
        var buffer: UInt32 = 0
        var bits = 0
        for byte in bytes {
            buffer = (buffer << 8) | UInt32(byte)
            bits += 8
            while bits >= 5 {
                bits -= 5
                output.append(alphabet[Int((buffer >> UInt32(bits)) & 31)])
                buffer &= (1 << UInt32(bits)) - 1
            }
        }
        if bits > 0 {
            output.append(alphabet[Int((buffer << UInt32(5 - bits)) & 31)])
        }
        return output
    }

    static func decode(_ values: [UInt8]) -> Data {
        var output = Data()
        var buffer: UInt32 = 0
        var bits = 0
        for value in values {
            buffer = (buffer << 5) | UInt32(value)
            bits += 5
            if bits >= 8 {
                bits -= 8
                output.append(UInt8((buffer >> UInt32(bits)) & 0xFF))
                buffer &= (1 << UInt32(bits)) - 1
            }
        }
        return output
    }
}
