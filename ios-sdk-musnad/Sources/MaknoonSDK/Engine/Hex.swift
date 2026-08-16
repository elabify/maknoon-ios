import Foundation

/// Hex conversion, deliberately strict.
///
/// The reference app's helper returns an empty `Data` when a string does not
/// parse, which silently turns a malformed cid into `bytes32(0)` and asks the
/// chain a different question than the caller meant. These return nil so a
/// caller has to decide what a bad value means.
enum Hex {

    /// Decode `0x`-prefixed or bare hex. Nil on odd length or a non-hex digit.
    static func decode(_ hex: String) -> Data? {
        let body = hex.hasPrefix("0x") || hex.hasPrefix("0X") ? String(hex.dropFirst(2)) : hex
        guard body.count % 2 == 0 else { return nil }
        var out = Data(capacity: body.count / 2)
        var high: UInt8?
        for scalar in body.unicodeScalars {
            guard let nibble = nibbleValue(scalar) else { return nil }
            if let h = high {
                out.append(h << 4 | nibble)
                high = nil
            } else {
                high = nibble
            }
        }
        return out
    }

    /// Lowercase `0x`-prefixed hex.
    static func encode(_ data: Data) -> String {
        var s = "0x"
        s.reserveCapacity(2 + data.count * 2)
        for byte in data {
            s.append(hexDigits[Int(byte >> 4)])
            s.append(hexDigits[Int(byte & 0x0F)])
        }
        return s
    }

    /// Normalise a hex value to a 32-byte topic (`0x` + 64 lowercase digits),
    /// left-padding short values and keeping the low 32 bytes of long ones.
    /// Log topics are always full words, so comparing raw strings would make
    /// `0x1` and its padded form look different.
    static func topic32(_ hex: String) -> String {
        var body = (hex.hasPrefix("0x") || hex.hasPrefix("0X") ? String(hex.dropFirst(2)) : hex).lowercased()
        if body.count > 64 { body = String(body.suffix(64)) }
        if body.count < 64 { body = String(repeating: "0", count: 64 - body.count) + body }
        return "0x" + body
    }

    /// Parse a `0x`-prefixed quantity (as JSON-RPC returns block numbers and
    /// timestamps). Nil when it does not fit a `UInt64`, rather than wrapping.
    static func quantity(_ hex: String) -> UInt64? {
        let body = hex.hasPrefix("0x") || hex.hasPrefix("0X") ? String(hex.dropFirst(2)) : hex
        guard !body.isEmpty, body.count <= 16 else { return nil }
        var value: UInt64 = 0
        for scalar in body.unicodeScalars {
            guard let nibble = nibbleValue(scalar) else { return nil }
            value = value << 4 | UInt64(nibble)
        }
        return value
    }

    private static let hexDigits = Array("0123456789abcdef")

    private static func nibbleValue(_ scalar: Unicode.Scalar) -> UInt8? {
        switch scalar {
        case "0"..."9": return UInt8(scalar.value - 48)
        case "a"..."f": return UInt8(scalar.value - 87)
        case "A"..."F": return UInt8(scalar.value - 55)
        default: return nil
        }
    }
}
