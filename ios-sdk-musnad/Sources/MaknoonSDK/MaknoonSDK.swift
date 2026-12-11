import Foundation

/// The embeddable Maknoon SDK: the single umbrella a host app constructs once at
/// launch to get Musnad identity and the Maknoon self-custody wallet.
///
/// Retain one instance for the app's lifetime. Re-initialising invalidates
/// in-memory ephemeral key handles, so a fresh instance per screen would drop a
/// live delegation.
///
/// ```swift
/// let sdk = try MaknoonSDK(config: MaknoonConfig(
///     mode: .softwareOnly,
///     allowedIssuerHosts: ["issuer.example.com"],
///     pinnedFingerprintsByHost: ["issuer.example.com": [fingerprint]]
/// ))
/// let status = try await sdk.chain.issuerStatus(did: issuerDID)
/// ```
public final class MaknoonSDK: Sendable {

    /// The SDK's own version, which tracks the release line rather than a
    /// separate package version.
    ///
    /// Checked against `ios-app-maknoon/project.yml`'s `MARKETING_VERSION`
    /// by `scripts/check-sdk-facade.sh`. This is the value a bug report quotes,
    /// so a constant that disagrees with the artifact a host resolved names a
    /// release that never existed. A version only a human keeps in step does not
    /// stay in step.
    public static let version = "0.7.4"

    public let identity: any MusnadIdentity
    public let credentials: any MusnadCredentials
    public let issuance: any MusnadIssuance
    public let presentation: any MusnadPresentation
    public let chain: any MusnadChainClient
    public let wallet: any MaknoonWallet
    public let hardware: any MaknoonHardware

    private let config: MaknoonConfig

    /// Construct the SDK.
    ///
    /// Throws ``MaknoonError/configuration(_:)`` when a trust-contract invariant
    /// is not met. Validation is here rather than at first use on purpose: an
    /// empty pin set is a misconfiguration a host should learn about at launch,
    /// not on the first credential presentation in front of a user.
    public init(config: MaknoonConfig) throws {
        try Self.validate(config)
        self.config = config

        let credentialStore = try CredentialStoreHandle()
        self.identity = MusnadIdentityImpl(config: config)
        self.credentials = MusnadCredentialsImpl(config: config, store: credentialStore)
        self.issuance = MusnadIssuanceImpl(config: config, store: credentialStore)
        self.presentation = MusnadPresentationImpl(config: config)
        self.chain = MusnadChainClientImpl(config: config)
        self.wallet = MaknoonWalletImpl(config: config)
        self.hardware = MaknoonHardwareImpl(config: config)
    }

    /// Classify an incoming URL.
    ///
    /// Scheme, host-allowlist and parameter validation happen inside the SDK
    /// before any cryptographic operation. The SDK never registers URL schemes
    /// itself; hosts forward their own deep links here first.
    public func classify(_ url: URL) -> MusnadDeepLink {
        DeepLinkClassifier(allowedHosts: config.allowedIssuerHosts).classify(url)
    }

    // MARK: - configuration invariants

    static func validate(_ config: MaknoonConfig) throws {
        guard !config.allowedIssuerHosts.isEmpty else {
            throw MaknoonError.configuration(
                "allowedIssuerHosts is empty, which would accept a pickup or presentation link from any host"
            )
        }
        for host in config.allowedIssuerHosts where host.trimmingCharacters(in: .whitespaces).isEmpty {
            throw MaknoonError.configuration("allowedIssuerHosts contains a blank host")
        }
        // A host present in the pin map with an empty set is worse than absent:
        // absent means "CA trust, fail-safe", while empty reads as "pinned" to
        // anyone auditing the config and pins nothing.
        for (host, pins) in config.pinnedFingerprintsByHost where pins.isEmpty {
            throw MaknoonError.configuration(
                "pinnedFingerprintsByHost[\(host)] is empty; remove the host to use CA trust, or supply a pin"
            )
        }
        guard config.defaultDelegationLifetime > 0 else {
            throw MaknoonError.configuration("defaultDelegationLifetime must be positive")
        }
        if let rpc = config.chainRpcURL {
            guard let scheme = rpc.scheme?.lowercased(), scheme == "https" || scheme == "http" else {
                throw MaknoonError.configuration("chainRpcURL must be an http(s) URL")
            }
        }
    }
}
