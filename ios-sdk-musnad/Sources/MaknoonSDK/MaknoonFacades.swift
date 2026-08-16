import Foundation

// The facade protocols. These, the value types alongside them, and ``MaknoonSDK``
// are the ONLY supported public surface.
//
// The canonical contract is `the wire-format spec` sections
// 3.1 to 3.9; changes require an ADR touch (ADR-0016). Its section 2 fixes how
// the shared surface is spelled in Swift: `async throws` for an asynchronous
// call, `Data` for bytes, `TimeInterval` for a duration, `AsyncStream` for a
// stream.
//
// Every protocol is `Sendable` so ``MaknoonSDK`` can be held across actors,
// which a host has to do: it is constructed once at launch and used from both
// the main actor and background work.

/// Long-term identity key, the Identity Sandwich delegation lifecycle, and the
/// single identity-to-hardware seam.
public protocol MusnadIdentity: Sendable {

    // MARK: delegation lifecycle and status

    func holderDID() async throws -> String
    func hasActiveDelegation(policy: DelegationPolicy?) async -> Bool
    func createDelegation(lifetime: TimeInterval, scope: [DelegationScope]) async throws -> Delegation
    func revokeActiveDelegation() async throws
    func currentStatus() async -> IdentityStatus

    // MARK: identity lifecycle

    func hasIdentity() async -> Bool
    func hasPassphrase() async throws -> Bool

    /// Create a brand-new identity from fresh entropy.
    ///
    /// Returns status only. The mnemonic is never returned: reveal it under
    /// biometric via ``revealRecoveryWords(_:)``.
    func createIdentity(passphrase: String) async throws -> IdentityStatus
    func restoreFromMnemonic(words: [String], passphrase: String) async throws -> IdentityStatus
    func restoreFromEncryptedBackup(blob: Data, passphrase: String) async throws -> IdentityStatus

    /// Wipe the identity and drop the wrap key.
    func reset() async throws

    // MARK: secret-safe operations (section 3.2.1; secrets never leave the SDK)

    /// Reveal the recovery phrase to `body`, biometric-gated. The words are
    /// dropped on return.
    ///
    /// A closure and not a getter, and this is not a stylistic preference: a
    /// `recoveryWords() -> [String]` accessor would hand a holder's mnemonic to
    /// every embedding host, which breaks the trust contract outright and makes
    /// the SDK unembeddable by a regulated institution.
    func revealRecoveryWords<T: Sendable>(
        _ body: @Sendable ([String]) async throws -> T
    ) async throws -> T

    /// The encrypted backup blob. The raw entropy never leaves the SDK.
    func exportEncryptedBackup() async throws -> Data

    /// Sign with the long-term master key: a signing oracle. The key never leaves.
    func signWithMaster(_ message: Data) async throws -> Data

    /// Enrol a hardware device as an Identity Sandwich second factor.
    ///
    /// The only identity-to-hardware seam. ``MaknoonHardware`` itself stays
    /// identity-agnostic, so the brand boundary holds without duplicating
    /// transport code (facade contract section 0.1).
    func enrollSecondFactor(_ device: DeviceRef) async throws
}

/// Credential storage and selective disclosure.
public protocol MusnadCredentials: Sendable {
    func listCredentials() async throws -> [CredentialSummary]
    func credentialDetail(_ id: CredentialID) async throws -> CredentialDetail

    /// Decrypt and yield the requested claim values to `body`, gated by a
    /// Class-3 biometric prompt. The values are dropped before this returns.
    ///
    /// A host that copies them out of `body` has taken plaintext into its own
    /// memory and owns that; the SDK's obligation is not to hand it over
    /// unasked.
    func disclose<T: Sendable>(
        _ id: CredentialID,
        keys: Set<String>,
        _ body: @Sendable ([String: ClaimValue]) async throws -> T
    ) async throws -> T

    func refreshStatus(_ id: CredentialID) async throws -> CredentialStatus
}

/// Issuance. E-passport only at this stage (NFC chip plus CSCA passive auth).
public protocol MusnadIssuance: Sendable {
    func resolvePickup(url: URL) async throws -> IssuancePreview
    func acceptIssuance(_ preview: IssuancePreview) async throws -> CredentialID
    func readPassport(_ session: PassportReadSession) async throws -> PassportFields
    func submitPassportIssuance(
        issuerDID: String,
        passport: PassportFields
    ) async throws -> CredentialID
}

/// Selective-disclosure presentation and tiered verification.
public protocol MusnadPresentation: Sendable {
    func resolveRequest(url: URL) async throws -> PresentationRequest
    func present(
        request: PresentationRequest,
        disclose: Set<String>,
        includePIIHandoff: Bool
    ) async throws -> PresentationVerdict
    func verifyReceived(_ presentation: ReceivedPresentation) async throws -> VerificationResult
}

/// Lazy, cached on-chain identity status reads.
public protocol MusnadChainClient: Sendable {
    func issuerStatus(did: String) async throws -> IssuerStatus
    func credentialStatus(issuerDID: String, cid: Data) async throws -> CredentialStatus
}

/// The Maknoon multi-chain self-custody digital-asset wallet.
///
/// One shape across five networks that are three genuinely different ledger
/// models. What differs is documented per method in the facade contract's
/// section 3.7.2 rather than forked into per-model methods, because a
/// `payInvoice` and a `buildPsbt` would fracture the API every integrator codes
/// against for nothing the payload does not already carry.
public protocol MaknoonWallet: Sendable {
    func accounts(network: Network) async throws -> [WalletAccount]
    func assets(_ account: WalletAccount) async throws -> [Asset]
    func receiveAddress(_ account: WalletAccount) async throws -> ReceiveAddress
    func buildSend(_ request: SendRequest) async throws -> UnsignedTx
    func signAndBroadcast(_ tx: UnsignedTx, signer: Signer) async throws -> TxHash
    /// The concrete chains available within an ecosystem.
    func chains(kind: NetworkKind) async throws -> [Chain]
}

/// The hardware-device layer. Identity-agnostic plumbing.
public protocol MaknoonHardware: Sendable {
    func enrolledDevices() async throws -> [DeviceRef]
    func discover(kind: DeviceKind, transport: Transport) -> AsyncStream<DiscoveredDevice>
    func enroll(_ device: DiscoveredDevice, options: EnrollOptions) async throws -> DeviceRef
    func sign(_ tx: UnsignedTx, with device: DeviceRef) async throws -> SignedTx
}
