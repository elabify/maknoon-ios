// Brand marks for the chains a passport credential is pinned (anchored) on.
// Maps a CAIP-2 chain id to a brand logo (the same ChainXxx imageset the wallet
// dashboards use) + a testnet flag, plus a small chip used on the passport
// card's pinned-network strip. The holder-pinned primary chip gets a gold ring;
// testnets (today: Sepolia) carry a small, centered red "TEST" caption.

import SwiftUI

struct ChainMark {
    let name: String
    /// Asset-catalog imageset for the brand logo (e.g. "ChainEthereum"). nil
    /// falls back to the glyph + colour.
    let assetName: String?
    let glyph: String
    let color: Color
    let isTestnet: Bool
    /// Short red caption shown under a testnet chip (e.g. "Sepolia", "Devnet").
    var testnetLabel: String = "TEST"

    /// Chains shown to end users. Testnets (Sepolia eip155:11155111, Base Sepolia
    /// eip155:84532, anvil, devnets) are anchored for testing but never rendered
    /// in the clients — they are admin-only in the issuer console (ADR-0040).
    /// An explicit production allowlist, not a testnet heuristic (CAIP-2 84532
    /// has no "sepolia" substring to match on).
    static let productionChains: Set<String> = ["eip155:1", "eip155:8453", "eip155:137"]

    /// True for chains the clients display by default. Drives the anchor filter
    /// so testnet pins are hidden unless the holder opts in (Settings, Identity,
    /// Advanced, "Show testnet anchors").
    static func isProduction(_ caip2: String) -> Bool {
        productionChains.contains(caip2.lowercased())
    }

    /// True for testnet / dev chains (Sepolia, Base Sepolia, Solana devnet, anvil).
    static func isTestnet(_ caip2: String) -> Bool {
        forCAIP2(caip2).isTestnet
    }

    // MARK: -- canonical display order

    /// Every chain we know, in the order a holder should see them: production
    /// first, then testnets, each group in a deliberate precedence rather than
    /// alphabetically.
    ///
    /// The issuer anchors in whatever order the batches land, which is a race
    /// between nine chains and differs run to run. Rendering that order put the
    /// gold "primary" ring on whichever chain happened to confirm first, so the
    /// same credential looked different on two devices. This list is the single
    /// place that decision lives.
    ///
    /// Android's CANONICAL_CHAIN_ORDER must carry the same entries in the same
    /// order; the two lists are one decision expressed twice.
    static let canonicalOrder: [String] = [
        // Production.
        "eip155:1",          // Ethereum
        "eip155:8453",       // Base
        "eip155:137",        // Polygon
        "eip155:177",        // HashKey Chain
        "eip155:1672",       // Pharos
        "eip155:42161",      // Arbitrum
        // Testnets.
        "eip155:11155111",   // Sepolia
        "eip155:84532",      // Base Sepolia
        "eip155:133",        // HashKey Testnet
        "eip155:688689",     // Pharos Atlantic
    ]

    /// Rank for sorting. Known chains sort by their position in
    /// `canonicalOrder`; anything else sorts after all of them, so a chain we
    /// have never heard of can never displace a chain we have.
    static func displayRank(_ caip2: String) -> Int {
        canonicalOrder.firstIndex(of: caip2.lowercased()) ?? Int.max
    }

    /// Anchors in canonical display order.
    ///
    /// The comparison is total and depends on nothing but the chain ids, so two
    /// devices holding the same credential always draw the same strip: rank
    /// first, then CAIP-2 id to break ties among the unranked. Deliberately NOT
    /// keyed on the holder's Identity-network preference, which would make a
    /// document card reshuffle itself when an unrelated setting changed.
    static func sortedForDisplay(_ anchors: [AnchorEntry]) -> [AnchorEntry] {
        anchors.sorted {
            let (l, r) = (displayRank($0.chain), displayRank($1.chain))
            return l == r ? $0.chain.lowercased() < $1.chain.lowercased() : l < r
        }
    }

    static func forCAIP2(_ caip2: String) -> ChainMark {
        let id = caip2.lowercased()
        switch true {
        case id == "eip155:1":
            return ChainMark(name: "Ethereum", assetName: "ChainEthereum", glyph: "Ξ", color: Color(hex: 0x627eea), isTestnet: false)
        case id == "eip155:11155111":
            return ChainMark(name: "Ethereum Sepolia", assetName: "ChainEthereum", glyph: "Ξ", color: Color(hex: 0x627eea), isTestnet: true, testnetLabel: "Sepolia")
        case id == "eip155:8453":
            return ChainMark(name: "Base", assetName: "ChainBase", glyph: "B", color: Color(hex: 0x0052ff), isTestnet: false)
        case id == "eip155:84532":
            return ChainMark(name: "Base Sepolia", assetName: "ChainBase", glyph: "B", color: Color(hex: 0x0052ff), isTestnet: true, testnetLabel: "Sepolia")
        case id == "eip155:42161":
            return ChainMark(name: "Arbitrum", assetName: nil, glyph: "A", color: Color(hex: 0x28a0f0), isTestnet: false)
        case id == "eip155:137":
            return ChainMark(name: "Polygon", assetName: nil, glyph: "P", color: Color(hex: 0x8247e5), isTestnet: false)
        // ADR-0078. Named so these read as themselves; NOT added to
        // productionChains, which stays the deliberate gate on what a holder
        // sees by default. Polygon above IS in that set, as of the eip155:137
        // rollout: it is a live anchor chain carrying real credentials, so an
        // anchor there has to be visible without the testnet opt-in. Android's
        // PRODUCTION_CHAINS must carry the same entry; the two sets are one
        // decision expressed twice.
        case id == "eip155:1672":
            return ChainMark(name: "Pharos", assetName: nil, glyph: "P", color: Color(hex: 0x00b3a4), isTestnet: false)
        case id == "eip155:688689":
            return ChainMark(name: "Pharos Atlantic", assetName: nil, glyph: "P", color: Color(hex: 0x00b3a4), isTestnet: true, testnetLabel: "Testnet")
        case id == "eip155:177":
            return ChainMark(name: "HashKey Chain", assetName: nil, glyph: "H", color: Color(hex: 0x1f6feb), isTestnet: false)
        case id == "eip155:133":
            return ChainMark(name: "HashKey", assetName: nil, glyph: "H", color: Color(hex: 0x1f6feb), isTestnet: true, testnetLabel: "Testnet")
        case id.hasPrefix("eip155:"):
            // An EVM chain we have no mark for. Two things were wrong here and
            // both mattered: it borrowed Ethereum's name and glyph, so a Pharos
            // anchor rendered as if it were Ethereum, and `isTestnet: false`
            // combined with not being on the production allowlist meant the card
            // filter hid it in BOTH modes. Now it is honest about being
            // unrecognised and fails safe to non-production, which is the
            // direction that cannot overstate an anchor.
            return ChainMark(
                name: caip2,
                assetName: nil,
                glyph: "\u{26D3}",
                color: Color(hex: 0x64748b),
                isTestnet: true,
                testnetLabel: "Unverified"
            )
        case id.hasPrefix("solana:"):
            let test = id.contains("devnet") || id.contains("testnet")
            return ChainMark(name: "Solana", assetName: "ChainSolana", glyph: "◎", color: Color(hex: 0x9945ff), isTestnet: test, testnetLabel: "Devnet")
        case id.hasPrefix("bip122:"), id.contains("bitcoin"):
            return ChainMark(name: "Bitcoin", assetName: "ChainBitcoin", glyph: "₿", color: Color(hex: 0xf7931a), isTestnet: false)
        case id.hasPrefix("tron:"), id.contains("tron"):
            return ChainMark(name: "Tron", assetName: "ChainTron", glyph: "T", color: Color(hex: 0xef0027), isTestnet: false)
        default:
            // Any other CAIP-2 namespace. Same rule: name it, show it under the
            // toggle, never imply it is production.
            return ChainMark(name: caip2, assetName: nil, glyph: "⛓", color: Color(hex: 0x64748b), isTestnet: true, testnetLabel: "Unverified")
        }
    }

    /// Block-explorer URL for a batch anchor TRANSACTION on a given CAIP-2
    /// chain. nil when the chain has no transaction explorer we know of. This
    /// is the link that lets a holder check an anchor claim against the chain
    /// itself rather than taking the card's word for it.
    static func explorerTxURL(chain caip2: String, txHash: String) -> URL? {
        let id = caip2.lowercased()
        let base: String?
        switch true {
        case id == "eip155:1":         base = "https://etherscan.io/tx/"
        case id == "eip155:11155111":  base = "https://sepolia.etherscan.io/tx/"
        case id == "eip155:8453":      base = "https://basescan.org/tx/"
        case id == "eip155:84532":     base = "https://sepolia.basescan.org/tx/"
        case id == "eip155:42161":     base = "https://arbiscan.io/tx/"
        case id == "eip155:137":       base = "https://polygonscan.com/tx/"
        case id.hasPrefix("solana:"):  base = "https://explorer.solana.com/tx/"
        case id.hasPrefix("tron:"), id.contains("tron"): base = "https://tronscan.org/#/transaction/"
        default:                       base = nil
        }
        guard let base else { return nil }
        var s = base + txHash
        if id.hasPrefix("solana:") && (id.contains("devnet") || id.contains("testnet")) { s += "?cluster=devnet" }
        return URL(string: s)
    }

    /// Block-explorer URL for a contract/registry ADDRESS on a given CAIP-2 chain.
    /// nil for chains without a contract-address explorer (e.g. bitcoin).
    static func explorerAddressURL(chain caip2: String, address: String) -> URL? {
        let id = caip2.lowercased()
        let base: String?
        switch true {
        case id == "eip155:1":         base = "https://etherscan.io/address/"
        case id == "eip155:11155111":  base = "https://sepolia.etherscan.io/address/"
        case id == "eip155:8453":      base = "https://basescan.org/address/"
        case id == "eip155:84532":     base = "https://sepolia.basescan.org/address/"
        case id == "eip155:42161":     base = "https://arbiscan.io/address/"
        case id == "eip155:137":       base = "https://polygonscan.com/address/"
        case id.hasPrefix("solana:"):  base = "https://explorer.solana.com/address/"
        case id.hasPrefix("tron:"), id.contains("tron"): base = "https://tronscan.org/#/contract/"
        default:                       base = nil
        }
        guard let base else { return nil }
        var s = base + address
        if id.hasPrefix("solana:") && (id.contains("devnet") || id.contains("testnet")) { s += "?cluster=devnet" }
        return URL(string: s)
    }
}

/// A round brand-logo chip. `pinned` adds a gold ring (the holder-pinned
/// primary). Testnets carry a small, centered red "TEST" caption below.
struct ChainMarkChip: View {
    let mark: ChainMark
    var pinned: Bool = false
    var size: CGFloat = 26

    var body: some View {
        VStack(spacing: 3) {
            ZStack {
                if let asset = mark.assetName {
                    // Brand logo (e.g. the diamond Ethereum mark) on a white
                    // disc so it stays legible on the navy card.
                    Circle().fill(Color.white)
                    Image(asset)
                        .resizable()
                        .scaledToFit()
                        .padding(size * 0.16)
                } else {
                    Circle().fill(mark.color)
                    Text(mark.glyph)
                        .font(.system(size: size * 0.52, weight: .bold))
                        .foregroundStyle(.white)
                }
            }
            .frame(width: size, height: size)
            .overlay(
                Circle().stroke(
                    pinned ? Color(hex: 0xf5c542) : Color.white.opacity(0.25),
                    lineWidth: pinned ? 2 : 1
                )
            )
            if mark.isTestnet {
                // A clearly-visible red pill naming the testnet (e.g. "Sepolia"),
                // so a testnet anchor never reads as production trust.
                Text(mark.testnetLabel)
                    .font(.system(size: 7, weight: .heavy))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 3).padding(.vertical, 1)
                    .background(Color(hex: 0xe5484d), in: Capsule())
                    .fixedSize()
            }
        }
        .frame(width: max(size + 8, mark.isTestnet ? 44 : size + 8))
        .accessibilityLabel(mark.isTestnet ? "\(mark.name) testnet" : mark.name)
    }
}
