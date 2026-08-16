import Foundation
import Testing

@testable import MaknoonSDK

@Suite("Issuer pickup client")
struct IssuerPickupClientTests {

    private static let credentialJSON = """
    {"header":{"v":1,"alg":"ML-DSA-65","hash":"RPO-256","iss":"did:elabify:sepolia:issuer:musnad",\
    "sub":"did:elabify:holder:abc","iat":1700000000,"exp":null,"cid":"0xabc",\
    "root":"0xdead","schema":"https://schemas.example/passport/1"},\
    "headerSig":"0xbeef","claims":{"givenName":"Amina","age":41},\
    "merkleTree":{"sortedKeys":["age","givenName"],"leafHashes":["0x01","0x02"],"root":"0xdead","depth":2}}
    """

    private func readySession() -> URLSession {
        StubURLProtocol.session { _ in
            .json(#"{"state":"ready","credential":\#(Self.credentialJSON)}"#)
        }
    }

    @Test("a ready pickup parses into an envelope")
    func ready() async throws {
        let client = IssuerPickupClient(
            allowedHosts: ["issuer.example.com"], session: readySession()
        )
        let outcome = try await client.pickup(
            url: URL(string: "https://issuer.example.com/v1/issuance/pickup/tok")!
        )
        guard case .ready(let envelope, let raw) = outcome else {
            Issue.record("expected ready, got \(outcome)")
            return
        }
        #expect(envelope.header.cid == "0xabc")
        #expect(envelope.header.iss == "did:elabify:sepolia:issuer:musnad")
        #expect(Set(envelope.claims.keys) == ["givenName", "age"])
        #expect(raw.contains("\"cid\":\"0xabc\""))
    }

    /// The stored JSON is the credential ALONE, not the pickup envelope. Storing
    /// the envelope would make every later parse of the row see a `state` field
    /// where a header belongs.
    @Test("the raw JSON handed back is the credential, not the envelope")
    func rawIsCredentialOnly() async throws {
        let client = IssuerPickupClient(
            allowedHosts: ["issuer.example.com"], session: readySession()
        )
        guard case .ready(_, let raw) = try await client.pickup(
            url: URL(string: "https://issuer.example.com/v1/issuance/pickup/tok")!
        ) else {
            Issue.record("expected ready")
            return
        }
        #expect(!raw.contains("\"state\""))
        // And it round-trips, so the re-encode did not corrupt it.
        #expect(try CredentialEnvelope.parse(raw).header.cid == "0xabc")
    }

    /// Re-encoding the credential out of the envelope goes through `JSONValue`,
    /// so a number that only fits an integer must survive. Collapsing to `Double`
    /// would silently round a long numeric claim.
    @Test("a large integer claim survives the re-encode")
    func largeIntegerClaim() async throws {
        let big: Int64 = 9_007_199_254_740_993 // 2^53 + 1: not representable as a Double
        let json = Self.credentialJSON.replacingOccurrences(
            of: #""age":41"#, with: #""age":\#(big)"#
        )
        let session = StubURLProtocol.session { _ in
            .json(#"{"state":"ready","credential":\#(json)}"#)
        }
        let client = IssuerPickupClient(allowedHosts: ["issuer.example.com"], session: session)
        guard case .ready(_, let raw) = try await client.pickup(
            url: URL(string: "https://issuer.example.com/v1/issuance/pickup/tok")!
        ) else {
            Issue.record("expected ready")
            return
        }
        #expect(raw.contains("9007199254740993"), "got: \(raw)")
    }

    @Test("not ready carries the issuer's estimate")
    func notReady() async throws {
        let session = StubURLProtocol.session { _ in
            .json(#"{"state":"pending","estimatedAnchorAt":1700000060}"#)
        }
        let client = IssuerPickupClient(allowedHosts: ["issuer.example.com"], session: session)
        let outcome = try await client.pickup(
            url: URL(string: "https://issuer.example.com/v1/issuance/pickup/tok")!
        )
        guard case .notReady(let estimate) = outcome else {
            Issue.record("expected notReady")
            return
        }
        #expect(estimate == 1_700_000_060)
    }

    /// A pickup URL arrives from a deep link, so it is untrusted. Nothing may be
    /// fetched from a host the host app did not list.
    @Test("an unlisted host is rejected without any request")
    func hostAllowlist() async throws {
        let session = StubURLProtocol.session { _ in .json(#"{"state":"pending"}"#) }
        let client = IssuerPickupClient(allowedHosts: ["issuer.example.com"], session: session)
        await #expect(throws: IssuerPickupClient.Failure.self) {
            try await client.pickup(url: URL(string: "https://evil.example.com/v1/issuance/pickup/t")!)
        }
        #expect(
            StubURLProtocol.recorded(session.stubToken).isEmpty,
            "the rejection must happen before a socket is opened"
        )
    }

    @Test("the allowlist is case-insensitive in both directions")
    func hostCaseFolding() async throws {
        let client = IssuerPickupClient(
            allowedHosts: ["Issuer.Example.COM"], session: readySession()
        )
        let outcome = try await client.pickup(
            url: URL(string: "https://ISSUER.example.com/v1/issuance/pickup/tok")!
        )
        guard case .ready = outcome else {
            Issue.record("expected ready")
            return
        }
    }

    /// A subdomain is a different host. Suffix matching is the classic mistake
    /// here: `issuer.example.com.evil.test` ends with the allowed name.
    @Test("a lookalike host that merely contains the allowed one is rejected")
    func noSuffixMatching() async throws {
        let client = IssuerPickupClient(
            allowedHosts: ["issuer.example.com"], session: readySession()
        )
        for host in [
            "issuer.example.com.evil.test",
            "evil-issuer.example.com",
            "sub.issuer.example.com",
        ] {
            await #expect(throws: IssuerPickupClient.Failure.self) {
                try await client.pickup(url: URL(string: "https://\(host)/v1/issuance/pickup/t")!)
            }
        }
    }

    /// A pickup response carries a signed credential, and the signature is
    /// checked against a key fetched over a link of the same kind, so a plaintext
    /// downgrade is not merely untidy.
    @Test("http is refused even for an allowed host")
    func requiresHTTPS() async throws {
        let session = StubURLProtocol.session { _ in .json(#"{"state":"pending"}"#) }
        let client = IssuerPickupClient(allowedHosts: ["issuer.example.com"], session: session)
        await #expect(throws: IssuerPickupClient.Failure.self) {
            try await client.pickup(url: URL(string: "http://issuer.example.com/v1/issuance/pickup/t")!)
        }
        #expect(StubURLProtocol.recorded(session.stubToken).isEmpty)
    }

    @Test("a server error is a transport failure, not a parse failure")
    func serverError() async throws {
        let session = StubURLProtocol.session { _ in .json("upstream down", status: 503) }
        let client = IssuerPickupClient(allowedHosts: ["issuer.example.com"], session: session)
        do {
            _ = try await client.pickup(
                url: URL(string: "https://issuer.example.com/v1/issuance/pickup/t")!
            )
            Issue.record("expected a failure")
        } catch let failure as IssuerPickupClient.Failure {
            guard case .http(let status) = failure else {
                Issue.record("expected .http, got \(failure)")
                return
            }
            #expect(status == 503)
        }
    }

    @Test("a body that is not a pickup envelope is malformed")
    func malformedBody() async throws {
        let session = StubURLProtocol.session { _ in .json(#"{"unexpected":true}"#) }
        let client = IssuerPickupClient(allowedHosts: ["issuer.example.com"], session: session)
        await #expect(throws: IssuerPickupClient.Failure.self) {
            try await client.pickup(
                url: URL(string: "https://issuer.example.com/v1/issuance/pickup/t")!
            )
        }
    }

    /// `state: ready` with a credential that will not parse must not be treated
    /// as not-ready, which would make a poll loop spin forever on a broken
    /// issuer instead of surfacing the problem.
    @Test("ready with an unparseable credential fails rather than polling forever")
    func readyButUnparseable() async throws {
        let session = StubURLProtocol.session { _ in
            .json(#"{"state":"ready","credential":{"header":{"v":1}}}"#)
        }
        let client = IssuerPickupClient(allowedHosts: ["issuer.example.com"], session: session)
        await #expect(throws: (any Error).self) {
            try await client.pickup(
                url: URL(string: "https://issuer.example.com/v1/issuance/pickup/t")!
            )
        }
    }
}
