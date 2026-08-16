import Foundation
import Testing

@testable import MaknoonSDK

/// The pickup-to-storage-to-listing path, end to end through the facade.
///
/// NOT covered: ``MusnadCredentials/disclose(_:keys:_:)`` past its argument
/// checks. It gates on `LAContext`, and evaluating that on a Mac either fails for
/// reasons unrelated to the code or puts up a real password prompt and blocks the
/// suite. Its pre-checks are tested; the gate itself needs a device, and that is
/// recorded in ADR-0016 rather than left to be assumed from a green run.
@Suite("Issuance and credentials")
struct IssuanceAndCredentialsTests {

    private static let credentialJSON = """
    {"header":{"v":1,"alg":"ML-DSA-65","hash":"RPO-256","iss":"did:elabify:sepolia:issuer:musnad",\
    "sub":"did:elabify:holder:abc","iat":1700000000,"exp":1900000000,"cid":"0xabc",\
    "root":"0xdead","schema":"https://schemas.example/passport/1"},\
    "headerSig":"0xbeef","claims":{"givenName":"Amina","age":41},\
    "merkleTree":{"sortedKeys":["age","givenName"],"leafHashes":["0x01","0x02"],"root":"0xdead","depth":2}}
    """

    private struct Harness {
        let issuance: MusnadIssuanceImpl
        let credentials: MusnadCredentialsImpl
        let directory: URL
    }

    private func harness(
        response: @escaping @Sendable (URLRequest) -> StubURLProtocol.Response
    ) throws -> Harness {
        let directory = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("facade-\(UUID().uuidString)", isDirectory: true)
        let store = try CredentialStoreHandle(
            directory: directory, keyProvider: InMemoryCredentialKeyProvider()
        )
        let config = MaknoonConfig(
            mode: .softwareOnly,
            allowedIssuerHosts: ["issuer.example.com"],
            pinnedFingerprintsByHost: [:],
            chainRpcURL: URL(string: "https://rpc.test")
        )
        let session = StubURLProtocol.session(response)
        return Harness(
            issuance: MusnadIssuanceImpl(config: config, store: store, session: session),
            credentials: MusnadCredentialsImpl(config: config, store: store, session: session),
            directory: directory
        )
    }

    private func readyHarness() throws -> Harness {
        try harness { _ in .json(#"{"state":"ready","credential":\#(Self.credentialJSON)}"#) }
    }

    private let pickupURL = URL(string: "https://issuer.example.com/v1/issuance/pickup/tok")!

    @Test("resolve then accept stores the credential and it lists")
    func happyPath() async throws {
        let h = try readyHarness()
        defer { try? FileManager.default.removeItem(at: h.directory) }

        let preview = try await h.issuance.resolvePickup(url: pickupURL)
        #expect(preview.cid == CredentialID("0xabc"))
        #expect(preview.issuerDID == "did:elabify:sepolia:issuer:musnad")
        #expect(preview.claimKeys == ["givenName", "age"])

        let id = try await h.issuance.acceptIssuance(preview)
        #expect(id == preview.cid)

        let listed = try await h.credentials.listCredentials()
        #expect(listed.count == 1)
        #expect(listed[0].id == CredentialID("0xabc"))
        // The credential's own issuance time, not the moment it was stored.
        #expect(listed[0].issuedAtSec == 1_700_000_000)
        #expect(listed[0].expiresAtSec == 1_900_000_000)
    }

    /// `resolvePickup` must not store. A credential the holder has not accepted
    /// yet is not theirs to keep, and storing on resolve would make a poll loop
    /// that resolves every ten seconds keep credentials the holder declined.
    @Test("resolve alone stores nothing")
    func resolveDoesNotStore() async throws {
        let h = try readyHarness()
        defer { try? FileManager.default.removeItem(at: h.directory) }
        _ = try await h.issuance.resolvePickup(url: pickupURL)
        #expect(try await h.credentials.listCredentials().isEmpty)
    }

    @Test("accepting without resolving is refused")
    func acceptWithoutResolve() async throws {
        let h = try readyHarness()
        defer { try? FileManager.default.removeItem(at: h.directory) }
        let fabricated = IssuancePreview(
            issuerDID: "did:elabify:sepolia:issuer:musnad",
            schema: nil,
            claimKeys: [],
            cid: CredentialID("0xabc")
        )
        await #expect(throws: MaknoonError.self) {
            try await h.issuance.acceptIssuance(fabricated)
        }
    }

    /// A host could otherwise hand back a preview naming a different issuer and
    /// have the SDK store this credential against it, which is how a credential
    /// gets attributed to an issuer that never signed it.
    @Test("a preview whose issuer does not match the resolved credential is refused")
    func previewMustMatch() async throws {
        let h = try readyHarness()
        defer { try? FileManager.default.removeItem(at: h.directory) }
        let real = try await h.issuance.resolvePickup(url: pickupURL)
        let tampered = IssuancePreview(
            issuerDID: "did:elabify:sepolia:issuer:someone-else",
            schema: real.schema,
            claimKeys: real.claimKeys,
            cid: real.cid
        )
        await #expect(throws: MaknoonError.self) {
            try await h.issuance.acceptIssuance(tampered)
        }
    }

    @Test("accepting twice is refused the second time")
    func acceptIsSingleUse() async throws {
        let h = try readyHarness()
        defer { try? FileManager.default.removeItem(at: h.directory) }
        let preview = try await h.issuance.resolvePickup(url: pickupURL)
        _ = try await h.issuance.acceptIssuance(preview)
        await #expect(throws: MaknoonError.self) {
            try await h.issuance.acceptIssuance(preview)
        }
    }

    /// The error taxonomy this case exists for. Not-ready is the ordinary answer
    /// for most of a pickup's life, and a poll loop has to tell it apart from a
    /// fault: still minting means poll again, while a network error means back off.
    @Test("not ready is its own error carrying the issuer's estimate")
    func notReadyTaxonomy() async throws {
        let h = try harness { _ in
            .json(#"{"state":"pending","estimatedAnchorAt":1700000060}"#)
        }
        defer { try? FileManager.default.removeItem(at: h.directory) }
        do {
            _ = try await h.issuance.resolvePickup(url: pickupURL)
            Issue.record("expected a throw")
        } catch let error as MaknoonError {
            guard case .issuanceNotReady(let estimate) = error else {
                Issue.record("expected issuanceNotReady, got \(error)")
                return
            }
            #expect(estimate == 1_700_000_060)
        }
    }

    /// An unlisted host is an `invalidRequest` and NOT a `network` error. A
    /// polling caller retries a network error, and it would retry forever against
    /// a link it will never be allowed to fetch.
    @Test("a rejected host is invalidRequest, not network")
    func rejectedHostTaxonomy() async throws {
        let h = try readyHarness()
        defer { try? FileManager.default.removeItem(at: h.directory) }
        do {
            _ = try await h.issuance.resolvePickup(
                url: URL(string: "https://evil.example.com/v1/issuance/pickup/t")!
            )
            Issue.record("expected a throw")
        } catch let error as MaknoonError {
            guard case .invalidRequest = error else {
                Issue.record("expected invalidRequest, got \(error)")
                return
            }
        }
    }

    @Test("a server outage is a network error")
    func outageTaxonomy() async throws {
        let h = try harness { _ in .json("gateway timeout", status: 504) }
        defer { try? FileManager.default.removeItem(at: h.directory) }
        do {
            _ = try await h.issuance.resolvePickup(url: pickupURL)
            Issue.record("expected a throw")
        } catch let error as MaknoonError {
            guard case .network = error else {
                Issue.record("expected network, got \(error)")
                return
            }
        }
    }

    @Test("detail carries claim keys without decrypting values")
    func detail() async throws {
        let h = try readyHarness()
        defer { try? FileManager.default.removeItem(at: h.directory) }
        let preview = try await h.issuance.resolvePickup(url: pickupURL)
        _ = try await h.issuance.acceptIssuance(preview)

        let detail = try await h.credentials.credentialDetail(CredentialID("0xabc"))
        #expect(detail.claimKeys == ["givenName", "age"])
        // Metadata only, so nothing is claimed about the chain.
        #expect(detail.status.online == false)
        #expect(detail.status.revoked == nil)
        #expect(detail.status.issuerActive == nil)
        // No title, because deriving one would mean reading a claim value.
        #expect(detail.summary.title == nil)
    }

    @Test("an unknown credential id is an invalid request")
    func unknownID() async throws {
        let h = try readyHarness()
        defer { try? FileManager.default.removeItem(at: h.directory) }
        await #expect(throws: MaknoonError.self) {
            try await h.credentials.credentialDetail(CredentialID("0xnope"))
        }
    }

    /// Checked before the biometric gate, so it is reachable in a test.
    @Test("disclosing no keys is refused before any authentication")
    func discloseRequiresKeys() async throws {
        let h = try readyHarness()
        defer { try? FileManager.default.removeItem(at: h.directory) }
        await #expect(throws: MaknoonError.self) {
            try await h.credentials.disclose(CredentialID("0xabc"), keys: []) { $0.count }
        }
    }

    /// The log line must say a credential arrived without saying whose or what it
    /// holds. A DID is a stable correlator even though it is not a name, and a
    /// claim key says what kind of document this is.
    @Test("the issuance log line carries no DID, cid or claim key")
    func logIsPIISafe() async throws {
        let directory = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("facade-log-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let sink = RecordingLogSink()
        let config = MaknoonConfig(
            mode: .softwareOnly,
            allowedIssuerHosts: ["issuer.example.com"],
            pinnedFingerprintsByHost: [:],
            logSink: sink
        )
        let issuance = MusnadIssuanceImpl(
            config: config,
            store: try CredentialStoreHandle(
                directory: directory, keyProvider: InMemoryCredentialKeyProvider()
            ),
            session: StubURLProtocol.session { _ in
                .json(#"{"state":"ready","credential":\#(Self.credentialJSON)}"#)
            }
        )
        _ = try await issuance.resolvePickup(url: pickupURL)

        let lines = sink.events.map { event in
            event.message + " " + event.context.map { "\($0.key)=\($0.value)" }.joined(separator: " ")
        }
        #expect(!lines.isEmpty, "nothing was logged, so this test would pass vacuously")
        for line in lines {
            #expect(!line.contains("did:"), "leaked a DID: \(line)")
            #expect(!line.contains("0xabc"), "leaked the cid: \(line)")
            #expect(!line.contains("givenName"), "leaked a claim key: \(line)")
            #expect(!line.contains("Amina"), "leaked a claim value: \(line)")
        }
    }
}

private final class RecordingLogSink: MaknoonLogSink, @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [MaknoonLogEvent] = []
    func log(_ event: MaknoonLogEvent) { lock.withLock { stored.append(event) } }
    var events: [MaknoonLogEvent] { lock.withLock { stored } }
}
