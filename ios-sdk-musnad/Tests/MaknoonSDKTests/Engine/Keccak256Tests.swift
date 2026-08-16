import Foundation
import Testing

@testable import MaknoonSDK

/// Keccak-256 against values produced OUTSIDE this codebase.
///
/// Every digest and selector here came from `cast keccak` / `cast sig`
/// (foundry), not from this implementation. That distinction is the whole point:
/// a self-generated fixture would pass just as happily for SHA3-256, whose only
/// difference is a padding byte, and the resulting selectors would match nothing
/// on chain while every test stayed green.
@Suite("Keccak-256")
struct Keccak256Tests {

    private func hex(_ s: String) -> String { Hex.encode(Keccak256.hash(s)) }

    @Test("empty input")
    func empty() {
        #expect(hex("") == "0xc5d2460186f7233c927e7db2dcc703c0e500b653ca82273b7bfad8045d85a470")
    }

    @Test("short inputs")
    func short() {
        #expect(hex("abc") == "0x4e03657aea45a94fc7d47ba826c8d667c0d1e6e33a64a036ec44f58fa12d6c45")
        #expect(
            hex("The quick brown fox jumps over the lazy dog")
                == "0x4d741b6f1eb29cb2a9b9911c82f56fa8d73b04959d3d9d222895df6c0b28aa15"
        )
    }

    /// The three padding edge cases, which is where a hand-written sponge
    /// actually breaks. The rate is 136 bytes, so 135 puts the 0x01 domain byte
    /// and the 0x80 terminator in the SAME byte (they must be OR-ed, not
    /// written twice), 136 needs a whole extra all-padding block, and 137 starts
    /// a fresh block with one byte in it.
    @Test("padding boundaries at rate-1, rate, rate+1")
    func paddingBoundaries() {
        #expect(
            hex(String(repeating: "a", count: 135))
                == "0x34367dc248bbd832f4e3e69dfaac2f92638bd0bbd18f2912ba4ef454919cf446"
        )
        #expect(
            hex(String(repeating: "a", count: 136))
                == "0xa6c4d403279fe3e0af03729caada8374b5ca54d8065329a3ebcaeb4b60aa386e"
        )
        #expect(
            hex(String(repeating: "a", count: 137))
                == "0xd869f639c7046b4929fc92a4d988a8b22c55fbadb802c0c66ebcd484f1915f39"
        )
    }

    @Test("multi-block absorb")
    func multiBlock() {
        #expect(
            hex(String(repeating: "a", count: 200))
                == "0x96ea54061def936c4be90b518992fdc6f12f535068a256229aca54267b4d084d"
        )
    }

    /// Not SHA3-256. Guards the one-byte difference that would otherwise be
    /// invisible: SHA3-256 of the empty string is
    /// a7ffc6f8bf1ed76651c14756a061d662f580ff4de43b49fa82d80a4b80f8434a.
    @Test("is Keccak, not SHA3")
    func notSHA3() {
        #expect(hex("") != "0xa7ffc6f8bf1ed76651c14756a061d662f580ff4de43b49fa82d80a4b80f8434a")
    }

    /// The selectors the registry reads actually send, each cross-checked with
    /// `cast sig`. These are the values that decide whether a call reaches the
    /// intended function at all: a wrong selector does not error, it hits a
    /// different function or falls through to a revert that reads as an
    /// unreachable chain.
    @Test("registry selectors match cast sig")
    func selectors() {
        #expect(Hex.encode(ChainABI.selector("isActive(string)")) == "0xc8902a21")
        #expect(Hex.encode(ChainABI.selector("isRevoked(string,bytes32)")) == "0xe6b77dd5")
        #expect(Hex.encode(ChainABI.selector("getIssuerPubkey(string)")) == "0x4b5300cc")
        #expect(Hex.encode(ChainABI.selector("isValidAt(bytes32,uint64)")) == "0x83099460")
        #expect(Hex.encode(ChainABI.selector("isRootRecent(string,bytes32,uint256)")) == "0x718a1253")
    }

    /// The `RootUpdated` topic0 and an indexed-string topic1, both from
    /// `cast keccak`. `rootCurrent` is decided by matching these, so a wrong
    /// hash makes a genuinely anchored root read as never published.
    @Test("RootUpdated event topics")
    func eventTopics() {
        #expect(
            Hex.encode(Keccak256.hash("RootUpdated(string,string,bytes32,uint256,uint256)"))
                == "0x36bece0cd2c218f18381c4e10c3cb49c4bb3f2d177de6933936398e7f4bdfde6"
        )
        #expect(
            Hex.encode(Keccak256.hash("did:elabify:sepolia:issuer:musnad"))
                == "0x7297c8c60190eea7428c25d34de74969ea8f3e28412c29f53dec11f509009aec"
        )
    }

    @Test("digest is always 32 bytes")
    func digestLength() {
        for n in [0, 1, 31, 32, 33, 135, 136, 137, 271, 272, 1000] {
            #expect(Keccak256.hash(Data(repeating: 0x5A, count: n)).count == 32)
        }
    }
}
