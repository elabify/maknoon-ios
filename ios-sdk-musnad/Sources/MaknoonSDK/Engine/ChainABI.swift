import Foundation

/// The slice of ABI encoding the read-only registry calls need, and nothing more.
///
/// Selectors are derived from the exact Solidity signature at call time rather
/// than pasted in as constants. A pasted selector is unverifiable at the call
/// site: a reader cannot tell `0xc8902a21` from a typo, and the compiler will
/// never notice if the on-chain signature changes. `Keccak256Tests` pins the
/// derived values against `cast sig`, so the derivation is checked once and the
/// call sites stay readable.
enum ChainABI {

    /// `keccak256(signature)[0..<4]`.
    static func selector(_ signature: String) -> Data {
        Keccak256.hash(signature).prefix(4)
    }

    /// A 32-byte word holding `value`, right-aligned, as `uint`/offsets are encoded.
    static func word(_ value: UInt64) -> Data {
        var out = Data(repeating: 0, count: 24)
        withUnsafeBytes(of: value.bigEndian) { out.append(contentsOf: $0) }
        return out
    }

    /// A `bytes32` from hex.
    ///
    /// Nil rather than zero-padded garbage when the hex does not parse. A cid
    /// that fails to decode must not become `bytes32(0)`: the chain would
    /// answer a well-formed question about a different credential, and
    /// `isRevoked` would come back false, reading as "not revoked".
    ///
    /// Short values are right-padded because fixed `bytesN` is left-aligned in
    /// its word, which is the opposite of how `uint` is padded.
    static func bytes32(hex: String) -> Data? {
        guard let d = Hex.decode(hex) else { return nil }
        if d.count >= 32 { return d.prefix(32) }
        return d + Data(repeating: 0, count: 32 - d.count)
    }

    /// The tail of a dynamic `string`: length word, then UTF-8 bytes padded to
    /// a word boundary.
    static func stringTail(_ s: String) -> Data {
        let bytes = Data(s.utf8)
        let padding = (32 - bytes.count % 32) % 32
        return word(UInt64(bytes.count)) + bytes + Data(repeating: 0, count: padding)
    }

    /// Decode a `bool` return: the word is non-zero.
    static func decodeBool(_ hexResult: String) -> Bool? {
        guard let d = Hex.decode(hexResult), d.count >= 32 else { return nil }
        return d.suffix(32).contains { $0 != 0 }
    }

    /// Decode a `uint256` return, narrowed to `UInt64`.
    ///
    /// Nil when the value does not fit, rather than truncating. Every caller
    /// here reads an epoch or a timestamp, so a value above 2^64 means the
    /// decode is wrong, not that the number is large.
    static func decodeUInt(_ hexResult: String) -> UInt64? {
        guard let d = Hex.decode(hexResult), d.count >= 32 else { return nil }
        let word = d.suffix(32)
        guard word.prefix(24).allSatisfy({ $0 == 0 }) else { return nil }
        return word.suffix(8).reduce(UInt64(0)) { $0 << 8 | UInt64($1) }
    }

    /// Decode the first `bytes` value of a return whose head is a list of
    /// offsets (`getIssuerPubkey` returns `(bytes, bytes)`; the ML-DSA key is
    /// the first).
    static func decodeFirstBytes(_ hexResult: String) -> Data? {
        guard let d = Hex.decode(hexResult), d.count >= 32 else { return nil }
        guard let offset = wordAsInt(d, at: 0) else { return nil }
        guard let length = wordAsInt(d, at: offset) else { return nil }
        let start = offset + 32
        // Overflow-safe: `length` came from a 32-byte word, and a hostile RPC
        // can make it enormous, so this must not be `start + length`.
        guard length <= d.count - start else { return nil }
        return d.subdata(in: start..<(start + length))
    }

    /// A word read as a byte offset/length, rejecting anything that cannot be
    /// one (out of range, or wider than 8 bytes).
    private static func wordAsInt(_ d: Data, at index: Int) -> Int? {
        guard index >= 0, d.count >= index + 32 else { return nil }
        let word = d.subdata(in: index..<(index + 32))
        guard word.prefix(24).allSatisfy({ $0 == 0 }) else { return nil }
        let value = word.suffix(8).reduce(UInt64(0)) { $0 << 8 | UInt64($1) }
        guard value <= UInt64(Int.max) else { return nil }
        return Int(value)
    }
}
