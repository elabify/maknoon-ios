import XCTest
@testable import Maknoon

// The reverse lookup the holder's on-chain verification depends on.
//
// IdentityView builds its chainRPCs map with Dictionary(uniqueKeysWithValues:)
// over every case, which TRAPS at runtime on a duplicate key. A second network
// sharing a chain id would therefore crash the Identity tab on open, not fail a
// build, so uniqueness is asserted here rather than assumed.
final class EthereumNetworkCAIP2Tests: XCTestCase {

    func testChainIdsAreUnique() {
        let ids = EthereumNetwork.allCases.map(\.chainId)
        XCTAssertEqual(
            ids.count, Set(ids).count,
            "Two networks share a chain id. IdentityView's chainRPCs map would trap at runtime."
        )
    }

    func testResolvesPolygon() {
        XCTAssertEqual(EthereumNetwork.forCAIP2("eip155:137"), .polygon)
    }

    func testResolvesEveryKnownNetworkFromItsOwnCaip2() {
        // Round-trips the whole enum, so a new network is reachable by CAIP-2
        // the moment it is added rather than only once someone remembers to
        // extend a literal map.
        for net in EthereumNetwork.allCases {
            XCTAssertEqual(
                EthereumNetwork.forCAIP2("eip155:\(net.chainId)"), net,
                "\(net) is not reachable from its own CAIP-2 id"
            )
        }
    }

    func testIsCaseInsensitive() {
        XCTAssertEqual(EthereumNetwork.forCAIP2("EIP155:137"), .polygon)
    }

    func testRejectsNonEvmAndUnknown() {
        XCTAssertNil(EthereumNetwork.forCAIP2("solana:EtWTRABZaYq6iMfeYKouRu166VU2xqa1"))
        XCTAssertNil(EthereumNetwork.forCAIP2("eip155:999999"))
        XCTAssertNil(EthereumNetwork.forCAIP2("eip155:"))
        XCTAssertNil(EthereumNetwork.forCAIP2("137"))
        XCTAssertNil(EthereumNetwork.forCAIP2("eip155:0x89"))
    }
}
