import Foundation

// The stable, host-facing value types. Deliberately decoupled from the engine's
// own types, which live in `MusnadEngine` and are not exported: a host that
// could see an engine type would be coupled to an internal it cannot be
// promised anything about.
//
// The type and naming map these follow is the facade contract's section 2 table.

// MARK: - Identity (Musnad)

/// A scope a delegation is authorised for.
public enum DelegationScope: Sendable, Hashable {
    case presentCredentials
    case signChallenge
}

/// Optional binding a caller can require of the active delegation.
public struct DelegationPolicy: Sendable, Hashable {
    public var requiredScopes: Set<DelegationScope>
    /// Minimum remaining lifetime, in seconds.
    public var minRemaining: TimeInterval?

    public init(requiredScopes: Set<DelegationScope> = [], minRemaining: TimeInterval? = nil) {
        self.requiredScopes = requiredScopes
        self.minRemaining = minRemaining
    }
}

/// Public view of a delegation: the certificate bytes, never the wrapped secret key.
public struct Delegation: Sendable, Hashable {
    public let certBytes: Data
    public let issuedAtSec: Int64
    public let expiresAtSec: Int64

    public init(certBytes: Data, issuedAtSec: Int64, expiresAtSec: Int64) {
        self.certBytes = certBytes
        self.issuedAtSec = issuedAtSec
        self.expiresAtSec = expiresAtSec
    }
}

/// UI-facing snapshot. Never carries secret-key material.
public struct IdentityStatus: Sendable, Hashable {
    public let holderDID: String
    public let mode: MaknoonConfig.Mode
    public let hasActiveDelegation: Bool
    public let delegationExpiresAtSec: Int64?
    public let secondFactorEnrolled: Bool

    public init(
        holderDID: String,
        mode: MaknoonConfig.Mode,
        hasActiveDelegation: Bool,
        delegationExpiresAtSec: Int64?,
        secondFactorEnrolled: Bool
    ) {
        self.holderDID = holderDID
        self.mode = mode
        self.hasActiveDelegation = hasActiveDelegation
        self.delegationExpiresAtSec = delegationExpiresAtSec
        self.secondFactorEnrolled = secondFactorEnrolled
    }
}

// MARK: - Credentials (Musnad)

/// Opaque credential identifier (the credential `cid`).
public struct CredentialID: Sendable, Hashable, CustomStringConvertible {
    public let value: String
    public init(_ value: String) { self.value = value }
    public var description: String { value }
}

/// A single disclosed claim value.
public indirect enum ClaimValue: Sendable, Hashable {
    case text(String)
    case number(Double)
    case bool(Bool)
    case nested([String: ClaimValue])
    case items([ClaimValue])
    case null
}

/// Listing row: metadata only, no claim plaintext.
public struct CredentialSummary: Sendable, Hashable {
    public let id: CredentialID
    public let issuerDID: String
    public let schema: String?
    public let issuedAtSec: Int64
    public let expiresAtSec: Int64?
    public let title: String?

    public init(
        id: CredentialID,
        issuerDID: String,
        schema: String?,
        issuedAtSec: Int64,
        expiresAtSec: Int64?,
        title: String?
    ) {
        self.id = id
        self.issuerDID = issuerDID
        self.schema = schema
        self.issuedAtSec = issuedAtSec
        self.expiresAtSec = expiresAtSec
        self.title = title
    }
}

/// Redacted detail. Does not decrypt claim values; use
/// ``MusnadCredentials/disclose(_:keys:_:)``.
public struct CredentialDetail: Sendable, Hashable {
    public let summary: CredentialSummary
    /// Claim keys present in the sealed envelope, without their values.
    public let claimKeys: Set<String>
    public let status: CredentialStatus

    public init(summary: CredentialSummary, claimKeys: Set<String>, status: CredentialStatus) {
        self.summary = summary
        self.claimKeys = claimKeys
        self.status = status
    }
}

/// On-chain-aware status of a credential.
///
/// Every tier is optional, and nil means "could not determine", which is NOT the
/// same as false. Collapsing the two would report an unreachable chain as a
/// revoked credential.
public struct CredentialStatus: Sendable, Hashable {
    public let issuerActive: Bool?
    public let revoked: Bool?
    public let rootCurrent: Bool?
    public let checkedAtSec: Int64
    public let online: Bool

    public init(
        issuerActive: Bool?,
        revoked: Bool?,
        rootCurrent: Bool?,
        checkedAtSec: Int64,
        online: Bool
    ) {
        self.issuerActive = issuerActive
        self.revoked = revoked
        self.rootCurrent = rootCurrent
        self.checkedAtSec = checkedAtSec
        self.online = online
    }
}

// MARK: - Issuance (Musnad, e-passport only)

/// Host-provided platform session for an NFC passport read.
///
/// Empty by design: the platform NFC and camera lifecycle belongs to the host, so
/// this is the handle the host passes back in rather than a type the SDK defines
/// the shape of.
public protocol PassportReadSession: Sendable {}

/// A resolved issued-credential pickup awaiting host confirmation.
public struct IssuancePreview: Sendable, Hashable {
    public let issuerDID: String
    public let schema: String?
    public let claimKeys: Set<String>
    public let cid: CredentialID

    public init(issuerDID: String, schema: String?, claimKeys: Set<String>, cid: CredentialID) {
        self.issuerDID = issuerDID
        self.schema = schema
        self.claimKeys = claimKeys
        self.cid = cid
    }
}

/// Fields read from the passport chip (ICAO 9303) after CSCA passive authentication.
public struct PassportFields: Sendable, Hashable {
    public let documentNumber: String
    public let fullNameLatin: String
    public let nationality: String
    public let dateOfBirth: String
    public let dateOfExpiry: String
    public let sex: String?
    public let passiveAuthPassed: Bool
    public let cscaCountryCode: String?
    /// DG2 facial image bytes (JPEG or JPEG 2000), when read for a face match.
    public let faceImage: Data?

    public init(
        documentNumber: String,
        fullNameLatin: String,
        nationality: String,
        dateOfBirth: String,
        dateOfExpiry: String,
        sex: String?,
        passiveAuthPassed: Bool,
        cscaCountryCode: String?,
        faceImage: Data?
    ) {
        self.documentNumber = documentNumber
        self.fullNameLatin = fullNameLatin
        self.nationality = nationality
        self.dateOfBirth = dateOfBirth
        self.dateOfExpiry = dateOfExpiry
        self.sex = sex
        self.passiveAuthPassed = passiveAuthPassed
        self.cscaCountryCode = cscaCountryCode
        self.faceImage = faceImage
    }
}

// MARK: - Presentation (Musnad)

public struct PresentationRequest: Sendable, Hashable {
    public let verifierDID: String
    public let requestedClaims: Set<String>
    public let purpose: String?
    public let raw: URL

    public init(verifierDID: String, requestedClaims: Set<String>, purpose: String?, raw: URL) {
        self.verifierDID = verifierDID
        self.requestedClaims = requestedClaims
        self.purpose = purpose
        self.raw = raw
    }
}

public struct PresentationVerdict: Sendable, Hashable {
    public enum Decision: Sendable, Hashable { case grant, deny }

    public let decision: Decision
    public let reason: String?
    public let requestID: String?
    public let online: Bool

    public init(decision: Decision, reason: String?, requestID: String?, online: Bool) {
        self.decision = decision
        self.reason = reason
        self.requestID = requestID
        self.online = online
    }
}

/// A presentation received from another holder, to be verified locally and on
/// chain. Constructed by the host from the assembled QR or network-drop payload.
public struct ReceivedPresentation: Sendable, Hashable {
    public let presentationJSON: String
    public init(presentationJSON: String) { self.presentationJSON = presentationJSON }
}

/// Tiered verification result: local crypto, on chain, CSCA provenance, HAVID.
public struct VerificationResult: Sendable, Hashable {

    /// `unknown` is a first-class outcome and not a failure. An offline verifier
    /// can only ever reach it for the chain tiers, and treating it as a failure
    /// is what turns a subway ride into an invalid credential.
    public enum Tier: Sendable, Hashable { case pass, fail, unknown }

    public struct OnChainTiers: Sendable, Hashable {
        public let issuerRegistered: Tier
        public let credentialNotRevoked: Tier
        public let rootCurrent: Tier

        public init(issuerRegistered: Tier, credentialNotRevoked: Tier, rootCurrent: Tier) {
            self.issuerRegistered = issuerRegistered
            self.credentialNotRevoked = credentialNotRevoked
            self.rootCurrent = rootCurrent
        }
    }

    public let localCryptoValid: Bool
    public let onChain: OnChainTiers
    public let cscaProvenance: Tier
    public let havid: Tier

    public init(
        localCryptoValid: Bool,
        onChain: OnChainTiers,
        cscaProvenance: Tier,
        havid: Tier
    ) {
        self.localCryptoValid = localCryptoValid
        self.onChain = onChain
        self.cscaProvenance = cscaProvenance
        self.havid = havid
    }
}

// MARK: - Chain reads (Musnad)

public struct IssuerStatus: Sendable, Hashable {
    public let did: String
    public let registered: Bool
    public let active: Bool
    public let currentEpoch: Int64?

    public init(did: String, registered: Bool, active: Bool, currentEpoch: Int64?) {
        self.did = did
        self.registered = registered
        self.active = active
        self.currentEpoch = currentEpoch
    }
}

// MARK: - Deep links (Musnad)

public enum MusnadDeepLink: Sendable, Hashable {
    case issuancePickup(URL)
    case presentationRequest(URL)
    case unknown
}

// MARK: - Wallet (Maknoon)

/// A ledger ecosystem discriminator, which is what the UI's "Add Network" picker
/// chooses. CAIP-2 calls this level the namespace.
public enum NetworkKind: Sendable, Hashable, CaseIterable {
    case bitcoin, ethereum, solana, tron, lightning
}

/// A concrete chain within a network: the deployment the wallet talks to.
///
/// This is the level EIP-155 calls a chain id and CAIP-2 calls the `reference`
/// (`eip155:8453` is Base), so it is named `Chain` to match the interop
/// standards rather than the looser everyday usage. See ADR-0076.
///
/// `id` is the ecosystem-native identifier: an EVM chain id as a string, or
/// `devnet` / `nile` / `testnet3` elsewhere.
public struct Chain: Sendable, Hashable {
    public let id: String
    public let label: String
    public let isTestnet: Bool
    public let rpcURL: String?

    public init(id: String, label: String, isTestnet: Bool, rpcURL: String? = nil) {
        self.id = id
        self.label = label
        self.isTestnet = isTestnet
        self.rpcURL = rpcURL
    }
}

/// A ledger ecosystem bound to a concrete ``Chain``.
///
/// Every case carries a chain so "which chain" is asked identically across
/// ecosystems. Lightning exposes only mainnet today and is still modelled the
/// same way, because the alternative is a special case at every call site.
public enum Network: Sendable, Hashable {
    case bitcoin(chain: Chain)
    case ethereum(chain: Chain)
    case solana(chain: Chain)
    case tron(chain: Chain)
    case lightning(chain: Chain)

    public var chain: Chain {
        switch self {
        case .bitcoin(let c), .ethereum(let c), .solana(let c), .tron(let c), .lightning(let c):
            return c
        }
    }

    public var kind: NetworkKind {
        switch self {
        case .bitcoin: return .bitcoin
        case .ethereum: return .ethereum
        case .solana: return .solana
        case .tron: return .tron
        case .lightning: return .lightning
        }
    }
}

public struct WalletAccount: Sendable, Hashable, Identifiable {
    public let id: UUID
    public let network: Network
    public let label: String
    public let address: String

    public init(id: UUID, network: Network, label: String, address: String) {
        self.id = id
        self.network = network
        self.label = label
        self.address = address
    }
}

/// A balance entry: native, or a token.
public struct Asset: Sendable, Hashable {
    public enum Kind: Sendable, Hashable { case native, erc20, spl, trc20 }

    public let symbol: String
    public let name: String
    public let kind: Kind
    /// Contract or mint address. Nil if and only if native.
    public let contract: String?
    public let decimals: Int
    /// Smallest-unit balance as a decimal string.
    ///
    /// A string and not an integer type on purpose: wei does not fit `UInt64`,
    /// and `Decimal`/`Double` would round a balance. One representation across
    /// all five networks is the contract's cross-chain consistency rule.
    public let balance: String

    public init(
        symbol: String,
        name: String,
        kind: Kind,
        contract: String?,
        decimals: Int,
        balance: String
    ) {
        self.symbol = symbol
        self.name = name
        self.kind = kind
        self.contract = contract
        self.decimals = decimals
        self.balance = balance
    }
}

/// A receive destination.
///
/// Lightning has no address: `address` carries the bolt11 invoice and `uri` its
/// `lightning:` form. Bitcoin returns a freshly derived address each call.
public struct ReceiveAddress: Sendable, Hashable {
    public let address: String
    public let uri: String?

    public init(address: String, uri: String?) {
        self.address = address
        self.uri = uri
    }
}

/// A requested send. The fee and a human summary come back on the ``UnsignedTx``.
public struct SendRequest: Sendable, Hashable {
    public let account: WalletAccount
    /// For Lightning this carries the bolt11 to pay.
    public let toAddress: String
    /// Smallest-unit amount as a decimal string. May be empty for an
    /// amount-bearing Lightning invoice.
    public let amount: String
    /// Token contract for a token send; nil for native.
    public let tokenContract: String?

    public init(
        account: WalletAccount,
        toAddress: String,
        amount: String,
        tokenContract: String? = nil
    ) {
        self.account = account
        self.toAddress = toAddress
        self.amount = amount
        self.tokenContract = tokenContract
    }
}

public struct UnsignedTx: Sendable, Hashable {
    public let account: WalletAccount
    /// Opaque chain-specific payload; a PSBT for Bitcoin. Not host-interpretable.
    public let payload: Data
    public let feeEstimate: String
    /// Human-readable summary for the approval sheet.
    public let summary: String

    public init(account: WalletAccount, payload: Data, feeEstimate: String, summary: String) {
        self.account = account
        self.payload = payload
        self.feeEstimate = feeEstimate
        self.summary = summary
    }
}

public struct SignedTx: Sendable, Hashable {
    public let account: WalletAccount
    public let rawBytes: Data

    public init(account: WalletAccount, rawBytes: Data) {
        self.account = account
        self.rawBytes = rawBytes
    }
}

public struct TxHash: Sendable, Hashable, CustomStringConvertible {
    public let value: String
    public init(_ value: String) { self.value = value }
    public var description: String { value }
}

/// Who signs. Software versus hardware is an argument, never a separate method.
public enum Signer: Sendable, Hashable {
    case software
    case device(DeviceRef)
}

// MARK: - Hardware (Maknoon)

public enum DeviceKind: Sendable, Hashable, CaseIterable {
    case ledger, trezor, yubikey, seedSigner
}

public enum Transport: Sendable, Hashable, CaseIterable {
    case ble, usb, nfc, relay, qr
}

/// A device seen during discovery, not yet enrolled.
public struct DiscoveredDevice: Sendable, Hashable {
    public let kind: DeviceKind
    public let transport: Transport
    public let displayName: String
    /// Transport-scoped handle, opaque to the host.
    public let transportHandle: String

    public init(
        kind: DeviceKind,
        transport: Transport,
        displayName: String,
        transportHandle: String
    ) {
        self.kind = kind
        self.transport = transport
        self.displayName = displayName
        self.transportHandle = transportHandle
    }
}

/// Options for enrolling a device: hidden (passphrase) wallet, derivation-path
/// override.
public struct EnrollOptions: Sendable, Hashable {
    public let label: String?
    public let passphrase: String?
    public let derivationPathOverride: String?

    public init(
        label: String? = nil,
        passphrase: String? = nil,
        derivationPathOverride: String? = nil
    ) {
        self.label = label
        self.passphrase = passphrase
        self.derivationPathOverride = derivationPathOverride
    }
}

/// A stable reference to an enrolled device.
public struct DeviceRef: Sendable, Hashable, Identifiable {
    public let id: UUID
    public let kind: DeviceKind
    public let label: String
    public let serial: String?

    public init(id: UUID, kind: DeviceKind, label: String, serial: String?) {
        self.id = id
        self.kind = kind
        self.label = label
        self.serial = serial
    }
}
