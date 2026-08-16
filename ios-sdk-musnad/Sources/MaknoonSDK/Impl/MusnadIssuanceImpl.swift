import Foundation

/// ``MusnadIssuance`` over the issuer pickup client and the SDK's credential
/// store.
///
/// The pickup half is wired. The e-passport half depends on the NFC chip reader
/// and CSCA passive-authentication code that lives in the reference app; it
/// throws until that reader is extracted.
struct MusnadIssuanceImpl: MusnadIssuance {

    let config: MaknoonConfig
    let store: CredentialStoreHandle
    /// Injected so the pickup path is testable without a network. A default
    /// of `.shared` keeps the production construction unchanged.
    var session: URLSession = .shared

    func resolvePickup(url: URL) async throws -> IssuancePreview {
        let client = IssuerPickupClient(allowedHosts: config.allowedIssuerHosts, session: session)
        let outcome: IssuerPickupClient.Outcome
        do {
            outcome = try await client.pickup(url: url)
        } catch let failure as IssuerPickupClient.Failure {
            switch failure {
            // A rejected host or scheme is a validation failure, not a network
            // one. A polling caller must stop, and reporting it as `network`
            // would make it retry a link it will never be allowed to fetch.
            case .hostNotAllowed, .notHTTPS, .badURL:
                throw MaknoonError.invalidRequest(failure.localizedDescription)
            case .malformed:
                throw MaknoonError.invalidRequest(failure.localizedDescription)
            case .transport, .http:
                throw MaknoonError.network(failure.localizedDescription)
            }
        } catch let parse as CredentialEnvelope.ParseFailure {
            throw MaknoonError.invalidRequest(parse.localizedDescription)
        }

        switch outcome {
        case .notReady(let estimate):
            throw MaknoonError.issuanceNotReady(estimatedReadyAtSec: estimate)
        case .ready(let envelope, let rawJSON):
            await store.pending.put(
                cid: envelope.header.cid, envelope: envelope, rawJSON: rawJSON
            )
            config.logSink.log(
                MaknoonLogEvent(
                    level: .info,
                    category: .issuance,
                    // No DID, no cid, no claim keys. A log line naming the
                    // schema and the claim COUNT says a credential arrived
                    // without saying whose or what it holds.
                    message: "Resolved an issuance pickup",
                    context: ["claims": String(envelope.claims.count)]
                )
            )
            return IssuancePreview(
                issuerDID: envelope.header.iss,
                schema: envelope.header.schema,
                claimKeys: Set(envelope.claims.keys),
                cid: CredentialID(envelope.header.cid)
            )
        }
    }

    func acceptIssuance(_ preview: IssuancePreview) async throws -> CredentialID {
        guard let resolved = await store.pending.take(cid: preview.cid.value) else {
            throw MaknoonError.invalidRequest("Resolve the pickup before accepting it")
        }
        // The preview a host hands back must be the one that was resolved. A
        // host could otherwise construct a preview with someone else's issuer
        // DID and have it stored against a credential this SDK fetched.
        guard resolved.envelope.header.iss == preview.issuerDID else {
            throw MaknoonError.invalidRequest("Preview does not match the resolved credential")
        }
        do {
            try await store.store.store(resolved.envelope, rawJSON: resolved.rawJSON)
        } catch {
            throw MaknoonError.configuration(
                "Credential could not be stored: \(error.localizedDescription)"
            )
        }
        return preview.cid
    }

    func readPassport(_ session: PassportReadSession) async throws -> PassportFields {
        throw MaknoonError.configuration(
            "readPassport is wired when the NFC passport reader is extracted into the SDK"
        )
    }

    func submitPassportIssuance(
        issuerDID: String,
        passport: PassportFields
    ) async throws -> CredentialID {
        throw MaknoonError.configuration(
            "submitPassportIssuance is wired with the passport reader extraction"
        )
    }
}
