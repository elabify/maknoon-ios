import Foundation

/// Public configuration for the embeddable ``MaknoonSDK``.
///
/// The canonical contract both platforms implement is
/// `the wire-format spec` section 3.1; changes require an ADR
/// touch (ADR-0016).
///
/// Registry addresses and the chain RPC are optional: when omitted the SDK
/// prefers values discovered from the issuer well-known doc and the verifier
/// `/v1/info` (ADR-0054), falling back to the bundled Sepolia deployment. A host
/// RPC override is honoured when supplied.
public struct MaknoonConfig: Sendable {

    public enum Mode: Sendable, Hashable {
        case trezorBacked
        case softwareOnly
    }

    public var mode: Mode

    /// Issuer pickup and presentation hosts allowed for deep-link validation.
    /// Must be non-empty: an empty allowlist would accept any host.
    public var allowedIssuerHosts: Set<String>

    /// host -> RPO-256 fingerprints of the certificate public key. Must be
    /// non-empty per host, for the same reason.
    public var pinnedFingerprintsByHost: [String: Set<Data>]

    /// Optional host RPC override for on-chain status reads.
    ///
    /// Known gap, recorded in the facade contract section 6.2: a
    /// credential's anchors are per chain, and revocation and
    /// root are read on the ANCHOR's chain, so one URL cannot express the
    /// question. A credential anchored only on a chain the host has no RPC for
    /// reports its root tier unknown rather than failing.
    public var chainRpcURL: URL?

    /// Optional; else discovered from the issuer well-known doc or verifier info.
    public var identityRegistryAddress: String?
    /// Optional; else discovered.
    public var revocationRegistryAddress: String?

    public var defaultDelegationLifetime: TimeInterval

    public var logSink: MaknoonLogSink

    public init(
        mode: Mode,
        allowedIssuerHosts: Set<String>,
        pinnedFingerprintsByHost: [String: Set<Data>],
        chainRpcURL: URL? = nil,
        identityRegistryAddress: String? = nil,
        revocationRegistryAddress: String? = nil,
        defaultDelegationLifetime: TimeInterval = 86_400,
        logSink: MaknoonLogSink = SilentLogSink()
    ) {
        self.mode = mode
        self.allowedIssuerHosts = allowedIssuerHosts
        self.pinnedFingerprintsByHost = pinnedFingerprintsByHost
        self.chainRpcURL = chainRpcURL
        self.identityRegistryAddress = identityRegistryAddress
        self.revocationRegistryAddress = revocationRegistryAddress
        self.defaultDelegationLifetime = defaultDelegationLifetime
        self.logSink = logSink
    }
}

/// Host-suppliable log sink.
///
/// The SDK guarantees no log line carries plaintext claim values, key bytes, or
/// DIDs. DIDs are pseudonyms rather than names, and they are still stable
/// correlators across sessions, so they are redacted too.
public protocol MaknoonLogSink: Sendable {
    func log(_ event: MaknoonLogEvent)
}

/// The default: drops everything.
///
/// A no-op rather than `print`. A framework that logs by default writes a
/// host's identity activity into the device console, where any other process
/// with log access can read the pattern even without the content.
public struct SilentLogSink: MaknoonLogSink {
    public init() {}
    public func log(_ event: MaknoonLogEvent) {}
}

public struct MaknoonLogEvent: Sendable, Hashable {
    public enum Level: Sendable, Hashable { case debug, info, warn, error }
    public enum Category: Sendable, Hashable {
        case identity, credentials, issuance, presentation, chain, wallet, hardware
    }

    public let level: Level
    public let category: Category
    /// Must be PII-safe.
    public let message: String
    /// Must be PII-safe.
    public let context: [String: String]

    public init(
        level: Level,
        category: Category,
        message: String,
        context: [String: String] = [:]
    ) {
        self.level = level
        self.category = category
        self.message = message
        self.context = context
    }
}

/// Typed errors the facade throws, per the facade contract's section 3.1.
public enum MaknoonError: Error, LocalizedError, Sendable, Equatable {

    /// The user denied a device or biometric approval.
    case userCancelled(String)

    /// Trezor-backed mode was requested but the firmware lacks FIPS-204 support.
    case trezorFirmwareUnavailable

    /// A configured pin did not match the negotiated certificate. Fail-closed.
    case pinningFailure(host: String)

    /// The deep link or request failed validation before any crypto ran.
    case invalidRequest(String)

    /// No credential satisfied the requested claims or filters.
    case noMatchingCredential

    /// A network or backend call failed.
    case network(String)

    /// A configuration invariant was violated, or a surface is not wired in this
    /// build. Both are the host's cue to stop rather than retry.
    case configuration(String)

    /// The issuer accepted the request but has not finished minting.
    ///
    /// Not a failure. A holder polls a pickup URL until it goes ready, so this
    /// is the ordinary answer for most of that window, and a caller has to tell
    /// it apart from a real fault: still-minting means poll again, while
    /// ``network(_:)`` means back off or surface something. Folding it into
    /// ``network(_:)`` makes both look the same to a poll loop, which is how a
    /// pending-pickup store comes to treat every not-ready answer as a transient
    /// outage.
    case issuanceNotReady(estimatedReadyAtSec: Int64?)

    public var errorDescription: String? {
        switch self {
        case .userCancelled(let m): return m
        case .trezorFirmwareUnavailable: return "Trezor FIPS-204 firmware unavailable"
        case .pinningFailure(let host): return "Certificate pinning failed for \(host)"
        case .invalidRequest(let m): return m
        case .noMatchingCredential: return "No matching credential"
        case .network(let m): return m
        case .configuration(let m): return m
        case .issuanceNotReady: return "Issuance is not ready yet"
        }
    }
}
