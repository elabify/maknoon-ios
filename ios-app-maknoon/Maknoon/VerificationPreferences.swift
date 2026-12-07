// Which chain the holder's verifier checks an issuer's IDENTITY on.
//
// Three different chains are involved in verifying one credential, and they
// are not interchangeable:
//
//   * the IDENTITY chain, carrying the IdentityRegistry that says whether this
//     issuer is registered, active and which key is current;
//   * the ANCHOR chain, carrying the batch root the credential was anchored
//     into, which the credential itself names per anchor;
//   * the WALLET chains, every network the holder happens to hold funds on.
//
// Only the first is a preference. The anchor chain is dictated by the
// credential and must never be substituted: asking Sepolia about a Polygon
// root returns a truthful `false` that MEANS "not anchored", which is a lie
// about Polygon. The verifier server made exactly that substitution.
//
// Default is Base, where the issuer is registered on mainnet. A deployment
// whose issuers live elsewhere changes it here once, rather than having every
// call site guess.

import Foundation
import Observation

@Observable
final class VerificationPreferences: @unchecked Sendable {

    /// CAIP-2 chain whose IdentityRegistry answers "is this issuer real".
    ///
    /// Constrained to `RegistryConfig.pinnedChains`: a chain this build has no
    /// registry addresses for cannot answer the question at all, and storing
    /// one would turn every verification into an unexplained "unknown".
    var identityChain: String {
        didSet {
            if !RegistryConfig.pinnedChains.contains(identityChain) {
                identityChain = oldValue
                return
            }
            persist()
        }
    }

    static let defaultIdentityChain = "eip155:8453"

    private static let identityChainKey = "app.verificationIdentityChain"

    init() {
        let stored = UserDefaults.standard.string(forKey: Self.identityChainKey)
        // A stored value this build no longer pins (a registry retired, a chain
        // dropped) falls back rather than persisting a dead selection.
        self.identityChain = (stored.map(RegistryConfig.pinnedChains.contains) == true)
            ? stored!
            : Self.defaultIdentityChain
    }

    private func persist() {
        UserDefaults.standard.set(identityChain, forKey: Self.identityChainKey)
    }

    /// Re-read after an iCloud restore replaces UserDefaults underneath us.
    func reload() {
        let stored = UserDefaults.standard.string(forKey: Self.identityChainKey)
        let next = (stored.map(RegistryConfig.pinnedChains.contains) == true)
            ? stored!
            : Self.defaultIdentityChain
        if next != identityChain { identityChain = next }
    }
}
