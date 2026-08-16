// The issued-credential wire format, as the issuer emits it
// (the issuer backend) and both apps already parse it.
//
// Decode-only on purpose. The SDK never mints a credential, so there is no
// encoder here, and adding one would create a second thing that can produce
// something claiming to be issuer-signed.

import Foundation

struct CredentialEnvelope: Decodable, Sendable {
    let header: Header
    let headerSig: String
    let claims: [String: JSONValue]
    let merkleTree: MerkleTree?
    /// Grows after pickup: the issuer publishes each network's anchor as its
    /// batch lands (ADR-0030), so a freshly picked-up credential often has none
    /// yet and gains them on a re-poll. Absent is normal, not an error.
    var anchor: AnchorDescriptor?

    struct Header: Decodable, Sendable {
        let v: Int
        let alg: String?
        let hash: String?
        let iss: String
        let sub: String
        let iat: Int64
        let exp: Int64?
        let cid: String
        let root: String
        let schema: String
        let allowedNetworks: [String]?
    }

    struct MerkleTree: Decodable, Sendable {
        let sortedKeys: [String]
        let leafHashes: [String]
        let root: String
        let depth: Int
    }

    struct AnchorDescriptor: Decodable, Sendable {
        let v: Int
        let anchors: [AnchorEntry]
    }

    struct AnchorEntry: Decodable, Sendable {
        /// CAIP-2, e.g. `eip155:11155111`.
        let chain: String
        /// The RevocationRegistry that holds this anchor's root.
        let registry: String
        let batchRoot: String
        let batchTxHash: String
        let anchoredAt: Int64
    }

    /// Parse, rejecting anything that is not a decodable envelope.
    static func parse(_ json: String) throws -> CredentialEnvelope {
        guard let data = json.data(using: .utf8) else {
            throw ParseFailure.notUTF8
        }
        return try parse(data)
    }

    static func parse(_ data: Data) throws -> CredentialEnvelope {
        do {
            return try JSONDecoder().decode(CredentialEnvelope.self, from: data)
        } catch {
            throw ParseFailure.malformed(String(describing: error))
        }
    }

    enum ParseFailure: Error, LocalizedError, Sendable {
        case notUTF8
        case malformed(String)

        var errorDescription: String? {
            switch self {
            case .notUTF8: return "Credential payload was not UTF-8"
            case .malformed(let detail): return "Credential payload did not parse: \(detail)"
            }
        }
    }
}
