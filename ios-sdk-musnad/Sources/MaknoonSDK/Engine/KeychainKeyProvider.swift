// The sealing key, held in the Keychain.
//
// UNVERIFIED ON DEVICE as of 0.7.2. `swift test` on a Mac exercises the store's
// crypto and file layout through an in-memory provider; it does not exercise
// this type, because a Mac keychain does not enforce the same access-control
// semantics as an iPhone's. What is written here follows Apple's documented
// behaviour, and it needs a device pass before anything depends on it.

import CryptoKit
import Foundation

#if canImport(Security)
import Security

/// A 256-bit key in the Keychain, created on first use.
///
/// `kSecAttrAccessibleWhenUnlockedThisDeviceOnly` is the deliberate choice, and
/// both halves matter. `WhenUnlocked` keeps sealed credentials unreadable while
/// the device is locked, so a background task cannot open one. `ThisDeviceOnly`
/// keeps the key out of an iCloud Keychain sync and out of an encrypted backup,
/// so restoring a device image somewhere else does not carry the ability to open
/// the credentials that came with it. The cost is real and is the right trade:
/// this key is NOT recoverable, so a device loss loses the sealed copies, and
/// credential recovery goes through re-issuance (the issuer re-mints on restore)
/// rather than through a synced secret.
struct KeychainCredentialKeyProvider: CredentialStoreKeyProvider {

    enum Failure: Error, LocalizedError, Sendable {
        case keychain(OSStatus)
        case unexpectedData

        var errorDescription: String? {
            switch self {
            case .keychain(let status):
                let detail = SecCopyErrorMessageString(status, nil) as String? ?? "\(status)"
                return "Keychain operation failed: \(detail)"
            case .unexpectedData:
                return "Keychain returned an unexpected value for the credential key"
            }
        }
    }

    private let service: String
    private let account: String

    /// - Parameter service: namespaced per host so two SDK instances in
    ///   different apps never collide, and so a host can key by environment.
    init(service: String = "com.elabify.maknoon.sdk.credentials", account: String = "seal-v1") {
        self.service = service
        self.account = account
    }

    func key() throws -> SymmetricKey {
        if let existing = try load() { return existing }
        let fresh = SymmetricKey(size: .bits256)
        try store(fresh)
        return fresh
    }

    func destroy() throws {
        let status = SecItemDelete(baseQuery() as CFDictionary)
        // Already gone is success: a wipe that runs twice must not fail.
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw Failure.keychain(status)
        }
    }

    // MARK: - internals

    private func baseQuery() -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }

    private func load() throws -> SymmetricKey? {
        var query = baseQuery()
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne

        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw Failure.keychain(status) }
        guard let data = item as? Data, data.count == 32 else { throw Failure.unexpectedData }
        return SymmetricKey(data: data)
    }

    private func store(_ key: SymmetricKey) throws {
        var attributes = baseQuery()
        attributes[kSecValueData as String] = key.withUnsafeBytes { Data($0) }
        attributes[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        let status = SecItemAdd(attributes as CFDictionary, nil)
        // A concurrent first-use can lose the race. Reading the winner's key is
        // correct; overwriting it would orphan everything already sealed.
        if status == errSecDuplicateItem { return }
        guard status == errSecSuccess else { throw Failure.keychain(status) }
    }
}
#endif

/// An in-memory provider, for tests and for a host that wants to supply its own
/// key management.
///
/// Not a fallback the SDK ever selects on its own: a store that silently seals
/// under an ephemeral key would lose every credential on relaunch while looking
/// like it worked.
final class InMemoryCredentialKeyProvider: CredentialStoreKeyProvider, @unchecked Sendable {
    private var current: SymmetricKey?
    private let lock = NSLock()

    init(key: SymmetricKey? = nil) { self.current = key }

    func key() throws -> SymmetricKey {
        lock.lock()
        defer { lock.unlock() }
        if let current { return current }
        let fresh = SymmetricKey(size: .bits256)
        current = fresh
        return fresh
    }

    func destroy() throws {
        lock.lock()
        defer { lock.unlock() }
        current = nil
    }
}
