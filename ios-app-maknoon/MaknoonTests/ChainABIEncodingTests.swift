import XCTest
@testable import Maknoon

// The registry-call encoding, pinned against values produced OUTSIDE this
// codebase (`cast keccak` / `cast sig` from foundry). Self-generated fixtures
// would be no evidence at all here: a wrong selector does not error, it reaches a
// different function or reverts in a way that reads as an unreachable chain.
//
// Written while building the iOS SDK's own copy of this encoder
// (ios-sdk-musnad), which is how the malformed-hex defect below was found.
// Both implementations are now pinned to the same external vectors, so they
// cannot drift apart in opposite directions while both exist.
final class ChainABIEncodingTests: XCTestCase {

    private func hex(_ d: Data) -> String {
        "0x" + d.map { String(format: "%02x", $0) }.joined()
    }

    // MARK: - selectors and hashes, against cast

    func testSelectorsMatchCastSig() {
        XCTAssertEqual(hex(ChainABI.selector("isActive(string)")), "0xc8902a21")
        XCTAssertEqual(hex(ChainABI.selector("isRevoked(string,bytes32)")), "0xe6b77dd5")
        XCTAssertEqual(hex(ChainABI.selector("getIssuerPubkey(string)")), "0x4b5300cc")
        XCTAssertEqual(hex(ChainABI.selector("isValidAt(bytes32,uint64)")), "0x83099460")
        XCTAssertEqual(
            hex(ChainABI.selector("isRootRecent(string,bytes32,uint256)")), "0x718a1253")
    }

    func testEventTopicsMatchCastKeccak() {
        XCTAssertEqual(
            ChainABI.keccakHex("RootUpdated(string,string,bytes32,uint256,uint256)"),
            "0x36bece0cd2c218f18381c4e10c3cb49c4bb3f2d177de6933936398e7f4bdfde6")
        XCTAssertEqual(
            ChainABI.keccakHex("did:elabify:sepolia:issuer:musnad"),
            "0x7297c8c60190eea7428c25d34de74969ea8f3e28412c29f53dec11f509009aec")
    }

    // MARK: - word alignment

    func testUintWordIsRightAligned() {
        XCTAssertEqual(
            hex(ChainABI.word(0x20)),
            "0x0000000000000000000000000000000000000000000000000000000000000020")
    }

    /// Fixed `bytesN` is LEFT-aligned, the opposite of `uint`. Getting it
    /// backwards produces a well-formed call about a different credential.
    func testBytes32IsLeftAligned() {
        XCTAssertEqual(
            hex(ChainABI.bytes32(hex: "0xab")),
            "0xab00000000000000000000000000000000000000000000000000000000000000")
        let full = String(repeating: "11", count: 32)
        XCTAssertEqual(hex(ChainABI.bytes32(hex: "0x" + full)), "0x" + full)
    }

    func testStringTailIsLengthThenPaddedBytes() {
        let tail = ChainABI.stringTail("abc")
        XCTAssertEqual(tail.count, 64)
        XCTAssertTrue(hex(tail.suffix(32)).hasPrefix("0x616263"))
        XCTAssertEqual(ChainABI.stringTail(String(repeating: "x", count: 32)).count, 64)
        XCTAssertEqual(ChainABI.stringTail(String(repeating: "x", count: 33)).count, 96)
    }

    // MARK: - the malformed-hex guard

    /// A credential id that is not hex must NOT encode as `bytes32(0)`.
    ///
    /// This is reachable from untrusted input. In the verify-other flow the cid
    /// comes from a scanned presentation or badge, so it is whatever the person
    /// holding the QR chose. With a zero word the chain is asked a perfectly
    /// well-formed `isRevoked(did, 0x00..00)`, the registry has no such
    /// credential, and it answers false, which the app renders as "not revoked"
    /// with a green tier. Nothing errors and nothing looks wrong.
    func testMalformedCredentialIdDoesNotEncodeAsZero() {
        for bad in ["not-hex", "0xzz", "0xabc", "hello world", ""] {
            let word = ChainABI.bytes32Checked(hex: bad)
            XCTAssertNil(word, "expected nil for \(bad.isEmpty ? "<empty>" : bad)")
        }
        // Valid hex still encodes, so the guard is not simply rejecting
        // everything.
        XCTAssertNotNil(ChainABI.bytes32Checked(hex: "0x" + String(repeating: "1", count: 64)))
        XCTAssertNotNil(ChainABI.bytes32Checked(hex: "0xab"))

        // And the hazard, pinned rather than described. The unchecked encoder is
        // still here for callers whose input is not attacker-supplied, and this
        // records exactly what it does with input that is: a zero word, which the
        // registry answers "not revoked" about.
        XCTAssertEqual(ChainABI.bytes32(hex: "not-hex"), Data(repeating: 0, count: 32),
                       "the unchecked encoder still yields the zero word; that is why the "
                       + "checked one exists and why the verifier must use it")
    }

    /// The decoded value must be exactly what a checked encode produced, so the
    /// guard did not change the encoding for well-formed input.
    func testCheckedEncodeAgreesWithTheUncheckedOneForValidHex() {
        for good in ["0xab", "0x" + String(repeating: "7", count: 64), "abcd"] {
            XCTAssertEqual(ChainABI.bytes32Checked(hex: good), ChainABI.bytes32(hex: good))
        }
    }

    // MARK: - hostile return data

    /// Offsets and lengths in return data are whatever the RPC sent, and the RPC
    /// endpoint is user-configurable. Each of these is an out-of-range read or an
    /// integer trap if the decoder trusts the word.
    func testDecodeFirstBytesSurvivesHostileOffsets() {
        XCTAssertNil(ChainABI.decodeFirstBytes("0x" + String(repeating: "f", count: 64)),
                     "an offset of 2^256-1 must not be trusted")

        var overlong = ChainABI.word(0x20)
        overlong += ChainABI.word(1_000_000)
        overlong += Data(repeating: 0x01, count: 4)
        XCTAssertNil(ChainABI.decodeFirstBytes(hex(overlong)),
                     "a length past the end of the payload must not be trusted")

        XCTAssertNil(ChainABI.decodeFirstBytes("0x"))
    }

    /// A length exactly at the boundary is legitimate, so the bound is not
    /// "reject anything large".
    func testDecodeFirstBytesAcceptsExactBoundary() {
        var exact = ChainABI.word(0x20)
        exact += ChainABI.word(4)
        exact += Data([1, 2, 3, 4])
        XCTAssertEqual(ChainABI.decodeFirstBytes(hex(exact)), Data([1, 2, 3, 4]))
    }

    func testDecodeFirstBytesFollowsTheHeadOffset() {
        let payload = Data(repeating: 0xAA, count: 5)
        var encoded = ChainABI.word(0x40)
        encoded += ChainABI.word(0x80)
        encoded += ChainABI.word(UInt64(payload.count))
        encoded += payload + Data(repeating: 0, count: 27)
        XCTAssertEqual(ChainABI.decodeFirstBytes(hex(encoded)), payload)
    }

    func testDecodeBoolReadsTheWholeWord() {
        let zero = "0x" + String(repeating: "0", count: 64)
        XCTAssertEqual(ChainABI.decodeBool(zero), false)
        XCTAssertEqual(ChainABI.decodeBool(String(zero.dropLast()) + "1"), true)
        XCTAssertEqual(ChainABI.decodeBool("0x01" + String(repeating: "0", count: 62)), true)
        XCTAssertNil(ChainABI.decodeBool("0x"), "a short result is unknown, not false")
    }

    // MARK: - topic normalisation

    func testTopic32PadsAndTruncates() {
        XCTAssertEqual(ChainABI.topic32("0x1"), "0x" + String(repeating: "0", count: 63) + "1")
        XCTAssertEqual(
            ChainABI.topic32("0x" + String(repeating: "a", count: 70)),
            "0x" + String(repeating: "a", count: 64))
        XCTAssertEqual(ChainABI.topic32("0xAB"), "0x" + String(repeating: "0", count: 62) + "ab")
    }
}
