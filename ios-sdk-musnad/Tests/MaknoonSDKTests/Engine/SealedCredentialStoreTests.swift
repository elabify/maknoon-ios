import CryptoKit
import Foundation
import Testing

@testable import MaknoonSDK

/// What IS and IS NOT covered here, stated up front because the gap matters.
///
/// Covered: the sealing, the file layout, the metadata units, the listing order,
/// and that a wipe makes surviving bytes unreadable.
///
/// NOT covered: ``KeychainCredentialKeyProvider``. A Mac keychain does not
/// enforce the same access-control semantics as an iPhone's, so exercising it
/// here would produce a green result that says nothing about the device. It needs
/// a device pass, and that is recorded in ADR-0016 rather than implied by a
/// passing suite.
@Suite("Sealed credential store")
struct SealedCredentialStoreTests {

    private func envelope(cid: String, iat: Int64 = 1_700_000_000, claims: String = #""givenName":"Amina""#) -> (CredentialEnvelope, String) {
        let json = """
        {"header":{"v":1,"alg":"ML-DSA-65","hash":"RPO-256","iss":"did:elabify:sepolia:issuer:musnad",\
        "sub":"did:elabify:holder:abc","iat":\(iat),"exp":null,"cid":"\(cid)",\
        "root":"0xdead","schema":"https://schemas.example/passport/1"},\
        "headerSig":"0xbeef","claims":{\(claims)},\
        "merkleTree":{"sortedKeys":["givenName"],"leafHashes":["0x01"],"root":"0xdead","depth":1}}
        """
        return (try! CredentialEnvelope.parse(json), json)
    }

    private func makeStore(
        clock: @escaping @Sendable () -> Int64 = { 1_700_000_500 }
    ) -> (SealedCredentialStore, InMemoryCredentialKeyProvider, URL) {
        let dir = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("sealed-store-\(UUID().uuidString)", isDirectory: true)
        let provider = InMemoryCredentialKeyProvider()
        return (
            SealedCredentialStore(directory: dir, keyProvider: provider, clock: clock),
            provider,
            dir
        )
    }

    @Test("stores and reopens a credential")
    func roundTrip() async throws {
        let (store, _, dir) = makeStore()
        defer { try? FileManager.default.removeItem(at: dir) }
        let (env, json) = envelope(cid: "0xaa")

        let meta = try await store.store(env, rawJSON: json)
        #expect(meta.cid == "0xaa")
        #expect(meta.issuerDID == "did:elabify:sepolia:issuer:musnad")
        #expect(meta.claimKeys == ["givenName"])

        let name = try await store.withOpened(cid: "0xaa") { opened -> String? in
            guard case .string(let s)? = opened.claims["givenName"] else { return nil }
            return s
        }
        #expect(name == "Amina")
    }

    /// The resting bytes must not contain the claim value. Without this the
    /// "sealed at rest" claim is untested, and a store that wrote plaintext would
    /// pass every other test in this file.
    @Test("the file on disk does not contain the plaintext")
    func sealedAtRest() async throws {
        let (store, _, dir) = makeStore()
        defer { try? FileManager.default.removeItem(at: dir) }
        let (env, json) = envelope(cid: "0xbb")
        try await store.store(env, rawJSON: json)

        let files = try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
        let sealed = try #require(files.first { $0.pathExtension == "sealed" })
        let bytes = try Data(contentsOf: sealed)
        #expect(!String(decoding: bytes, as: UTF8.self).contains("Amina"))
        #expect(bytes.range(of: Data("Amina".utf8)) == nil, "not present as raw bytes either")
    }

    /// The cid must not be the filename. A directory listing would otherwise
    /// enumerate exactly which credentials a holder has, without reading one.
    @Test("filenames do not leak the credential id")
    func filenamesAreOpaque() async throws {
        let (store, _, dir) = makeStore()
        defer { try? FileManager.default.removeItem(at: dir) }
        let cid = "0xdeadbeefcafe"
        let (env, json) = envelope(cid: cid)
        try await store.store(env, rawJSON: json)

        let names = try FileManager.default
            .contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
            .map(\.lastPathComponent)
        #expect(!names.isEmpty)
        for name in names { #expect(!name.contains("deadbeef")) }
    }

    /// A cid is issuer-supplied, so it is untrusted input to a path. Without the
    /// hashed stem this would write outside the store's directory.
    @Test("a traversal attempt in the credential id cannot escape the directory")
    func noPathTraversal() async throws {
        let (store, _, dir) = makeStore()
        defer { try? FileManager.default.removeItem(at: dir) }
        let (env, json) = envelope(cid: "../../escaped")
        try await store.store(env, rawJSON: json)

        let files = try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
        #expect(files.count == 2, "both files landed inside the store directory")
        let parent = dir.deletingLastPathComponent().appendingPathComponent("escaped.sealed")
        #expect(!FileManager.default.fileExists(atPath: parent.path))
    }

    @Test("storing the same credential twice replaces rather than duplicates")
    func upsert() async throws {
        let (store, _, dir) = makeStore()
        defer { try? FileManager.default.removeItem(at: dir) }
        let (env, json) = envelope(cid: "0xcc")
        try await store.store(env, rawJSON: json)
        try await store.store(env, rawJSON: json)
        #expect(try await store.list().count == 1)
    }

    /// The column is SECONDS, pinned because it has been got wrong before. A
    /// millisecond value is about fifty thousand years out and, because the listing
    /// sorts on it, buries the credential permanently.
    @Test("stored timestamp is in seconds")
    func timestampUnit() async throws {
        let (store, _, dir) = makeStore(clock: { 1_700_000_500 })
        defer { try? FileManager.default.removeItem(at: dir) }
        let (env, json) = envelope(cid: "0xdd")
        let meta = try await store.store(env, rawJSON: json)
        #expect(meta.storedAtSec == 1_700_000_500)
        // A seconds value is roughly 1.7e9; a millis value is 1.7e12. This
        // catches the confusion in either direction.
        #expect(meta.storedAtSec < 10_000_000_000)
    }

    /// The credential's OWN issuance time survives storage, distinct from when
    /// this device stored it. Conflating them dates a credential by when the
    /// holder got round to collecting it.
    @Test("issuedAt comes from the header, not the clock")
    func issuedAtIsFromHeader() async throws {
        let (store, _, dir) = makeStore(clock: { 1_800_000_000 })
        defer { try? FileManager.default.removeItem(at: dir) }
        let (env, json) = envelope(cid: "0xee", iat: 1_700_000_000)
        let meta = try await store.store(env, rawJSON: json)
        #expect(meta.issuedAtSec == 1_700_000_000)
        #expect(meta.storedAtSec == 1_800_000_000)
    }

    @Test("listing is newest first")
    func listingOrder() async throws {
        let dir = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("sealed-order-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let provider = InMemoryCredentialKeyProvider()
        let now = TimeBox()

        let store = SealedCredentialStore(
            directory: dir, keyProvider: provider, clock: { now.value }
        )
        now.value = 100
        let (a, aj) = envelope(cid: "0x0a")
        try await store.store(a, rawJSON: aj)
        now.value = 200
        let (b, bj) = envelope(cid: "0x0b")
        try await store.store(b, rawJSON: bj)

        #expect(try await store.list().map(\.cid) == ["0x0b", "0x0a"])
    }

    @Test("a missing credential is not found rather than empty")
    func missing() async throws {
        let (store, _, dir) = makeStore()
        defer { try? FileManager.default.removeItem(at: dir) }
        await #expect(throws: SealedCredentialStore.Failure.self) {
            try await store.meta(cid: "0xmissing")
        }
        #expect(try await store.list().isEmpty, "an absent directory lists empty, not throws")
    }

    /// A wipe destroys the key, so anything that outlives the file removal is
    /// unreadable. Deleting index rows alone would leave openable bytes behind.
    @Test("wipe destroys the key so surviving bytes cannot be opened")
    func wipeDestroysKey() async throws {
        let (store, provider, dir) = makeStore()
        defer { try? FileManager.default.removeItem(at: dir) }
        let (env, json) = envelope(cid: "0xff")
        try await store.store(env, rawJSON: json)

        let files = try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
        let sealedBytes = try Data(contentsOf: try #require(files.first { $0.pathExtension == "sealed" }))
        let oldKey = try provider.key()

        try await store.wipe()
        #expect(try await store.list().isEmpty)

        // The old key would still open the salvaged bytes, which is the point:
        // the wipe's job is to make sure that key no longer exists. A fresh key
        // must not open them.
        #expect(throws: (any Error).self) {
            _ = try AES.GCM.open(try AES.GCM.SealedBox(combined: sealedBytes), using: try provider.key())
        }
        #expect(
            (try? AES.GCM.open(try AES.GCM.SealedBox(combined: sealedBytes), using: oldKey)) != nil,
            "the salvaged bytes were genuinely openable before the key went away"
        )
    }

    @Test("a credential sealed under another key does not open")
    func wrongKey() async throws {
        let dir = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("sealed-wrong-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let (env, json) = envelope(cid: "0x11")

        let writer = SealedCredentialStore(
            directory: dir, keyProvider: InMemoryCredentialKeyProvider(), clock: { 1 }
        )
        try await writer.store(env, rawJSON: json)

        let reader = SealedCredentialStore(
            directory: dir, keyProvider: InMemoryCredentialKeyProvider(), clock: { 1 }
        )
        await #expect(throws: SealedCredentialStore.Failure.self) {
            try await reader.withOpened(cid: "0x11") { _ in 0 }
        }
    }

    /// The failure message must not say WHY the open failed. Distinguishing a
    /// wrong key from a bad tag is an oracle for anyone probing the file, and no
    /// legitimate caller can act on the difference.
    @Test("an open failure does not explain itself")
    func openFailureIsOpaque() {
        let described = SealedCredentialStore.Failure
            .openFailed("authenticationFailure: tag mismatch")
            .errorDescription ?? ""
        #expect(!described.lowercased().contains("tag"))
        #expect(!described.lowercased().contains("authentication"))
        #expect(described == "Stored credential could not be opened")
    }

    @Test("remove takes both files")
    func remove() async throws {
        let (store, _, dir) = makeStore()
        defer { try? FileManager.default.removeItem(at: dir) }
        let (env, json) = envelope(cid: "0x22")
        try await store.store(env, rawJSON: json)
        try await store.remove(cid: "0x22")
        #expect(try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil).isEmpty)
    }
}

/// A mutable clock for the ordering test. `nonisolated(unsafe)` would be the
/// short version; this stays explicit about the synchronisation because the store
/// is an actor and reads the closure from its own context.
private final class TimeBox: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Int64 = 0
    var value: Int64 {
        get { lock.withLock { stored } }
        set { lock.withLock { stored = newValue } }
    }
}
