import Foundation

/// The SDK's own credential storage, shared by the issuance and credentials
/// facades.
///
/// One handle rather than a store per facade: `acceptIssuance` writes and
/// `listCredentials` reads, and two stores over two directories would make a
/// picked-up credential invisible to the facade that lists it.
struct CredentialStoreHandle: Sendable {
    let store: SealedCredentialStore
    let pending: PendingResolutions

    /// - Parameters:
    ///   - directory: nil takes the default Application Support location. A
    ///     parameter so tests get a temporary directory instead of writing into
    ///     the machine's real store, which would make them order-dependent and
    ///     leave credentials behind.
    ///   - keyProvider: nil takes the Keychain provider. Injected for the same
    ///     reason, and because the Keychain provider cannot be exercised
    ///     meaningfully off-device.
    init(
        directory: URL? = nil,
        keyProvider: (any CredentialStoreKeyProvider)? = nil
    ) throws {
        do {
            #if canImport(Security)
            let resolved = keyProvider ?? KeychainCredentialKeyProvider()
            #else
            // No Keychain means no durable key. An in-memory key would seal
            // credentials that silently become unreadable on relaunch, so this
            // platform gets no store rather than a store that loses data.
            let resolved = keyProvider ?? InMemoryCredentialKeyProvider()
            #endif
            self.store = SealedCredentialStore(
                directory: try directory ?? SealedCredentialStore.defaultDirectory(),
                keyProvider: resolved
            )
            self.pending = PendingResolutions()
        } catch {
            throw MaknoonError.configuration(
                "Credential storage could not be prepared: \(error.localizedDescription)"
            )
        }
    }
}

/// Credentials that ``MusnadIssuance/resolvePickup(url:)`` has fetched and
/// validated, awaiting ``MusnadIssuance/acceptIssuance(_:)``.
///
/// Held in memory and not on disk on purpose: a resolved-but-unaccepted
/// credential is one the holder has not agreed to keep, so it must not survive a
/// relaunch as an unreviewed file. The cost is that a host which resolves,
/// backgrounds long enough to be killed, and then accepts gets an
/// `invalidRequest` telling it to resolve again, which is the safe direction.
actor PendingResolutions {
    private var byCID: [String: (envelope: CredentialEnvelope, rawJSON: String)] = [:]

    func put(cid: String, envelope: CredentialEnvelope, rawJSON: String) {
        byCID[cid] = (envelope, rawJSON)
    }

    func take(cid: String) -> (envelope: CredentialEnvelope, rawJSON: String)? {
        byCID.removeValue(forKey: cid)
    }

    func peek(cid: String) -> Bool { byCID[cid] != nil }

    func clear() { byCID.removeAll() }
}
