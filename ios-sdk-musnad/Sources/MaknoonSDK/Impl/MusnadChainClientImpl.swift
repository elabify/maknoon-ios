import Foundation

/// ``MusnadChainClient`` over the engine's registry reader: read-only, no issuer
/// and no verifier server in the loop.
///
/// This is the surface the reference app is migrated onto in 0.7.2, chosen
/// because it has no persistence coupling: the reads answer from the chain, so
/// the engine slice moves into the package whole rather than needing the app's
/// credential store to come with it.
struct MusnadChainClientImpl: MusnadChainClient {

    let config: MaknoonConfig
    /// Injected so the registry reads are testable without a network.
    var session: URLSession = .shared

    private func registryConfig() throws -> RegistryConfig {
        guard let rpc = config.chainRpcURL?.absoluteString else {
            throw MaknoonError.configuration("No chain RPC configured for status reads")
        }
        var base = RegistryConfig.sepolia(rpcURL: rpc)
        if let identity = config.identityRegistryAddress { base.identityRegistry = identity }
        if let revocation = config.revocationRegistryAddress { base.revocationRegistry = revocation }
        return base
    }

    func issuerStatus(did: String) async throws -> IssuerStatus {
        guard !did.isEmpty else {
            throw MaknoonError.invalidRequest("Issuer DID is empty")
        }
        let reader = OnChainRegistryReader(config: try registryConfig(), session: session)
        let result = await reader.read(did: did)

        // `registered` and `active` are separate questions and the registry
        // answers them separately: a deactivated issuer is still registered and
        // still has a published key. Deriving one from the other would report a
        // deactivated issuer as never registered, which points an operator at
        // the wrong incident.
        return IssuerStatus(
            did: did,
            registered: (result.issuerPublicKey?.isEmpty == false)
                || result.issuerRegistered == .pass,
            active: result.issuerRegistered == .pass,
            // The registry exposes an epoch per issuer, and this read does not
            // fetch it. Nil is honest; zero would read as epoch zero.
            currentEpoch: nil
        )
    }

    func credentialStatus(issuerDID: String, cid: Data) async throws -> CredentialStatus {
        guard !issuerDID.isEmpty else {
            throw MaknoonError.invalidRequest("Issuer DID is empty")
        }
        guard !cid.isEmpty else {
            throw MaknoonError.invalidRequest("Credential id is empty")
        }
        guard let rpc = config.chainRpcURL?.absoluteString else {
            throw MaknoonError.configuration("No chain RPC configured for status reads")
        }

        // The configured RPC doubles as the anchor chain here. That is only
        // right when the credential is anchored on the same chain the issuer's
        // identity lives on, and `MaknoonConfig` carries one URL rather than a
        // per-chain map, so it cannot express anything better. Recorded as a
        // known gap in the facade contract section 6.2.
        let reader = OnChainRegistryReader(config: try registryConfig(), session: session)
        let result = await reader.read(
            did: issuerDID,
            cid: Hex.encode(cid),
            anchor: AnchorTarget(rpcURL: rpc)
        )

        return CredentialStatus(
            issuerActive: result.issuerRegistered.asOptionalBool,
            // Inverted deliberately: the tier is "not revoked", the field is
            // "revoked". Passing the tier straight through would report every
            // healthy credential as revoked.
            revoked: result.notRevoked.asOptionalBool.map { !$0 },
            // A bare reference read supplies no batch root or anchor
            // transaction, so this tier cannot run. Nil rather than false.
            rootCurrent: nil,
            checkedAtSec: Int64(Date().timeIntervalSince1970),
            online: result.reachedChain
        )
    }
}

extension Tier {
    /// `nil` for `unknown`, which is the whole point: an unreachable chain must
    /// not arrive at a caller as a definite `false`.
    var asOptionalBool: Bool? {
        switch self {
        case .pass: return true
        case .fail: return false
        case .unknown: return nil
        }
    }
}
