import XCTest
@testable import Maknoon

// Structural checks over the EVM network catalog.
//
// EthereumNetwork's own header says adding a chain is "a one-case addition here
// plus per-case", and each per-case member is a separate exhaustive switch. Swift
// catches a MISSING arm at compile time; nothing catches a WRONG one. A duplicated
// chain id, an RPC or explorer host copy-pasted from the neighbouring case, or a
// testnet omitted from `isTestnet` so the wallet offers fiat conversion on play
// money all compile cleanly. These assert the properties that hold across every
// case, so the next chain addition is checked rather than reviewed.
//
// Mirrored by the Android SDK's EthereumNetworkCatalogTest.kt. iOS is the
// reference for the catalog's contents and the two must agree.
final class EthereumNetworkCatalogTests: XCTestCase {

    private func host(_ url: String) -> String {
        var s = url
        if s.hasPrefix("https://") { s.removeFirst("https://".count) }
        while s.hasSuffix("/") { s.removeLast() }
        return String(s.split(separator: "/").first ?? "")
    }

    func testChainIdsAreUnique() {
        var seen: [UInt64: EthereumNetwork] = [:]
        for n in EthereumNetwork.allCases {
            if let clash = seen[n.chainId] {
                XCTFail("\(n) shares chain id \(n.chainId) with \(clash)")
            }
            seen[n.chainId] = n
        }
        XCTAssertEqual(seen.count, EthereumNetwork.allCases.count)
    }

    func testRawValuesAreUniqueAndCrossPlatformStable() {
        // The raw value is a persisted key and must equal the Kotlin enum's raw
        // value, so a rename silently orphans a user's saved wallet selection.
        let raws = EthereumNetwork.allCases.map(\.rawValue)
        XCTAssertEqual(Set(raws).count, raws.count, "raw values must be unique")
        for raw in raws {
            XCTAssertFalse(raw.contains("_"), "raw value \(raw) must be lowerCamelCase")
            XCTAssertTrue(raw.first?.isLowercase == true, "raw value \(raw) must start lowercase")
        }
    }

    func testEveryNetworkHasAUsableRPCAndExplorer() {
        for n in EthereumNetwork.allCases {
            XCTAssertTrue(n.defaultRPCURL.hasPrefix("https://"), "\(n) rpc")
            XCTAssertTrue(n.defaultExplorerURL.hasPrefix("https://"), "\(n) explorer")
            XCTAssertFalse(n.displayName.isEmpty, "\(n) displayName")
            XCTAssertFalse(n.ticker.isEmpty, "\(n) ticker")
        }
    }

    func testNoTwoNetworksShareAnRPCOrExplorerHost() {
        // The copy-paste failure: a new case keeping its neighbour's endpoint reads
        // correctly and silently talks to the wrong chain.
        var rpcs: [String: EthereumNetwork] = [:]
        var explorers: [String: EthereumNetwork] = [:]
        for n in EthereumNetwork.allCases {
            let r = host(n.defaultRPCURL)
            if let clash = rpcs[r] { XCTFail("\(n) shares RPC host \(r) with \(clash)") }
            rpcs[r] = n
            let e = host(n.defaultExplorerURL)
            if let clash = explorers[e] { XCTFail("\(n) shares explorer \(e) with \(clash)") }
            explorers[e] = n
        }
    }

    func testTestnetsAreClassifiedAndCarryNoFiatPrice() {
        for n in EthereumNetwork.allCases where n.isTestnet {
            XCTAssertEqual(n.classification, .testnet, "\(n) classification")
            XCTAssertNil(n.coinGeckoAssetId, "\(n) must have no CoinGecko id")
            XCTAssertNil(n.trustWalletSlug, "\(n) must have no Trust Wallet slug")
        }
        for n in EthereumNetwork.allCases where n.classification == .testnet {
            XCTAssertTrue(n.isTestnet, "\(n) is classified testnet but isTestnet is false")
        }
    }

    func testPharosAtlanticAndHashKeyTestnetAreWiredAsExpected() {
        let pharos = EthereumNetwork.pharosAtlanticTestnet
        XCTAssertEqual(pharos.chainId, 688689)
        XCTAssertEqual(pharos.ticker, "PHRS")
        XCTAssertTrue(pharos.isTestnet)
        // Atlantic, not the unreachable 688688 host, whose certificate does not
        // match its hostname and which returns 503.
        XCTAssertTrue(pharos.defaultRPCURL.contains("atlantic."))
        // No Etherscan-style read API: probed and confirmed 404, so the wallet
        // falls back to RPC-only history rather than silently showing an empty one.
        XCTAssertNil(pharos.defaultExplorerAPIURL)

        let hashkey = EthereumNetwork.hashkeyTestnet
        XCTAssertEqual(hashkey.chainId, 133)
        XCTAssertEqual(hashkey.ticker, "HSK")
        XCTAssertTrue(hashkey.isTestnet)
        XCTAssertNotNil(hashkey.defaultExplorerAPIURL)
    }

    func testRetiredPharosTestnetIsAbsent() {
        // Pharos runs two testnets and only 688689 is reachable. A case for 688688
        // would offer a user a chain whose RPC rejects every request.
        XCTAssertNil(EthereumNetwork.allCases.first { $0.chainId == 688688 })
    }

    func testDisplayOrderPutsMainnetFirstAndIsStable() {
        let ordered = EthereumNetwork.displayOrdered
        XCTAssertEqual(ordered.first, .mainnet)
        XCTAssertEqual(Set(ordered).count, EthereumNetwork.allCases.count, "no case dropped")
        let rest = ordered.dropFirst().map(\.displayName)
        XCTAssertEqual(rest, rest.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending })
    }
}
