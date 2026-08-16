// Credential storage owned by the SDK, sealed at rest.
//
// The trust contract (facade contract section 4) says claim plaintext lives only
// inside a `disclose` closure. That only means anything if the resting copy is
// encrypted, so a credential is sealed with AES-GCM under a key the store owns
// and never returns.
//
// Two deliberate boundaries:
//
//  * `KeyProvider` is a protocol, so the sealing layer is testable without a
//    Keychain. The default provider is the Keychain one, and it is the part that
//    cannot be exercised off-device: `swift test` on a Mac does not reach the
//    same access-control semantics as an iPhone's Secure Enclave-backed keychain
//    item. The crypto and the file layout are covered; the Keychain binding is
//    not, and that is recorded rather than implied.
//  * The store holds SEALED bytes and hands out either metadata or a decrypted
//    value inside a caller-supplied closure. There is no `read() -> Data`.
//
// This is NOT the reference app's credential store. The app keeps its own
// (`HolderStore`) and 125 files reach it. Two stores is a real consequence of an
// incremental migration and it is recorded in ADR-0016, not papered over: this
// one is what an EMBEDDING host gets, and the app is not migrated onto it in
// this release.

import CryptoKit
import Foundation

/// Supplies the symmetric key the store seals with. Never returns it to callers
/// outside the store.
protocol CredentialStoreKeyProvider: Sendable {
    /// The store's key, created on first use and stable afterwards.
    func key() throws -> SymmetricKey
    /// Destroy the key. Everything sealed under it becomes unreadable, which is
    /// what makes a reset a real wipe rather than a delete of index rows.
    func destroy() throws
}

/// One stored credential's metadata. Deliberately carries no claim values: a
/// listing must not need to decrypt.
struct StoredCredentialMeta: Codable, Sendable, Equatable {
    let cid: String
    let issuerDID: String
    let subjectDID: String
    let schema: String?
    let issuedAtSec: Int64
    let expiresAtSec: Int64?
    /// Claim KEYS only, so a caller can show what a credential holds without
    /// opening it.
    let claimKeys: [String]
    /// Wall clock when this row was written, in SECONDS.
    ///
    /// Named for its unit on purpose, because this column has been got wrong
    /// before. Write milliseconds into it and, since the listing sorts on it, a
    /// credential imported through the facade sorts as if issued in 1970 and sinks
    /// to the bottom of the holder's list permanently. Nothing fails and no type
    /// is wrong.
    let storedAtSec: Int64
    /// Nil until the credential accrues one; anchors arrive after pickup.
    let anchorChains: [String]
}

actor SealedCredentialStore {

    enum Failure: Error, LocalizedError, Sendable {
        case notFound(String)
        case sealFailed(String)
        case openFailed(String)
        case storageUnavailable(String)

        var errorDescription: String? {
            switch self {
            case .notFound(let cid): return "No stored credential with id \(cid)"
            case .sealFailed(let m): return "Could not seal the credential: \(m)"
            // Deliberately vague about WHY opening failed. A precise reason
            // ("wrong key" vs "tampered tag") is an oracle for anyone probing
            // the file, and no legitimate caller can act on the difference.
            case .openFailed: return "Stored credential could not be opened"
            case .storageUnavailable(let m): return "Credential storage is unavailable: \(m)"
            }
        }
    }

    private let directory: URL
    private let keyProvider: CredentialStoreKeyProvider
    private let clock: @Sendable () -> Int64

    /// - Parameter clock: wall clock in SECONDS. Injected so the unit of the
    ///   stored timestamp is a test's business rather than an assumption.
    init(
        directory: URL,
        keyProvider: CredentialStoreKeyProvider,
        clock: @escaping @Sendable () -> Int64 = { Int64(Date().timeIntervalSince1970) }
    ) {
        self.directory = directory
        self.keyProvider = keyProvider
        self.clock = clock
    }

    /// The default location: the host app's Application Support directory, under
    /// a subdirectory of ours so we never enumerate or delete a host's files.
    static func defaultDirectory() throws -> URL {
        let base = try FileManager.default.url(
            for: .applicationSupportDirectory, in: .userDomainMask,
            appropriateFor: nil, create: true
        )
        return base.appendingPathComponent("MaknoonSDK/Credentials", isDirectory: true)
    }

    // MARK: - writes

    /// Seal and store a credential, replacing any existing row for the same cid.
    ///
    /// Re-picking up the same credential is normal (the issuer re-mints on
    /// restore), so this is an upsert. Rejecting a duplicate would make a
    /// restore fail on its second credential.
    @discardableResult
    func store(_ envelope: CredentialEnvelope, rawJSON: String) throws -> StoredCredentialMeta {
        try ensureDirectory()
        let key = try keyProvider.key()
        let sealed: Data
        do {
            let box = try AES.GCM.seal(Data(rawJSON.utf8), using: key)
            guard let combined = box.combined else {
                throw Failure.sealFailed("sealed box had no combined representation")
            }
            sealed = combined
        } catch let failure as Failure {
            throw failure
        } catch {
            throw Failure.sealFailed(error.localizedDescription)
        }

        let meta = StoredCredentialMeta(
            cid: envelope.header.cid,
            issuerDID: envelope.header.iss,
            subjectDID: envelope.header.sub,
            schema: envelope.header.schema,
            issuedAtSec: envelope.header.iat,
            expiresAtSec: envelope.header.exp,
            claimKeys: envelope.claims.keys.sorted(),
            storedAtSec: clock(),
            anchorChains: envelope.anchor?.anchors.map(\.chain) ?? []
        )
        try write(sealed, to: sealedURL(meta.cid))
        try write(try JSONEncoder().encode(meta), to: metaURL(meta.cid))
        return meta
    }

    /// Remove one credential: both its sealed bytes and its metadata.
    func remove(cid: String) throws {
        for url in [sealedURL(cid), metaURL(cid)] {
            try? FileManager.default.removeItem(at: url)
        }
    }

    /// Wipe everything and destroy the sealing key, so anything that survives
    /// the file removal is unreadable.
    func wipe() throws {
        try? FileManager.default.removeItem(at: directory)
        try keyProvider.destroy()
    }

    // MARK: - reads

    /// Metadata for every stored credential, newest first.
    func list() throws -> [StoredCredentialMeta] {
        guard FileManager.default.fileExists(atPath: directory.path) else { return [] }
        let entries = try FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: nil
        )
        let decoder = JSONDecoder()
        // A row whose metadata will not decode is skipped rather than failing
        // the whole listing: one corrupt file must not hide a holder's other
        // credentials.
        return entries
            .filter { $0.pathExtension == "meta" }
            .compactMap { try? decoder.decode(StoredCredentialMeta.self, from: Data(contentsOf: $0)) }
            .sorted { $0.storedAtSec > $1.storedAtSec }
    }

    func meta(cid: String) throws -> StoredCredentialMeta {
        guard let data = try? Data(contentsOf: metaURL(cid)) else {
            throw Failure.notFound(cid)
        }
        return try JSONDecoder().decode(StoredCredentialMeta.self, from: data)
    }

    /// Open a credential and yield it to `body`.
    ///
    /// The plaintext exists only for the duration of the call. There is no
    /// accessor that returns it, because that is the whole point: a host that
    /// copies the value out of `body` has taken plaintext into its own memory
    /// and owns that decision, which is different from the SDK handing it over.
    func withOpened<T: Sendable>(
        cid: String,
        _ body: @Sendable (CredentialEnvelope) throws -> T
    ) throws -> T {
        guard let sealed = try? Data(contentsOf: sealedURL(cid)) else {
            throw Failure.notFound(cid)
        }
        let key = try keyProvider.key()
        var plaintext: Data
        do {
            plaintext = try AES.GCM.open(AES.GCM.SealedBox(combined: sealed), using: key)
        } catch {
            throw Failure.openFailed(String(describing: error))
        }
        defer {
            // Best effort. Swift gives no guarantee that this is the only copy
            // (Data may have been reallocated), so this narrows the window
            // rather than closing it.
            plaintext.resetBytes(in: 0..<plaintext.count)
        }
        return try body(try CredentialEnvelope.parse(plaintext))
    }

    // MARK: - layout

    /// One file pair per credential, named by a hash of the cid rather than the
    /// cid itself. A cid is a stable per-credential identifier, so using it as a
    /// filename would leak which credentials a holder has to anything that can
    /// list the directory, even though it cannot read them. It also sidesteps
    /// path traversal from an issuer-chosen id.
    private func fileStem(_ cid: String) -> String {
        Hex.encode(Data(SHA256.hash(data: Data(cid.utf8)))).dropFirst(2).prefix(32).description
    }

    private func sealedURL(_ cid: String) -> URL {
        directory.appendingPathComponent("\(fileStem(cid)).sealed")
    }

    private func metaURL(_ cid: String) -> URL {
        directory.appendingPathComponent("\(fileStem(cid)).meta")
    }

    private func ensureDirectory() throws {
        do {
            try FileManager.default.createDirectory(
                at: directory, withIntermediateDirectories: true
            )
        } catch {
            throw Failure.storageUnavailable(error.localizedDescription)
        }
    }

    private func write(_ data: Data, to url: URL) throws {
        do {
            // Atomic so a crash mid-write cannot leave a truncated sealed box,
            // which would be indistinguishable from tampering on the next open.
            try data.write(to: url, options: [.atomic])
        } catch {
            throw Failure.storageUnavailable(error.localizedDescription)
        }
        // Exclude from iCloud/iTunes backup. The sealing key lives in the
        // Keychain as this-device-only, so a backed-up sealed file could never
        // be opened on a restored device anyway; excluding it avoids shipping
        // bytes that can only ever be undecryptable.
        var resourceURL = url
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? resourceURL.setResourceValues(values)
    }
}
