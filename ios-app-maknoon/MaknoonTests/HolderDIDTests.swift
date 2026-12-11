// The holder DID lost its inert network token (sepolia -> key). Credentials
// issued before that carry the old token inside an ML-DSA-signed header that
// can never be rewritten, so matching MUST ignore the token and compare the key
// fingerprint. These tests pin that, and pin that it did not become permissive.

import XCTest
@testable import Maknoon

final class HolderDIDTests: XCTestCase {
    private let fp = "a269a3ed05270fa63146c29a08f3306fa23d9ddf"
    private var legacy: String { "did:elabify:sepolia:holder:0x" + fp }
    private var current: String { "did:elabify:key:holder:0x" + fp }

    func testNewDerivationUsesChainIndependentToken() {
        XCTAssertEqual(HolderDID.prefix, "did:elabify:key:holder:0x")
    }

    func testLegacyCredentialStillMatchesItsHolder() {
        XCTAssertTrue(HolderDID.same(legacy, current), "a pre-rename credential must not orphan")
        XCTAssertTrue(HolderDID.same(current, legacy))
    }

    func testAnyFutureTokenAlsoMatches() {
        XCTAssertTrue(HolderDID.same("did:elabify:base:holder:0x" + fp, current))
    }

    func testDifferentFingerprintNeverMatches() {
        let other = "did:elabify:key:holder:0x" + String(repeating: "b", count: 40)
        XCTAssertFalse(HolderDID.same(current, other))
        XCTAssertFalse(HolderDID.same(legacy, other))
    }

    func testIssuerDidsKeepComparingStrictly() {
        // Issuer DIDs DO carry a meaningful chain, so they must not be relaxed.
        XCTAssertFalse(HolderDID.same("did:elabify:sepolia:issuer:examplebank",
                                      "did:elabify:base:issuer:examplebank"))
        XCTAssertTrue(HolderDID.same("did:elabify:sepolia:issuer:examplebank",
                                     "did:elabify:sepolia:issuer:examplebank"))
    }

    func testMalformedFingerprintFallsBackToExactEquality() {
        XCTAssertNil(HolderDID.fingerprint("did:elabify:key:holder:0xabc"))
        XCTAssertFalse(HolderDID.same("did:elabify:key:holder:0xabc",
                                      "did:elabify:sepolia:holder:0xabc"))
    }

    func testNilsNeverMatch() {
        XCTAssertFalse(HolderDID.same(nil, current))
        XCTAssertFalse(HolderDID.same(nil, nil))
    }
}
