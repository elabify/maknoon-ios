import Foundation

/// Validates and classifies an incoming URL BEFORE any cryptographic operation.
///
/// This runs on attacker-supplied input by definition: a deep link arrives from
/// a QR code, a message, or another app. So it is a whitelist at every step, and
/// an unrecognised shape is ``MusnadDeepLink/unknown`` rather than a guess.
struct DeepLinkClassifier: Sendable {

    let allowedHosts: Set<String>

    init(allowedHosts: Set<String>) {
        self.allowedHosts = Set(allowedHosts.map { $0.lowercased() })
    }

    func classify(_ url: URL) -> MusnadDeepLink {
        guard let scheme = url.scheme?.lowercased() else { return .unknown }

        switch scheme {
        case "https":
            guard let host = url.host?.lowercased(), allowedHosts.contains(host) else {
                // An https link from an unlisted host is unknown, not merely
                // unverified. Classifying it by path would let any site hand a
                // holder a pickup URL and have the SDK treat it as issuance.
                return .unknown
            }
            return classifyPath(url)

        case "maknoon":
            // The app's own scheme. Any app can register a scheme, so the host
            // component is all that distinguishes these and the payload still
            // has to be validated downstream.
            switch url.host?.lowercased() {
            case "pickup", "issuance": return .issuancePickup(url)
            case "present", "presentation": return .presentationRequest(url)
            default: return .unknown
            }

        default:
            return .unknown
        }
    }

    private func classifyPath(_ url: URL) -> MusnadDeepLink {
        // Case-folded with the invariant locale. `lowercased()` without one
        // folds a dotted capital I to a dotless i under a Turkish locale, so a
        // path match can depend on the holder's language setting.
        let path = url.path.lowercased(with: Locale(identifier: "en_US_POSIX"))
        if path.contains("/issuance/pickup") { return .issuancePickup(url) }
        if path.contains("/presentation/request") || path.contains("/present") {
            return .presentationRequest(url)
        }
        return .unknown
    }
}
