// Ask the issuer what became of a passport submission, keyed by the
// packetId the holder generated before it ever sent the packet.
//
// Exists because the submission used to be unrecoverable. The only record
// that one had happened was the response to the POST, held in a sheet's
// @State; dismiss the sheet, background the app, or time out, and the
// holder had no way to find out that the issuer had the packet, no
// notification when an operator approved it, and no retry. Credentials
// were minted on the server that the phone never collected.

import Foundation

/// What the issuer says about one submitted packet.
enum AttestationStatus: Sendable {
    /// Still waiting on an operator decision.
    case pendingReview(reason: String?)
    /// Approved. `pickupUrl` is a freshly-minted collection URL, present
    /// whenever the credential is still collectable.
    case approved(credentialId: String, pickupUrl: String?)
    /// An operator rejected it.
    case rejected(reason: String?)
    /// The issuer has never seen this packetId: the POST did not land.
    /// The caller should offer a resubmit rather than keep waiting.
    case unknownPacket
}

enum AttestationStatusClient {

    private struct Response: Decodable {
        let status: String
        let proofPreVerifiedReason: String?
        let credentialId: String?
        let pickupUrl: String?
        let rejectReason: String?
    }

    /// GET /v1/passport-attestation/by-packet/{packetId}.
    static func status(issuerBaseURL: String, packetId: String) async throws -> AttestationStatus {
        guard var comps = URLComponents(string: issuerBaseURL) else {
            throw NetworkError.http(0, "Bad issuer URL")
        }
        comps.path = "/v1/passport-attestation/by-packet/\(packetId)"
        guard let url = comps.url else { throw NetworkError.http(0, "Bad issuer URL") }
        var req = URLRequest(url: url)
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, response) = try await URLSession.shared.data(for: req)
        guard let http = response as? HTTPURLResponse else { throw NetworkError.http(0, "no response") }
        // A 404 is a real answer, not a failure: the issuer never got the
        // packet. Treat it as such so the caller can act on it.
        if http.statusCode == 404 { return .unknownPacket }
        guard 200..<300 ~= http.statusCode else {
            throw NetworkError.http(http.statusCode, String(data: data, encoding: .utf8) ?? "")
        }
        let body: Response
        do {
            body = try JSONDecoder().decode(Response.self, from: data)
        } catch {
            throw NetworkError.decoding(error)
        }
        switch body.status {
        case "approved":
            return .approved(credentialId: body.credentialId ?? "", pickupUrl: body.pickupUrl)
        case "rejected":
            return .rejected(reason: body.rejectReason)
        default:
            return .pendingReview(reason: body.proofPreVerifiedReason)
        }
    }
}
