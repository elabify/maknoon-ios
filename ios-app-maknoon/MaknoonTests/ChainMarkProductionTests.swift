import XCTest
@testable import Maknoon

// The set of chains a holder sees without opting into testnet anchors.
//
// This is one decision expressed twice, here and in Android's PRODUCTION_CHAINS,
// with nothing structural keeping them equal. A chain added on one platform and
// not the other means the same credential shows a different set of anchors
// depending on the phone, which is exactly the kind of difference nobody
// reports as a bug.
//
// It is also easy to read the wrong set: Android has a separate KNOWN_MAINNETS
// that drives the red testnet pill and legitimately contains more chains. The
// gate on VISIBILITY is PRODUCTION_CHAINS, and it must match the list below.
//
// Mirrors Android ChainMarkProductionTest.
final class ChainMarkProductionTests: XCTestCase {

    func testProductionChainsExactContents() {
        XCTAssertEqual(
            ChainMark.productionChains,
            ["eip155:1", "eip155:8453", "eip155:137"],
            "If this changed deliberately, change Android PRODUCTION_CHAINS to match in the same commit."
        )
    }

    func testPolygonIsShownByDefault() {
        // eip155:137 carries real credentials, so an anchor there must not need
        // the testnet opt-in to be visible.
        XCTAssertTrue(ChainMark.isProduction("eip155:137"))
        XCTAssertFalse(ChainMark.forCAIP2("eip155:137").isTestnet)
        XCTAssertEqual(ChainMark.forCAIP2("eip155:137").name, "Polygon")
    }

    func testTestnetsStayHidden() {
        for id in ["eip155:11155111", "eip155:84532", "eip155:688689"] {
            XCTAssertFalse(ChainMark.isProduction(id), "\(id) must not be shown by default")
        }
    }

    func testMatchingIsCaseInsensitive() {
        XCTAssertTrue(ChainMark.isProduction("EIP155:137"))
    }

    func testAnUnknownChainIsNotProduction() {
        // Fail closed: an unrecognised chain must never be presented as production.
        XCTAssertFalse(ChainMark.isProduction("eip155:999999"))
    }
}
