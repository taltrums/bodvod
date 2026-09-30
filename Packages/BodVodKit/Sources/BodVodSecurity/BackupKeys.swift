import CryptoKit
import Foundation
import Security

/// Somewhere to keep the 256-bit backup key.
public protocol BackupKeyStore: Sendable {
    func loadKey() throws -> Data?
    func saveKey(_ key: Data) throws
    func deleteKey() throws
}

/// The real store: one generic-password item in the Keychain.
///
/// On iOS the item is `kSecAttrAccessibleWhenUnlockedThisDeviceOnly` — readable only
/// while the phone is unlocked, never synced to iCloud Keychain, and not carried to a
/// new phone by a device backup. That last part is deliberate and is what the
/// recovery key exists for.
///
/// The macOS demo host is unsigned, and the data-protection keychain that honours
/// those attributes needs an entitlement it does not have, so there the item goes in
/// the login keychain instead. Tests use ``InMemoryBackupKeyStore`` for the same
/// reason.
public struct KeychainBackupKeyStore: BackupKeyStore {
    public let service: String
    public let account: String

    public init(
        service: String = "dev.taltrums.bodvod.backup-key",
        account: String = "archive-key"
    ) {
        self.service = service
        self.account = account
    }

    private func baseQuery() -> [String: Any] {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        #if os(iOS) || os(watchOS)
            query[kSecUseDataProtectionKeychain as String] = true
        #endif
        return query
    }

    public func loadKey() throws -> Data? {
        var query = baseQuery()
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne

        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data else {
            throw EncryptedArchiveError.keychain(status: status)
        }
        return data
    }

    /// Replace the key in place, or add it if there is none.
    ///
    /// An update rather than a delete and an add, so there is never a moment with no
    /// key in the Keychain: a failed add after a successful delete would lose the key
    /// that every backup so far was sealed with.
    public func saveKey(_ key: Data) throws {
        var attributes: [String: Any] = [kSecValueData as String: key]
        #if os(iOS) || os(watchOS)
            attributes[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        #endif

        let updated = SecItemUpdate(baseQuery() as CFDictionary, attributes as CFDictionary)
        if updated == errSecSuccess { return }
        guard updated == errSecItemNotFound else {
            throw EncryptedArchiveError.keychain(status: updated)
        }

        var item = baseQuery()
        for (name, value) in attributes {
            item[name] = value
        }
        item[kSecAttrSynchronizable as String] = false
        let added = SecItemAdd(item as CFDictionary, nil)
        guard added == errSecSuccess else {
            throw EncryptedArchiveError.keychain(status: added)
        }
    }

    public func deleteKey() throws {
        let status = SecItemDelete(baseQuery() as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw EncryptedArchiveError.keychain(status: status)
        }
    }
}

/// A store in memory, for tests and previews.
public final class InMemoryBackupKeyStore: BackupKeyStore, @unchecked Sendable {
    // `@unchecked` because every access goes through the lock.
    private let lock = NSLock()
    private var key: Data?

    public init(key: Data? = nil) {
        self.key = key
    }

    public func loadKey() throws -> Data? {
        lock.lock()
        defer { lock.unlock() }
        return key
    }

    public func saveKey(_ key: Data) throws {
        lock.lock()
        defer { lock.unlock() }
        self.key = key
    }

    public func deleteKey() throws {
        lock.lock()
        defer { lock.unlock() }
        key = nil
    }
}

/// Encrypted backups for this device: seal with its key, open with its key or with
/// the recovery key from the device that made the backup.
public struct BackupKeyManager: Sendable {
    public let store: any BackupKeyStore

    public init(store: any BackupKeyStore = KeychainBackupKeyStore()) {
        self.store = store
    }

    /// Whether this device has a backup key yet. One is made on first backup.
    public func hasKey() throws -> Bool {
        try existingKey() != nil
    }

    /// This device's key, created and stored on first use.
    public func currentKey() throws -> Data {
        if let key = try existingKey() { return key }
        let key = SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
        try store.saveKey(key)
        return key
    }

    /// The recovery key for this device, creating the key if there is none yet.
    public func recoveryKey() throws -> String {
        RecoveryKey.string(for: try currentKey())
    }

    /// Adopt the key behind a recovery key as this device's own — so a new phone keeps
    /// making backups the same written-down key can open.
    public func adopt(recoveryKey: String) throws {
        try store.saveKey(RecoveryKey.key(from: recoveryKey))
    }

    public func seal(_ plaintext: Data) throws -> Data {
        try EncryptedArchive.seal(plaintext, using: SymmetricKey(data: currentKey()))
    }

    /// Open a backup: with `recoveryKey` if given, otherwise with this device's key.
    /// Never creates a key — opening must not quietly change what future backups use.
    public func open(_ archive: Data, recoveryKey: String? = nil) throws -> Data {
        let key: Data
        if let recoveryKey {
            key = try RecoveryKey.key(from: recoveryKey)
        } else if let existing = try existingKey() {
            key = existing
        } else {
            // The envelope is still checked first: a plain JSON file should say "not an
            // archive", not "no key on this device".
            try EncryptedArchive.validateEnvelope(archive)
            throw EncryptedArchiveError.noKeyOnThisDevice
        }
        return try EncryptedArchive.open(archive, using: SymmetricKey(data: key))
    }

    private func existingKey() throws -> Data? {
        guard let key = try store.loadKey(), key.count == RecoveryKey.keyLength else {
            return nil
        }
        return key
    }
}
