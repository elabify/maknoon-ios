import Foundation
import Testing

@testable import MaknoonSDK

@Suite("Credential envelope")
struct CredentialEnvelopeTests {

    private static let minimal = """
    {"header":{"v":1,"alg":"ML-DSA-65","hash":"RPO-256","iss":"did:iss","sub":"did:sub",\
    "iat":1700000000,"exp":null,"cid":"0xabc","root":"0xdead","schema":"s"},\
    "headerSig":"0xbeef","claims":{}}
    """

    @Test("a minimal envelope parses and optional members stay absent")
    func minimal() throws {
        let envelope = try CredentialEnvelope.parse(Self.minimal)
        #expect(envelope.header.cid == "0xabc")
        #expect(envelope.header.exp == nil)
        #expect(envelope.header.allowedNetworks == nil)
        #expect(envelope.merkleTree == nil)
        // Absent is the NORMAL state right after pickup: anchors arrive as each
        // network's batch lands, so an absent anchor is not a defect.
        #expect(envelope.anchor == nil)
    }

    @Test("anchors parse with their chain, registry, root and transaction")
    func anchors() throws {
        let json = """
        {"header":{"v":1,"iss":"did:iss","sub":"did:sub","iat":1,"cid":"0xa","root":"0xr","schema":"s",\
        "allowedNetworks":["eip155:11155111","eip155:84532"]},\
        "headerSig":"0xs","claims":{"a":1},\
        "anchor":{"v":1,"anchors":[\
        {"chain":"eip155:11155111","registry":"0xreg","batchRoot":"0xroot","batchTxHash":"0xtx","anchoredAt":99}]}}
        """
        let envelope = try CredentialEnvelope.parse(json)
        let anchor = try #require(envelope.anchor?.anchors.first)
        #expect(anchor.chain == "eip155:11155111")
        #expect(anchor.registry == "0xreg")
        #expect(anchor.batchRoot == "0xroot")
        #expect(anchor.batchTxHash == "0xtx")
        #expect(anchor.anchoredAt == 99)
        #expect(envelope.header.allowedNetworks == ["eip155:11155111", "eip155:84532"])
    }

    /// A missing required header field must FAIL. Defaulting `iss` to an empty
    /// string would produce an envelope that looks parsed and whose issuer reads
    /// as nobody, which every downstream check would then treat as unknown rather
    /// than as malformed.
    @Test("a missing required header field is a parse failure")
    func missingRequiredField() {
        let noIssuer = Self.minimal.replacingOccurrences(of: #""iss":"did:iss","#, with: "")
        #expect(throws: CredentialEnvelope.ParseFailure.self) {
            try CredentialEnvelope.parse(noIssuer)
        }
        #expect(throws: CredentialEnvelope.ParseFailure.self) {
            try CredentialEnvelope.parse("{}")
        }
        #expect(throws: CredentialEnvelope.ParseFailure.self) {
            try CredentialEnvelope.parse("not json")
        }
    }

    /// `iat` and `exp` are epoch seconds beyond 2038, so they must be 64-bit. A
    /// 32-bit field would wrap a 2040 expiry into the past and read as expired.
    @Test("timestamps are 64-bit")
    func wideTimestamps() throws {
        let json = Self.minimal
            .replacingOccurrences(of: #""iat":1700000000"#, with: #""iat":4000000000"#)
            .replacingOccurrences(of: #""exp":null"#, with: #""exp":4102444800"#)
        let envelope = try CredentialEnvelope.parse(json)
        #expect(envelope.header.iat == 4_000_000_000)
        #expect(envelope.header.exp == 4_102_444_800)
    }

    @Test("claim values of every JSON shape survive")
    func claimShapes() throws {
        let json = """
        {"header":{"v":1,"iss":"did:iss","sub":"did:sub","iat":1,"cid":"0xa","root":"0xr","schema":"s"},\
        "headerSig":"0xs","claims":{"text":"x","int":42,"float":1.5,"flag":true,"nil":null,\
        "list":[1,"two"],"nested":{"a":{"b":1}}}}
        """
        let claims = try CredentialEnvelope.parse(json).claims
        #expect(claims["text"] == .string("x"))
        #expect(claims["int"] == .integer(42), "an integer must not become a Double")
        #expect(claims["float"] == .number(1.5))
        #expect(claims["flag"] == .bool(true))
        #expect(claims["nil"] == .null)
        #expect(claims["list"] == .array([.integer(1), .string("two")]))
    }

    /// The store round-trips the credential through `JSONValue`, so a claim
    /// integer above 2^53 has to survive. Collapsing every number to `Double`
    /// would round a long numeric identifier by one with nothing complaining.
    @Test("an integer above 2^53 keeps its exact value")
    func largeIntegerPrecision() throws {
        let big: Int64 = 9_007_199_254_740_993
        let json = """
        {"header":{"v":1,"iss":"did:iss","sub":"did:sub","iat":1,"cid":"0xa","root":"0xr","schema":"s"},\
        "headerSig":"0xs","claims":{"id":\(big)}}
        """
        let claims = try CredentialEnvelope.parse(json).claims
        #expect(claims["id"] == .integer(big))
        // And it re-encodes exactly, which is the path the store actually takes.
        let reencoded = try JSONEncoder().encode(claims["id"]!)
        #expect(String(decoding: reencoded, as: UTF8.self) == "9007199254740993")
        #expect(Int64(Double(big)) != big, "the guard is meaningful: Double cannot hold this")
    }

    /// Byte input that is not valid UTF-8 fails at the JSON decode, reported as
    /// `malformed`. The `notUTF8` case belongs to the `String` overload, where
    /// the conversion happens before the decoder sees anything, so asserting the
    /// specific case here would be asserting the wrong one.
    @Test("a non-UTF-8 byte payload is malformed")
    func invalidUTF8Bytes() {
        do {
            _ = try CredentialEnvelope.parse(Data([0xFF, 0xFE, 0xFD]))
            Issue.record("expected a throw")
        } catch let failure as CredentialEnvelope.ParseFailure {
            guard case .malformed = failure else {
                Issue.record("expected malformed, got \(failure)")
                return
            }
        } catch {
            Issue.record("unexpected error \(error)")
        }
    }
}
