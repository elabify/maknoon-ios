// Which chain a credential is presented and verified on.
//
// Four things have an opinion about this and they do not always agree:
//
//   1. the verifier, via `filter.networks` in its request ("I can only read
//      Base and Ethereum")
//   2. the credential, via the chains it is actually anchored on
//   3. this build, via the chains it has registries and an RPC for
//   4. the holder, via their configured preference
//
// This resolves the four into one chain, or into a reason why none works.
// The reason is load-bearing: "the verifier only accepts Base, and this
// credential is anchored on Sepolia" is something a person can act on, and
// "verification failed" is not.
//
// Port of `demo-web-app/react/src/shared/NetworkSelection.ts`. The shared
// contract is `elabify-core/test-vectors/network-selection.kat.json`, copied
// byte-identically into NetworkSelectionTests per the KAT convention, so the
// three surfaces cannot drift on which chain gets presented.

import Foundation

/// Why a chain was chosen, or why none was.
enum NetworkSelectionReason: String, Sendable {
    /// The holder's configured network survived every filter.
    case preferred
    /// The verifier named it and the holder expressed no usable preference.
    case requested
    /// It was the first usable option; no preference applied.
    case onlyOption = "only-option"
    /// The credential carries no anchors at all.
    case noAnchors = "no-anchors"
    /// The verifier's clause excludes every chain this credential is anchored on.
    case noneRequestedByVerifier = "none-requested-by-verifier"
    /// A chain was permitted, but this build cannot read any permitted chain.
    case noneReachable = "none-reachable"
    /// The clause uses a mode we do not understand, so we refuse to guess.
    case unsupportedClause = "unsupported-clause"
}

struct NetworkSelection: Sendable, Equatable {
    /// The chain to use, or nil when none is usable.
    let chain: String?
    let reason: NetworkSelectionReason
}

enum NetworkSelector {

    /// CAIP-2 ids are compared case-insensitively. The spec's namespace is
    /// lowercase, but requests are written by hand and by other vendors, and
    /// rejecting "EIP155:8453" would be a parsing opinion dressed up as a
    /// security decision.
    private static func norm(_ s: String) -> String {
        s.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    /// Resolve the chain to present/verify on.
    ///
    /// - Parameters:
    ///   - requested: the verifier's `filter.networks`; nil means no constraint
    ///   - anchors: CAIP-2 chains this credential is anchored on, in its own order
    ///   - reachable: CAIP-2 chains this build can actually read
    ///   - preferred: the holder's configured network, if any
    static func select(
        requested: VerifierFilterClause?,
        anchors: [String],
        reachable: [String],
        preferred: String?
    ) -> NetworkSelection {
        // Order comes from the credential, so two platforms given the same
        // input pick the same chain. Deduped because an anchor list may
        // legitimately repeat a chain (several batches, same ledger) and that
        // must not change which chain wins.
        var seen = Set<String>()
        var candidates: [String] = []
        for a in anchors {
            let k = norm(a)
            if !k.isEmpty, !seen.contains(k) {
                seen.insert(k)
                candidates.append(a)
            }
        }
        if candidates.isEmpty { return NetworkSelection(chain: nil, reason: .noAnchors) }

        // 1. What the verifier will accept.
        let permitted: [String]
        if requested == nil || requested?.mode == "wildcard" {
            // Absent and wildcard are the same thing in effect. Every request
            // written before this clause existed means exactly this.
            permitted = candidates
        } else if requested?.mode == "allow" {
            // A missing or empty list is an empty allow-list, NOT a wildcard.
            // The opposite reading would turn a verifier that accidentally
            // sent no list into one that accepts every chain, which is the
            // wrong direction to fail.
            let allow = Set((requested?.list ?? []).map(norm))
            permitted = candidates.filter { allow.contains(norm($0)) }
        } else {
            // Fail closed. A mode we do not understand is still a constraint,
            // and guessing would present on a chain the verifier may refuse.
            return NetworkSelection(chain: nil, reason: .unsupportedClause)
        }
        if permitted.isEmpty {
            return NetworkSelection(chain: nil, reason: .noneRequestedByVerifier)
        }

        // 2. What this build can actually read. Distinguished from the step
        //    above so the holder can tell "the verifier refuses this" from
        //    "this app cannot check it", which have different fixes.
        let canRead = Set(reachable.map(norm))
        let usable = permitted.filter { canRead.contains(norm($0)) }
        if usable.isEmpty { return NetworkSelection(chain: nil, reason: .noneReachable) }

        // 3. The holder's preference, as a tiebreak and never an override.
        if let preferred, !preferred.isEmpty {
            let want = norm(preferred)
            if let hit = usable.first(where: { norm($0) == want }) {
                return NetworkSelection(chain: hit, reason: .preferred)
            }
        }

        // 4. Otherwise the first usable one. Attributed to the verifier when
        //    it actually named a set, so the UI can say who decided.
        let narrowed = (requested?.mode == "allow")
        return NetworkSelection(chain: usable[0], reason: narrowed ? .requested : .onlyOption)
    }

    /// One line a person can act on. Returns nil when a chain was selected.
    static func explain(
        _ sel: NetworkSelection,
        label: (String) -> String,
        requested: VerifierFilterClause?
    ) -> String? {
        if sel.chain != nil { return nil }
        switch sel.reason {
        case .noAnchors:
            return Loc.t("This credential is not anchored to any network yet.")
        case .noneRequestedByVerifier:
            let list = (requested?.list ?? []).map(label).joined(separator: ", ")
            if list.isEmpty {
                return Loc.t("The verifier accepts no network this credential is anchored on.")
            }
            return String(
                format: Loc.t("The verifier only accepts %@, and this credential is not anchored there."),
                list
            )
        case .noneReachable:
            return Loc.t("This app has no network settings for the chains this credential is anchored on.")
        case .unsupportedClause:
            return Loc.t("The verifier asked for a network constraint this app does not understand.")
        default:
            return nil
        }
    }
}
