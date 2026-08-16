import Foundation

/// A JSON value the engine can both decode and re-encode without knowing a
/// schema. Needed in two places: JSON-RPC results, whose shape varies per
/// method, and credential claim values, which are issuer-defined.
///
/// `Codable` by hand rather than via `Any`, so a value survives a decode and
/// re-encode. `IssuerPickupClient` re-encodes the credential sub-object out of
/// the pickup envelope in order to store it, which is exactly the path where a
/// lossy round trip would matter.
///
/// Integers are their own case, tried before `Double`. Collapsing every number
/// to a `Double` is the usual shortcut and it silently rounds anything above
/// 2^53, so an issuer claim carrying a long numeric identifier would come back
/// off by one with nothing in the type system objecting. Key ORDER is still not
/// preserved (a Swift dictionary has none), which is safe here only because
/// signatures are checked against re-canonicalised bytes rather than the stored
/// text; a format that signed raw bytes could not use this type.
enum JSONValue: Codable, Hashable, Sendable {
    case null
    case bool(Bool)
    case integer(Int64)
    case number(Double)
    case string(String)
    case array([JSONValue])
    case object([String: JSONValue])

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let v = try? container.decode(Bool.self) {
            self = .bool(v)
        } else if let v = try? container.decode(Int64.self) {
            self = .integer(v)
        } else if let v = try? container.decode(Double.self) {
            self = .number(v)
        } else if let v = try? container.decode(String.self) {
            self = .string(v)
        } else if let v = try? container.decode([JSONValue].self) {
            self = .array(v)
        } else if let v = try? container.decode([String: JSONValue].self) {
            self = .object(v)
        } else {
            throw DecodingError.dataCorruptedError(
                in: container, debugDescription: "Unrecognised JSON value"
            )
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .null: try container.encodeNil()
        case .bool(let v): try container.encode(v)
        case .integer(let v): try container.encode(v)
        case .number(let v): try container.encode(v)
        case .string(let v): try container.encode(v)
        case .array(let v): try container.encode(v)
        case .object(let v): try container.encode(v)
        }
    }
}
