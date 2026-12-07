import XCTest
@testable import Maknoon

// HolderStore.addCredential supersedes an older credential with the same
// (issuer, subject, schema). That is right for a credential describing one
// fixed thing (a reissued passport replaces the stale copy) and wrong for one
// describing one of many: two wallet attestations for two different wallets
// match on all three, so the second binding silently deleted the first.
//
// These lock both halves: supersede still happens where it should, and no
// longer happens where the credentials describe different instances.
//
// Mirrors Android CredentialInstanceKeyTest.
final class CredentialInstanceKeyTests: XCTestCase {

    private func cred(
        schema: String,
        cid: String,
        iat: Int64 = 1_700_000_000,
        iss: String = "did:elabify:sepolia:issuer:musnad",
        sub: String = "did:elabify:sepolia:holder:0xabc",
        claims: [String: String] = [:]
    ) -> Credential {
        Credential(
            header: CredentialHeader(
                v: 1, alg: "ML-DSA-65", hash: "RPO-256",
                iss: iss, sub: sub, iat: iat, exp: 4_000_000_000,
                cid: cid, root: "0x" + String(repeating: "11", count: 32),
                schema: schema, allowedNetworks: nil
            ),
            headerSig: "0x00",
            claims: claims.mapValues { JSONValue.string($0) },
            merkleTree: MerkleTreeDescriptor(
                sortedKeys: Array(claims.keys).sorted(),
                leafHashes: [],
                root: "0x" + String(repeating: "11", count: 32),
                depth: 0
            ),
            anchor: nil
        )
    }

    private let ethWallet = "elabify://schema/global/walletControlEth/v1"
    private let btcWallet = "elabify://schema/global/walletControlBtc/v1"
    private let officer = "elabify://schema/global/corporateOfficer/v1"
    private let passport = "elabify://schema/global/passport/v1"

    // MARK: - schemas that describe ONE fixed thing

    func testPassportHasNoInstanceKeyAndStillSupersedes() {
        XCTAssertTrue(CredentialInstanceKey.claims(forSchema: passport).isEmpty)
        let old = cred(schema: passport, cid: "a", claims: ["givenName": "Ada"])
        let new = cred(schema: passport, cid: "b", claims: ["givenName": "Ada Grace"])
        // Different claim values, same document: a reissue must still replace.
        XCTAssertTrue(CredentialInstanceKey.sameInstance(old, new, schema: passport))
    }

    // MARK: - schemas that describe ONE OF MANY

    func testTwoEthereumWalletsAreDifferentInstances() {
        // The bug. Both are from the same issuer about the same holder; only
        // the address differs. Superseding here destroys the first binding.
        let first = cred(schema: ethWallet, cid: "a",
                         claims: ["chain": "eip155:11155111", "walletAddress": "0xAAA"])
        let second = cred(schema: ethWallet, cid: "b",
                          claims: ["chain": "eip155:11155111", "walletAddress": "0xBBB"])
        XCTAssertFalse(CredentialInstanceKey.sameInstance(first, second, schema: ethWallet))
    }

    func testReattestingTheSameWalletStillSupersedes() {
        let old = cred(schema: ethWallet, cid: "a",
                       claims: ["chain": "eip155:11155111", "walletAddress": "0xAAA"])
        let fresh = cred(schema: ethWallet, cid: "b",
                         claims: ["chain": "eip155:11155111", "walletAddress": "0xAAA"])
        XCTAssertTrue(CredentialInstanceKey.sameInstance(old, fresh, schema: ethWallet))
    }

    func testSameAddressOnADifferentChainIsADifferentInstance() {
        // The same address on two chains is two attestations, not one.
        let sepolia = cred(schema: ethWallet, cid: "a",
                           claims: ["chain": "eip155:11155111", "walletAddress": "0xAAA"])
        let base = cred(schema: ethWallet, cid: "b",
                        claims: ["chain": "eip155:8453", "walletAddress": "0xAAA"])
        XCTAssertFalse(CredentialInstanceKey.sameInstance(sepolia, base, schema: ethWallet))
    }

    func testBitcoinDiscriminatesOnTheAddressSet() {
        let one = cred(schema: btcWallet, cid: "a",
                       claims: ["chain": "bip122:testnet", "addressList": "tb1q...one"])
        let two = cred(schema: btcWallet, cid: "b",
                       claims: ["chain": "bip122:testnet", "addressList": "tb1q...two"])
        XCTAssertFalse(CredentialInstanceKey.sameInstance(one, two, schema: btcWallet))
    }

    func testOfficerOfTwoCorporationsKeepsBoth() {
        let corpA = cred(schema: officer, cid: "a",
                         claims: ["corporationDid": "did:elabify:sepolia:issuer:corpA", "role": "CEO"])
        let corpB = cred(schema: officer, cid: "b",
                         claims: ["corporationDid": "did:elabify:sepolia:issuer:corpB", "role": "CFO"])
        XCTAssertFalse(CredentialInstanceKey.sameInstance(corpA, corpB, schema: officer))
    }

    func testRoleChangeAtTheSameCorporationSupersedes() {
        // Promoted from CFO to CEO at one corporation: one officer record.
        let before = cred(schema: officer, cid: "a",
                          claims: ["corporationDid": "did:elabify:sepolia:issuer:corpA", "role": "CFO"])
        let after = cred(schema: officer, cid: "b",
                         claims: ["corporationDid": "did:elabify:sepolia:issuer:corpA", "role": "CEO"])
        XCTAssertTrue(CredentialInstanceKey.sameInstance(before, after, schema: officer))
    }

    // MARK: - malformed input must not destroy a good credential

    func testAClaimMissingFromOnlyOneSideIsNotTheSameInstance() {
        let good = cred(schema: ethWallet, cid: "a",
                        claims: ["chain": "eip155:11155111", "walletAddress": "0xAAA"])
        let partial = cred(schema: ethWallet, cid: "b", claims: ["chain": "eip155:11155111"])
        XCTAssertFalse(CredentialInstanceKey.sameInstance(good, partial, schema: ethWallet))
    }
}
