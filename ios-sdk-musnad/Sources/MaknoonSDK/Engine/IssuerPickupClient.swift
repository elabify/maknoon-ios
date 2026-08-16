// `GET /v1/issuance/pickup/{token}`: fetch a minted credential once the
// issuer's batch has flushed.
//
// The host allowlist is enforced HERE and not only at the facade, because this
// is the type that opens a socket. A pickup URL arrives from a deep link, so
// treating it as trusted input is how a holder gets pointed at someone else's
// issuer. The reference app polls whatever URL it was handed.

import Foundation

struct IssuerPickupClient: Sendable {

    /// Not ready is a normal state for most of a pickup's life (the credential
    /// is minted but its batch has not been anchored), so it is a case here and
    /// not an error. Folding it into a transport failure is what makes a poll
    /// loop treat "still minting" as an outage.
    enum Outcome: Sendable {
        case ready(CredentialEnvelope, rawJSON: String)
        case notReady(estimatedReadyAtSec: Int64?)
    }

    enum Failure: Error, LocalizedError, Sendable {
        case hostNotAllowed(String)
        case notHTTPS(String)
        case badURL
        case transport(String)
        case http(status: Int)
        case malformed(String)

        var errorDescription: String? {
            switch self {
            case .hostNotAllowed(let host):
                return "Issuer host \(host) is not in the configured allowlist"
            case .notHTTPS(let scheme):
                return "Pickup URL scheme \(scheme) is not https"
            case .badURL: return "Pickup URL is not usable"
            case .transport(let m): return "Pickup request failed: \(m)"
            case .http(let status): return "Issuer returned HTTP \(status)"
            case .malformed(let m): return "Issuer pickup response did not parse: \(m)"
            }
        }
    }

    private let allowedHosts: Set<String>
    private let session: URLSession

    /// - Parameter allowedHosts: compared case-insensitively; stored lowercased
    ///   so a host configured as `Issuer.Example.com` still matches.
    init(allowedHosts: Set<String>, session: URLSession = .shared) {
        self.allowedHosts = Set(allowedHosts.map { $0.lowercased() })
        self.session = session
    }

    /// Validate the URL against the allowlist, then fetch.
    ///
    /// https is required. A pickup response carries a signed credential, so a
    /// downgrade to http would let anything on the path substitute one, and the
    /// signature check happens later and against a key fetched over the same
    /// kind of link.
    func pickup(url: URL) async throws -> Outcome {
        guard let scheme = url.scheme?.lowercased() else { throw Failure.badURL }
        guard scheme == "https" else { throw Failure.notHTTPS(scheme) }
        guard let host = url.host?.lowercased() else { throw Failure.badURL }
        guard allowedHosts.contains(host) else { throw Failure.hostNotAllowed(host) }

        var request = URLRequest(url: url)
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw Failure.transport(error.localizedDescription)
        }
        guard let http = response as? HTTPURLResponse else {
            throw Failure.malformed("no HTTP response")
        }
        guard 200..<300 ~= http.statusCode else {
            throw Failure.http(status: http.statusCode)
        }

        struct Envelope: Decodable {
            let state: String
            let credential: JSONValue?
            let estimatedAnchorAt: Int64?
        }
        let envelope: Envelope
        do {
            envelope = try JSONDecoder().decode(Envelope.self, from: data)
        } catch {
            throw Failure.malformed(String(describing: error))
        }

        guard envelope.state == "ready", let credentialValue = envelope.credential else {
            return .notReady(estimatedReadyAtSec: envelope.estimatedAnchorAt)
        }
        // Re-encode the credential sub-object rather than slicing the response
        // text. The stored JSON has to be the credential alone, and a
        // string-range slice of the envelope would depend on the issuer's key
        // order and whitespace.
        let credentialData: Data
        do {
            credentialData = try JSONEncoder().encode(credentialValue)
        } catch {
            throw Failure.malformed("credential could not be re-encoded")
        }
        let parsed = try CredentialEnvelope.parse(credentialData)
        return .ready(parsed, rawJSON: String(decoding: credentialData, as: UTF8.self))
    }
}
