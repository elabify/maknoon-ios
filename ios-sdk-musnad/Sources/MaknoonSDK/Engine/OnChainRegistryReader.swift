// Holder-independent registry reads (ADR-0054): the three chain-gated checks an
// offline verifier can only mark unverified, answered by talking to a public EVM
// RPC and the registry contracts directly. No issuer and no verifier server.
//
//   issuerRegistered  -> IdentityRegistry.isActive(string)
//   notRevoked        -> RevocationRegistry.isRevoked(string, bytes32)
//   rootCurrent       -> the anchor tx emitted RevocationRegistry.RootUpdated
//   cscaProvenance    -> CscaRegistry.isValidAt(bytes32, uint64)
//
// Two trust notes carry over from the ADR and are worth restating where the code
// is: a hostile RPC can lie about chain state (mitigated by letting the host
// choose the endpoint), and asking `isRevoked(did, cid)` tells the RPC provider
// which credential is being checked. The second is a real privacy cost of the
// online tier, not an implementation detail, so `Tier.unknown` for an offline
// read is a legitimate outcome and never an error.
//
// Header-signature verification is NOT here. It needs the canonical-header
// encoder and ML-DSA verification, which live with the credential envelope, and
// `MusnadChainClient` does not expose that tier.

import Foundation

/// One check's outcome. `unknown` carries why, so a caller can tell "the chain
/// says no" from "we could not ask", which the facade must not conflate: the
/// first invalidates a credential and the second does not.
enum Tier: Sendable, Equatable {
    case pass
    case fail(String)
    case unknown(String)
}

/// Registry addresses plus the endpoint to read them on.
struct RegistryConfig: Sendable, Equatable {
    var rpcURL: String
    var identityRegistry: String
    var revocationRegistry: String
    var cscaRegistry: String?

    init(
        rpcURL: String,
        identityRegistry: String,
        revocationRegistry: String,
        cscaRegistry: String? = nil
    ) {
        self.rpcURL = rpcURL
        self.identityRegistry = identityRegistry
        self.revocationRegistry = revocationRegistry
        self.cscaRegistry = cscaRegistry
    }

    /// The committed Sepolia deployment, per
    /// `the smart contracts`.
    ///
    /// The RPC is a parameter and not a constant: a host that has configured an
    /// endpoint must be read on that endpoint, and baking one in here would
    /// quietly route a bank's identity reads through whatever provider we
    /// happened to pick.
    ///
    /// These are the ADR-0072 hardened registries. The retired originals are
    /// still deployed and still answer, which is exactly why the addresses are
    /// pinned and tested: reading a frozen registry reports a deactivated
    /// issuer as active, and nothing about the response would look wrong.
    static func sepolia(rpcURL: String) -> RegistryConfig {
        RegistryConfig(
            rpcURL: rpcURL,
            identityRegistry: "0xA228871E831F5AB6d220ce953c6A60D4F9a90d88",
            revocationRegistry: "0x2dC725379FCEb2611a646ED0b163c1E8E28E3579",
            cscaRegistry: nil
        )
    }

    /// Polygon PoS, per `the smart contracts`.
    ///
    /// `cscaRegistry` is pinned: the registry holds the full 714-certificate
    /// pool, the same set Base carries. Verified on-chain 2026-12-07 by reading
    /// count() (714) and isAnchored() for sample certificates, against an RPC
    /// whose eth_chainId was confirmed to be 137.
    static func polygon(rpcURL: String) -> RegistryConfig {
        RegistryConfig(
            rpcURL: rpcURL,
            identityRegistry: "0x56CCaCEf210fc24007a8C327C10540Ea0d5ac52A",
            revocationRegistry: "0xcb51a95afeaC0Cd9698a4E46dA199476eC5E45B2",
            cscaRegistry: "0x0c3f236C2e1B621201817c4096Fd6DB68b8539D0"
        )
    }

    /// Base, per `the smart contracts`. The default.
    ///
    /// `identityRegistry` here is the PROXY 0xE7fEB505. Base's nonce sequence is
    /// offset by one from Ethereum and Polygon, so 0x56CCaCEf, the live proxy on
    /// those chains, is Base's uninitialized IMPLEMENTATION; reading it on Base
    /// returns a clean false for a registered issuer.
    ///
    /// `cscaRegistry` is pinned: Base holds 714 anchored CSCA certificates.
    /// Ethereum and Polygon now hold the identical 714-certificate pool and are
    /// pinned too. Sepolia is deliberately NOT pinned: it sits at 687, so 27
    /// certificates that verify on the mainnets would draw a hard negative
    /// there rather than a vacuous "not checked". Pin it once it is topped up.
    static func base(rpcURL: String) -> RegistryConfig {
        RegistryConfig(
            rpcURL: rpcURL,
            identityRegistry: "0xE7fEB5050E71Eb5Aa6040AE34380B1fF40abA2Ff",
            revocationRegistry: "0xd976ce0F0874df9b798814349DbB2D2F67eac54c",
            cscaRegistry: "0xc1F41F1F06E568b12C224e6220b6abd1799004B1"
        )
    }

    /// Ethereum mainnet, per `the smart contracts`.
    ///
    /// Byte-identical addresses to Polygon's, because both chains were deployed
    /// by the same EOA from the same nonce sequence. Distinct contracts; only
    /// the chain id tells them apart, so the repeated cscaRegistry literal is
    /// correct rather than a copy-paste slip. Verified on-chain 2026-12-07:
    /// count() is 714 against an RPC whose eth_chainId was confirmed to be 1.
    static func ethereum(rpcURL: String) -> RegistryConfig {
        RegistryConfig(
            rpcURL: rpcURL,
            identityRegistry: "0x56CCaCEf210fc24007a8C327C10540Ea0d5ac52A",
            revocationRegistry: "0xcb51a95afeaC0Cd9698a4E46dA199476eC5E45B2",
            cscaRegistry: "0x0c3f236C2e1B621201817c4096Fd6DB68b8539D0"
        )
    }

    /// Registries for one chain, or nil when this build pins none for it.
    ///
    /// Nil rather than a Sepolia fallback, deliberately. The verifier server
    /// made exactly that substitution and so asked one chain about another
    /// chain's root, recording the inevitable false as "not anchored". A caller
    /// here gets nothing back and must say it could not check, which is a
    /// different answer from "the check failed".
    ///
    /// Address collisions make the chain id load-bearing rather than cosmetic.
    /// Polygon's LIVE IdentityRegistry above is byte-identical to Sepolia's
    /// RETIRED RevocationRegistry, because every chain is deployed by the same
    /// EOA from the same nonce sequence. Resolving one of these addresses
    /// without its chain id is always a bug.
    static func forCAIP2(_ caip2: String, rpcURL: String) -> RegistryConfig? {
        switch caip2.lowercased() {
        case "eip155:8453": return .base(rpcURL: rpcURL)
        case "eip155:1": return .ethereum(rpcURL: rpcURL)
        case "eip155:137": return .polygon(rpcURL: rpcURL)
        case "eip155:11155111": return .sepolia(rpcURL: rpcURL)
        default: return nil
        }
    }
}

/// What a reference read (a did plus optionally a cid and an anchor) can answer.
struct RegistryReadResult: Sendable {
    var reachedChain: Bool
    var issuerRegistered: Tier
    var notRevoked: Tier
    var rootCurrent: Tier
    var cscaProvenance: Tier?
    /// The issuer's on-chain ML-DSA key, when published. Callers bind HAVID and
    /// header signatures to this rather than to anything in the credential.
    var issuerPublicKey: Data?

    static func unreachable(_ why: String) -> RegistryReadResult {
        RegistryReadResult(
            reachedChain: false,
            issuerRegistered: .unknown(why),
            notRevoked: .unknown(why),
            rootCurrent: .unknown(why),
            cscaProvenance: nil,
            issuerPublicKey: nil
        )
    }
}

/// The anchor a read is checked against: revocation and root live on the chain
/// the credential is actually anchored on, which is not necessarily the
/// issuer's identity chain.
struct AnchorTarget: Sendable {
    var rpcURL: String
    /// The RevocationRegistry the anchor names. Nil falls back to the identity
    /// chain's, which is only correct when they are the same chain.
    var revocationRegistry: String?
    var batchRoot: String?
    var batchTxHash: String?

    init(
        rpcURL: String,
        revocationRegistry: String? = nil,
        batchRoot: String? = nil,
        batchTxHash: String? = nil
    ) {
        self.rpcURL = rpcURL
        self.revocationRegistry = revocationRegistry
        self.batchRoot = batchRoot
        self.batchTxHash = batchTxHash
    }
}

struct OnChainRegistryReader: Sendable {

    let config: RegistryConfig
    private let session: URLSession

    init(config: RegistryConfig, session: URLSession = .shared) {
        self.config = config
        self.session = session
    }

    /// Read whatever the supplied inputs support.
    ///
    /// - `did` alone: `issuerRegistered` plus the issuer key.
    /// - plus `cid` and an `anchor`: `notRevoked`.
    /// - plus the anchor's `batchRoot` AND `batchTxHash`: `rootCurrent`.
    /// - plus `cscaCertIdHex` and a configured CSCA registry: `cscaProvenance`.
    ///
    /// Everything not covered stays `unknown` with the reason. Nothing here
    /// throws for an unreachable chain, because being offline is not a verdict.
    func read(
        did: String,
        cid: String? = nil,
        issuedAtSec: Int64 = 0,
        cscaCertIdHex: String? = nil,
        anchor: AnchorTarget? = nil
    ) async -> RegistryReadResult {
        guard let identityRPC = try? EvmRpcClient(urlString: config.rpcURL, session: session) else {
            return .unreachable("No usable RPC endpoint is configured")
        }
        var reached = false

        // issuerRegistered
        var issuerRegistered: Tier = .unknown("Could not reach the identity chain")
        let isActiveCall = ChainABI.selector("isActive(string)")
            + ChainABI.word(0x20)
            + ChainABI.stringTail(did)
        if let hex = try? await identityRPC.ethCall(to: config.identityRegistry, data: isActiveCall),
           let active = ChainABI.decodeBool(hex) {
            reached = true
            issuerRegistered = active
                ? .pass
                : .fail("Issuer is not registered, or has been deactivated on-chain")
        }

        // The issuer's published key.
        var issuerPublicKey: Data?
        let pubkeyCall = ChainABI.selector("getIssuerPubkey(string)")
            + ChainABI.word(0x20)
            + ChainABI.stringTail(did)
        if let hex = try? await identityRPC.ethCall(to: config.identityRegistry, data: pubkeyCall) {
            reached = true
            issuerPublicKey = ChainABI.decodeFirstBytes(hex)
        }

        // notRevoked and rootCurrent, on the anchor's chain.
        var notRevoked: Tier = .unknown("No anchor chain to read revocation on")
        var rootCurrent: Tier = .unknown("Credential carries no anchor for a readable chain")
        if let anchor,
           let anchorRPC = try? EvmRpcClient(urlString: anchor.rpcURL, session: session) {
            let registry = anchor.revocationRegistry?.isEmpty == false
                ? anchor.revocationRegistry!
                : config.revocationRegistry

            if let cid {
                if let cidWord = ChainABI.bytes32(hex: cid) {
                    let call = ChainABI.selector("isRevoked(string,bytes32)")
                        + ChainABI.word(0x40)
                        + cidWord
                        + ChainABI.stringTail(did)
                    if let hex = try? await anchorRPC.ethCall(to: registry, data: call),
                       let revoked = ChainABI.decodeBool(hex) {
                        reached = true
                        notRevoked = revoked ? .fail("Credential has been revoked on-chain") : .pass
                    } else {
                        notRevoked = .unknown("Could not read the revocation registry")
                    }
                } else {
                    // A cid that will not decode cannot be asked about. Encoding
                    // it as bytes32(0) would ask a well-formed question about a
                    // different credential and get back "not revoked".
                    notRevoked = .unknown("Credential id is not valid hex")
                }
            } else {
                notRevoked = .unknown("No credential id supplied")
            }

            // ADR-0022 amendment: `rootCurrent` is a provenance question, not a
            // freshness one. A root counts when the anchor transaction really
            // emitted RootUpdated for this issuer and root, so the tier needs
            // the tx hash and does not run without it.
            if let root = anchor.batchRoot, !root.isEmpty,
               let txHash = anchor.batchTxHash, !txHash.isEmpty {
                // `try?` on a method returning an optional gives a double
                // optional, so this flattens rather than binding the inner nil
                // as a value: a node that does not know the hash and a node we
                // could not reach are both "could not read", not "not anchored".
                if let receipt = (try? await anchorRPC.transactionReceipt(txHash)) ?? nil {
                    reached = true
                    rootCurrent = Self.rootWasAnchored(
                        receipt, registry: registry, did: did, batchRoot: root
                    )
                        ? .pass
                        : .fail("Anchor transaction did not publish this root for this issuer")
                } else {
                    rootCurrent = .unknown("Could not read the anchor transaction")
                }
            } else if anchor.batchRoot?.isEmpty == false {
                rootCurrent = .unknown("Anchor carries a root but no transaction hash to prove it")
            }
        }

        // cscaProvenance (passports only).
        var cscaProvenance: Tier?
        if let certIdHex = cscaCertIdHex, let cscaRegistry = config.cscaRegistry {
            if let certWord = ChainABI.bytes32(hex: certIdHex) {
                let call = ChainABI.selector("isValidAt(bytes32,uint64)")
                    + certWord
                    + ChainABI.word(UInt64(max(0, issuedAtSec)))
                if let hex = try? await identityRPC.ethCall(to: cscaRegistry, data: call),
                   let valid = ChainABI.decodeBool(hex) {
                    reached = true
                    cscaProvenance = valid
                        ? .pass
                        : .fail("Passport CSCA certificate was not anchored or not valid at issuance")
                } else {
                    cscaProvenance = .unknown("Could not read the CSCA registry")
                }
            } else {
                cscaProvenance = .unknown("CSCA certificate id is not valid hex")
            }
        }

        return RegistryReadResult(
            reachedChain: reached,
            issuerRegistered: issuerRegistered,
            notRevoked: notRevoked,
            rootCurrent: rootCurrent,
            cscaProvenance: cscaProvenance,
            issuerPublicKey: issuerPublicKey
        )
    }

    /// True when `receipt` holds a `RootUpdated` log from `registry` binding
    /// this issuer and root.
    ///
    /// Topics only, which is what makes it cheap and unambiguous: topic0 is the
    /// event signature hash, topic1 is `keccak256(utf8(did))` because the
    /// indexed string is stored as its hash, and topic2 is the root word.
    static func rootWasAnchored(
        _ receipt: EvmRpcClient.TxReceipt,
        registry: String,
        did: String,
        batchRoot: String
    ) -> Bool {
        let topic0 = Hex.encode(
            Keccak256.hash("RootUpdated(string,string,bytes32,uint256,uint256)")
        )
        let topic1 = Hex.encode(Keccak256.hash(did))
        let wantedRoot = Hex.topic32(batchRoot)
        let wantedRegistry = registry.lowercased()

        for log in receipt.logs where log.address.lowercased() == wantedRegistry {
            guard log.topics.count >= 3 else { continue }
            if log.topics[0].lowercased() == topic0,
               log.topics[1].lowercased() == topic1,
               Hex.topic32(log.topics[2]) == wantedRoot {
                return true
            }
        }
        return false
    }
}
