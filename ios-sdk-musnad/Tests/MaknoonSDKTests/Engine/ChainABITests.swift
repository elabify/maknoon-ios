import Foundation
import Testing

@testable import MaknoonSDK

@Suite("ABI encode and decode")
struct ChainABITests {

    // MARK: - encode

    @Test("uint word is right-aligned in 32 bytes")
    func word() {
        #expect(Hex.encode(ChainABI.word(0)) == "0x" + String(repeating: "0", count: 64))
        #expect(
            Hex.encode(ChainABI.word(0x20))
                == "0x0000000000000000000000000000000000000000000000000000000000000020"
        )
        #expect(
            Hex.encode(ChainABI.word(UInt64.max))
                == "0x000000000000000000000000000000000000000000000000ffffffffffffffff"
        )
    }

    /// Fixed `bytesN` is LEFT-aligned, the opposite of `uint`. Getting this
    /// backwards produces a well-formed call about a different credential.
    @Test("bytes32 is left-aligned and short values are right-padded")
    func bytes32Alignment() {
        #expect(
            ChainABI.bytes32(hex: "0xab").map(Hex.encode)
                == "0xab00000000000000000000000000000000000000000000000000000000000000"
        )
        let full = String(repeating: "11", count: 32)
        #expect(ChainABI.bytes32(hex: "0x" + full).map(Hex.encode) == "0x" + full)
    }

    /// The guard that matters most in this file. The reference app's helper
    /// returns an empty `Data` for unparseable hex, which becomes `bytes32(0)`:
    /// the chain then answers a well-formed `isRevoked` about credential zero and
    /// says "not revoked". Nil forces the caller to decide.
    @Test("bytes32 refuses malformed hex instead of encoding zero")
    func bytes32RejectsMalformed() {
        #expect(ChainABI.bytes32(hex: "0xzz") == nil)
        #expect(ChainABI.bytes32(hex: "0xabc") == nil, "odd digit count")
        #expect(ChainABI.bytes32(hex: "not hex at all") == nil)
        // And specifically NOT the zero word.
        #expect(ChainABI.bytes32(hex: "0xzz")?.allSatisfy { $0 == 0 } != true)
    }

    @Test("dynamic string tail is length plus padded bytes")
    func stringTail() {
        let tail = ChainABI.stringTail("abc")
        #expect(tail.count == 64, "one length word plus one padded data word")
        #expect(Hex.encode(tail.prefix(32)).hasSuffix("03"))
        #expect(Hex.encode(tail.suffix(32)).hasPrefix("0x616263"))

        // Exactly one word of data needs no padding word.
        #expect(ChainABI.stringTail(String(repeating: "x", count: 32)).count == 64)
        // 33 bytes spills into a second data word.
        #expect(ChainABI.stringTail(String(repeating: "x", count: 33)).count == 96)
        #expect(ChainABI.stringTail("").count == 32)
    }

    /// The whole `isActive(string)` calldata, so the head offset and the tail are
    /// checked together rather than each in isolation.
    @Test("isActive calldata is selector, offset, then the string tail")
    func fullCall() {
        let did = "did:elabify:sepolia:issuer:musnad"
        let call = ChainABI.selector("isActive(string)")
            + ChainABI.word(0x20)
            + ChainABI.stringTail(did)
        #expect(Hex.encode(call.prefix(4)) == "0xc8902a21")
        #expect(ChainABI.decodeUInt(Hex.encode(call.dropFirst(4).prefix(32))) == 0x20)
        // 33 bytes of DID: one length word plus two data words.
        #expect(call.count == 4 + 32 + 32 + 64)
    }

    // MARK: - decode

    @Test("bool decode reads the whole word")
    func decodeBool() {
        let zero = "0x" + String(repeating: "0", count: 64)
        #expect(ChainABI.decodeBool(zero) == false)
        #expect(ChainABI.decodeBool(String(zero.dropLast()) + "1") == true)
        // A non-zero byte anywhere in the word counts. A malformed node that
        // sets a high byte must not read as false.
        #expect(ChainABI.decodeBool("0x01" + String(repeating: "0", count: 62)) == true)
        #expect(ChainABI.decodeBool("0x") == nil, "short result is unknown, not false")
        #expect(ChainABI.decodeBool("0xnothex") == nil)
    }

    @Test("uint decode refuses values that do not fit")
    func decodeUInt() {
        #expect(ChainABI.decodeUInt("0x" + String(repeating: "0", count: 63) + "5") == 5)
        // 2^64: the low 8 bytes are zero but the value is not, so truncating
        // would report zero.
        let tooBig = "0x" + String(repeating: "0", count: 47) + "1" + String(repeating: "0", count: 16)
        #expect(ChainABI.decodeUInt(tooBig) == nil)
    }

    @Test("first-bytes decode follows the head offset")
    func decodeFirstBytes() {
        // A `(bytes, bytes)` return: two offsets, then the first value.
        let payload = Data(repeating: 0xAA, count: 5)
        var encoded = ChainABI.word(0x40)          // offset of the first bytes
        encoded += ChainABI.word(0x80)             // offset of the second
        encoded += ChainABI.word(UInt64(payload.count))
        encoded += payload + Data(repeating: 0, count: 27)
        #expect(ChainABI.decodeFirstBytes(Hex.encode(encoded)) == payload)
    }

    /// A hostile RPC can put anything in an offset or length word. Each of these
    /// would be an out-of-bounds read or an integer overflow if the decode
    /// trusted the word.
    @Test("first-bytes decode survives hostile offsets and lengths")
    func decodeFirstBytesHostile() {
        let huge = String(repeating: "f", count: 64)
        #expect(ChainABI.decodeFirstBytes("0x" + huge) == nil, "offset beyond the payload")

        // A plausible offset with a length that runs past the end.
        var overlong = ChainABI.word(0x20)
        overlong += ChainABI.word(1_000_000)
        overlong += Data(repeating: 0x01, count: 4)
        #expect(ChainABI.decodeFirstBytes(Hex.encode(overlong)) == nil)

        // Length exactly at the boundary is legitimate and must still work, so
        // the bound is not simply "reject anything large".
        var exact = ChainABI.word(0x20)
        exact += ChainABI.word(4)
        exact += Data([1, 2, 3, 4])
        #expect(ChainABI.decodeFirstBytes(Hex.encode(exact)) == Data([1, 2, 3, 4]))

        #expect(ChainABI.decodeFirstBytes("0x") == nil)
    }
}

@Suite("Hex")
struct HexTests {

    @Test("round trip")
    func roundTrip() {
        let data = Data([0x00, 0x01, 0x7F, 0x80, 0xFF])
        #expect(Hex.decode(Hex.encode(data)) == data)
        #expect(Hex.encode(Data()) == "0x")
        #expect(Hex.decode("0x") == Data())
    }

    @Test("accepts bare and prefixed, mixed case")
    func prefixes() {
        #expect(Hex.decode("ABcd") == Data([0xAB, 0xCD]))
        #expect(Hex.decode("0XABcd") == Data([0xAB, 0xCD]))
    }

    /// Strict on purpose. A lenient decoder turns a typo into a shorter value
    /// that still encodes fine, which is how a wrong credential gets queried.
    @Test("rejects odd length and non-hex")
    func strict() {
        #expect(Hex.decode("abc") == nil)
        #expect(Hex.decode("0xgg") == nil)
        #expect(Hex.decode("12 34") == nil)
        #expect(Hex.decode("0x12,34") == nil)
    }

    @Test("topic32 pads and truncates to a full word")
    func topic32() {
        #expect(Hex.topic32("0x1") == "0x" + String(repeating: "0", count: 63) + "1")
        let long = String(repeating: "a", count: 70)
        #expect(Hex.topic32("0x" + long) == "0x" + String(repeating: "a", count: 64))
        #expect(Hex.topic32("0xAB") == "0x" + String(repeating: "0", count: 62) + "ab")
    }

    @Test("quantity parses RPC hex and refuses overflow")
    func quantity() {
        #expect(Hex.quantity("0x0") == 0)
        #expect(Hex.quantity("0xa8231") == 688_689, "the Pharos Atlantic chain id")
        #expect(Hex.quantity("0x" + String(repeating: "f", count: 16)) == UInt64.max)
        #expect(Hex.quantity("0x" + String(repeating: "f", count: 17)) == nil)
        #expect(Hex.quantity("0x") == nil)
        #expect(Hex.quantity("0xzz") == nil)
    }
}
