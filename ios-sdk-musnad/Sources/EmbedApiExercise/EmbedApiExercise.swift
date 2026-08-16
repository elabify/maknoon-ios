// A compile gate, not a test.
//
// It calls every facade method from a target whose ONLY dependency is the
// `MaknoonSDK` product, which proves two things a test suite does not:
//
//  1. Every method is reachable from outside, with the signature a host sees.
//  2. No engine type leaked into a public signature. If a facade method took or
//     returned a `MusnadEngine` type, naming it here would need
//     `import MusnadEngine`, and this target cannot import it: the module is not
//     among its dependencies, so it is not on its search path.
//
// Point 2 only holds because the engine is not a separate module a dependency
// graph could pull in transitively. A gate like this that sits downstream of a
// module the consumer CAN import proves reachability and nothing about leakage.
//
// DELIBERATELY NO ASSERTIONS. Nothing is called at runtime. Most of the surface
// throws in this build, so an assertion would only be re-testing the deferral;
// the value is entirely in whether this file COMPILES.
//
// To verify the boundary is real, uncomment the next line: it must fail with
// "no such module 'MusnadEngine'". If it ever compiles, the package has grown a
// second product and the guarantee is gone.
//
// import MusnadEngine

import Foundation
import MaknoonSDK

/// Exercises the whole facade. Never invoked.
public enum EmbedApiExercise {

    public static func construct() throws -> MaknoonSDK {
        let config = MaknoonConfig(
            mode: .softwareOnly,
            allowedIssuerHosts: ["issuer.example.com"],
            pinnedFingerprintsByHost: ["issuer.example.com": [Data(repeating: 0xAB, count: 32)]],
            chainRpcURL: URL(string: "https://rpc.example.com"),
            identityRegistryAddress: nil,
            revocationRegistryAddress: nil,
            defaultDelegationLifetime: 86_400,
            logSink: CollectingLogSink()
        )
        return try MaknoonSDK(config: config)
    }

    public static func umbrella(_ sdk: MaknoonSDK, url: URL) -> MusnadDeepLink {
        _ = MaknoonSDK.version
        _ = sdk.identity
        _ = sdk.credentials
        _ = sdk.issuance
        _ = sdk.presentation
        _ = sdk.chain
        _ = sdk.wallet
        _ = sdk.hardware
        return sdk.classify(url)
    }

    public static func identity(_ sdk: MaknoonSDK, device: DeviceRef) async throws {
        let identity = sdk.identity
        _ = try await identity.holderDID()
        _ = await identity.hasActiveDelegation(
            policy: DelegationPolicy(requiredScopes: [.presentCredentials], minRemaining: 60)
        )
        _ = try await identity.createDelegation(lifetime: 3600, scope: [.signChallenge])
        try await identity.revokeActiveDelegation()
        _ = await identity.currentStatus()
        _ = await identity.hasIdentity()
        _ = try await identity.hasPassphrase()
        _ = try await identity.createIdentity(passphrase: "x")
        _ = try await identity.restoreFromMnemonic(words: ["a", "b"], passphrase: "x")
        _ = try await identity.restoreFromEncryptedBackup(blob: Data(), passphrase: "x")
        try await identity.reset()
        _ = try await identity.revealRecoveryWords { words in words.count }
        _ = try await identity.exportEncryptedBackup()
        _ = try await identity.signWithMaster(Data([0x01]))
        try await identity.enrollSecondFactor(device)
    }

    public static func credentials(_ sdk: MaknoonSDK, id: CredentialID) async throws {
        let credentials = sdk.credentials
        _ = try await credentials.listCredentials()
        _ = try await credentials.credentialDetail(id)
        _ = try await credentials.disclose(id, keys: ["givenName"]) { claims in claims.count }
        _ = try await credentials.refreshStatus(id)
    }

    public static func issuance(_ sdk: MaknoonSDK, url: URL, preview: IssuancePreview) async throws {
        let issuance = sdk.issuance
        _ = try await issuance.resolvePickup(url: url)
        _ = try await issuance.acceptIssuance(preview)
        _ = try await issuance.readPassport(HostPassportSession())
        _ = try await issuance.submitPassportIssuance(
            issuerDID: "did:elabify:sepolia:issuer:example",
            passport: PassportFields(
                documentNumber: "X",
                fullNameLatin: "X",
                nationality: "ARE",
                dateOfBirth: "1990-01-01",
                dateOfExpiry: "2030-01-01",
                sex: nil,
                passiveAuthPassed: true,
                cscaCountryCode: "ARE",
                faceImage: nil
            )
        )
    }

    public static func presentation(_ sdk: MaknoonSDK, url: URL) async throws {
        let presentation = sdk.presentation
        let request = try await presentation.resolveRequest(url: url)
        _ = try await presentation.present(
            request: request, disclose: ["givenName"], includePIIHandoff: false
        )
        _ = try await presentation.verifyReceived(ReceivedPresentation(presentationJSON: "{}"))
    }

    public static func chain(_ sdk: MaknoonSDK) async throws {
        _ = try await sdk.chain.issuerStatus(did: "did:elabify:sepolia:issuer:example")
        _ = try await sdk.chain.credentialStatus(
            issuerDID: "did:elabify:sepolia:issuer:example",
            cid: Data(repeating: 0x11, count: 32)
        )
    }

    public static func wallet(_ sdk: MaknoonSDK) async throws {
        let wallet = sdk.wallet
        let chains = try await wallet.chains(kind: .ethereum)
        guard let chain = chains.first else { return }
        let network = Network.ethereum(chain: chain)
        let accounts = try await wallet.accounts(network: network)
        guard let account = accounts.first else { return }
        _ = try await wallet.assets(account)
        _ = try await wallet.receiveAddress(account)
        let unsigned = try await wallet.buildSend(
            SendRequest(account: account, toAddress: "0x00", amount: "1", tokenContract: nil)
        )
        _ = try await wallet.signAndBroadcast(unsigned, signer: .software)

        // Every ecosystem, so a new `NetworkKind` case cannot be added without
        // this file failing to build.
        for kind in NetworkKind.allCases { _ = try await wallet.chains(kind: kind) }
    }

    public static func hardware(_ sdk: MaknoonSDK, tx: UnsignedTx) async throws {
        let hardware = sdk.hardware
        _ = try await hardware.enrolledDevices()
        for await discovered in hardware.discover(kind: .ledger, transport: .ble) {
            let ref = try await hardware.enroll(
                discovered,
                options: EnrollOptions(label: "Nano", passphrase: nil, derivationPathOverride: nil)
            )
            _ = try await hardware.sign(tx, with: ref)
            _ = Signer.device(ref)
            break
        }
        for kind in DeviceKind.allCases {
            for transport in Transport.allCases {
                _ = hardware.discover(kind: kind, transport: transport)
            }
        }
    }

    /// Every value type is constructed and every enum case named, so a facade
    /// change that alters a shape breaks this build rather than a host's.
    public static func valueTypes() -> [String] {
        let chain = Chain(id: "8453", label: "Base", isTestnet: false, rpcURL: nil)
        let account = WalletAccount(
            id: UUID(), network: .bitcoin(chain: chain), label: "Main", address: "bc1q"
        )
        let claim: ClaimValue = .nested([
            "a": .text("x"),
            "b": .number(1),
            "c": .bool(true),
            "d": .items([.null]),
        ])
        let verdict = VerificationResult(
            localCryptoValid: true,
            onChain: VerificationResult.OnChainTiers(
                issuerRegistered: .pass, credentialNotRevoked: .unknown, rootCurrent: .fail
            ),
            cscaProvenance: .unknown,
            havid: .pass
        )
        let errors: [MaknoonError] = [
            .userCancelled("x"),
            .trezorFirmwareUnavailable,
            .pinningFailure(host: "h"),
            .invalidRequest("x"),
            .noMatchingCredential,
            .network("x"),
            .configuration("x"),
            .issuanceNotReady(estimatedReadyAtSec: 1),
        ]
        let asset = Asset(
            symbol: "ETH", name: "Ether", kind: .native, contract: nil, decimals: 18, balance: "0"
        )
        let tx = UnsignedTx(account: account, payload: Data(), feeEstimate: "0", summary: "")
        return [
            String(describing: account),
            String(describing: claim),
            String(describing: verdict),
            String(describing: errors.count),
            String(describing: asset),
            String(describing: SignedTx(account: account, rawBytes: Data())),
            String(describing: TxHash("0x")),
            String(describing: ReceiveAddress(address: "a", uri: nil)),
            String(describing: tx),
            String(describing: Delegation(certBytes: Data(), issuedAtSec: 0, expiresAtSec: 1)),
            String(describing: IdentityStatus(
                holderDID: "d", mode: .trezorBacked, hasActiveDelegation: false,
                delegationExpiresAtSec: nil, secondFactorEnrolled: false
            )),
            String(describing: CredentialSummary(
                id: CredentialID("c"), issuerDID: "i", schema: nil,
                issuedAtSec: 0, expiresAtSec: nil, title: nil
            )),
            String(describing: CredentialDetail(
                summary: CredentialSummary(
                    id: CredentialID("c"), issuerDID: "i", schema: nil,
                    issuedAtSec: 0, expiresAtSec: nil, title: nil
                ),
                claimKeys: [],
                status: CredentialStatus(
                    issuerActive: nil, revoked: nil, rootCurrent: nil,
                    checkedAtSec: 0, online: false
                )
            )),
            String(describing: IssuerStatus(did: "d", registered: true, active: true, currentEpoch: 1)),
            String(describing: PresentationVerdict(
                decision: .grant, reason: nil, requestID: nil, online: true
            )),
            String(describing: DiscoveredDevice(
                kind: .trezor, transport: .usb, displayName: "T", transportHandle: "h"
            )),
            String(describing: DeviceRef(id: UUID(), kind: .yubikey, label: "Y", serial: nil)),
            String(describing: MaknoonLogEvent(level: .warn, category: .wallet, message: "m")),
            String(describing: MaknoonConfig.Mode.softwareOnly),
            String(describing: MusnadDeepLink.unknown),
        ]
    }
}

/// A host's own session type, which is the whole point of
/// ``PassportReadSession`` being an empty protocol: the platform NFC lifecycle
/// belongs to the host.
struct HostPassportSession: PassportReadSession {}

/// A host log sink, proving ``MaknoonLogSink`` is conformable from outside.
final class CollectingLogSink: MaknoonLogSink {
    func log(_ event: MaknoonLogEvent) {}
}
