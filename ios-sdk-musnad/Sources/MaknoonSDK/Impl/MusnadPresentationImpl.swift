import Foundation

/// ``MusnadPresentation``.
///
/// `resolveRequest` is wired: it is URL validation, which is the part that must
/// happen before any crypto and is the part that has to be right regardless of
/// what comes after.
///
/// `present` and `verifyReceived` are deferred. Both need the presentation
/// builder and verifier, which sit on the identity engine (a presentation is
/// signed under the holder's delegation, and verifying one checks an ML-DSA
/// signature against the issuer's key and re-walks the Merkle tree). Those live
/// in the reference app, and the reasoning in ``MusnadIdentityImpl`` applies:
/// copying them here would create a second verifier, and a second verifier that
/// disagrees with the first is a security defect wearing the shape of a
/// refactor.
struct MusnadPresentationImpl: MusnadPresentation {

    let config: MaknoonConfig

    func resolveRequest(url: URL) async throws -> PresentationRequest {
        let classifier = DeepLinkClassifier(allowedHosts: config.allowedIssuerHosts)
        guard case .presentationRequest(let validated) = classifier.classify(url) else {
            throw MaknoonError.invalidRequest("Not a valid presentation request link")
        }
        guard let components = URLComponents(url: validated, resolvingAgainstBaseURL: false) else {
            throw MaknoonError.invalidRequest("Presentation request URL could not be parsed")
        }
        let query = Dictionary(
            (components.queryItems ?? []).compactMap { item -> (String, String)? in
                guard let value = item.value else { return nil }
                return (item.name, value)
            },
            // First wins. A duplicated parameter is how a request smuggles a
            // second verifier DID past a reader that only sees the first, so the
            // resolution is fixed rather than left to whichever the parser
            // happened to keep.
            uniquingKeysWith: { first, _ in first }
        )

        guard let verifierDID = query["verifier"] ?? query["verifierDid"], !verifierDID.isEmpty else {
            throw MaknoonError.invalidRequest("Presentation request names no verifier")
        }
        let claims = (query["claims"] ?? "")
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        guard !claims.isEmpty else {
            throw MaknoonError.invalidRequest("Presentation request asks for no claims")
        }
        return PresentationRequest(
            verifierDID: verifierDID,
            requestedClaims: Set(claims),
            purpose: query["purpose"],
            raw: validated
        )
    }

    func present(
        request: PresentationRequest,
        disclose: Set<String>,
        includePIIHandoff: Bool
    ) async throws -> PresentationVerdict {
        throw MaknoonError.configuration(
            "present is wired when the presentation builder and the identity engine are extracted into the SDK"
        )
    }

    func verifyReceived(_ presentation: ReceivedPresentation) async throws -> VerificationResult {
        throw MaknoonError.configuration(
            "verifyReceived is wired when the presentation verifier is extracted into the SDK"
        )
    }
}
