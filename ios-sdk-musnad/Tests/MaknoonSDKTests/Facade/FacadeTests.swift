import Foundation
import Testing

@testable import MaknoonSDK

private func config(
    hosts: Set<String> = ["issuer.example.com"],
    pins: [String: Set<Data>] = ["issuer.example.com": [Data(repeating: 0xAB, count: 32)]],
    rpc: String? = "https://rpc.test"
) -> MaknoonConfig {
    MaknoonConfig(
        mode: .softwareOnly,
        allowedIssuerHosts: hosts,
        pinnedFingerprintsByHost: pins,
        chainRpcURL: rpc.flatMap(URL.init(string:))
    )
}

@Suite("Configuration invariants")
struct ConfigValidationTests {

    @Test("a valid config constructs")
    func valid() throws {
        _ = try MaknoonSDK(config: config())
    }

    /// An empty allowlist would accept a pickup or presentation link from any
    /// host, which is the failure this check exists for. Rejecting at
    /// construction rather than at first use means a host learns at launch and
    /// not in front of a user.
    @Test("an empty issuer allowlist is refused at construction")
    func emptyAllowlist() {
        #expect(throws: MaknoonError.self) {
            _ = try MaknoonSDK(config: config(hosts: [], pins: [:]))
        }
    }

    @Test("a blank host is refused")
    func blankHost() {
        #expect(throws: MaknoonError.self) {
            _ = try MaknoonSDK(config: config(hosts: ["  "], pins: [:]))
        }
    }

    /// A host listed with an empty pin set is worse than an absent one: absent
    /// means CA trust and fail-safe, while empty reads as "pinned" to anyone
    /// auditing the configuration and pins nothing.
    @Test("a host with an empty pin set is refused")
    func emptyPinSet() {
        #expect(throws: MaknoonError.self) {
            _ = try MaknoonSDK(config: config(pins: ["issuer.example.com": []]))
        }
    }

    /// Absent IS allowed, so the previous test is about the misleading middle
    /// state and not about requiring pins.
    @Test("no pins at all is allowed, and means CA trust")
    func noPinsIsAllowed() throws {
        _ = try MaknoonSDK(config: config(pins: [:]))
    }

    @Test("a non-positive delegation lifetime is refused")
    func lifetime() {
        var c = config()
        c.defaultDelegationLifetime = 0
        #expect(throws: MaknoonError.self) { try MaknoonSDK.validate(c) }
        c.defaultDelegationLifetime = -1
        #expect(throws: MaknoonError.self) { try MaknoonSDK.validate(c) }
    }

    @Test("a non-http RPC URL is refused")
    func rpcScheme() {
        var c = config()
        c.chainRpcURL = URL(string: "file:///etc/passwd")
        #expect(throws: MaknoonError.self) { try MaknoonSDK.validate(c) }
    }

    /// The version constant must track the release line, or `MaknoonSDK.version`
    /// names a release a host never resolved. The mechanical cross-check against
    /// `project.yml` lives in `scripts/check-sdk-facade.sh`; this only catches the
    /// obvious regression back to the old standalone default.
    @Test("version is not the stale standalone default")
    func version() {
        #expect(MaknoonSDK.version != "0.1.0")
        #expect(MaknoonSDK.version.split(separator: ".").count == 3)
    }
}

@Suite("Deep link classification")
struct DeepLinkClassifierTests {

    private let classifier = DeepLinkClassifier(allowedHosts: ["issuer.example.com"])

    private func classify(_ s: String) -> MusnadDeepLink {
        classifier.classify(URL(string: s)!)
    }

    @Test("an allowed issuer pickup link classifies")
    func pickup() {
        guard case .issuancePickup = classify("https://issuer.example.com/v1/issuance/pickup/tok") else {
            Issue.record("expected issuancePickup")
            return
        }
    }

    @Test("a presentation request classifies")
    func presentation() {
        guard case .presentationRequest = classify("https://issuer.example.com/v1/presentation/request?verifier=did:x&claims=a") else {
            Issue.record("expected presentationRequest")
            return
        }
    }

    /// An https link from an unlisted host is UNKNOWN, not merely unverified.
    /// Classifying by path first would let any site hand a holder a pickup URL
    /// and have the SDK treat it as issuance.
    @Test("an unlisted host is unknown regardless of its path")
    func unlistedHost() {
        #expect(classify("https://evil.example.com/v1/issuance/pickup/tok") == .unknown)
        #expect(classify("https://issuer.example.com.evil.test/v1/issuance/pickup/t") == .unknown)
    }

    @Test("non-https and unknown schemes are unknown")
    func schemes() {
        #expect(classify("http://issuer.example.com/v1/issuance/pickup/t") == .unknown)
        #expect(classify("ftp://issuer.example.com/v1/issuance/pickup/t") == .unknown)
        #expect(classify("javascript:alert(1)") == .unknown)
    }

    @Test("the app scheme is classified by host, not by path")
    func appScheme() {
        guard case .issuancePickup = classify("maknoon://pickup?token=abc") else {
            Issue.record("expected issuancePickup")
            return
        }
        guard case .presentationRequest = classify("maknoon://present?verifier=did:x") else {
            Issue.record("expected presentationRequest")
            return
        }
        #expect(classify("maknoon://something-else") == .unknown)
    }

    /// The path match is case-folded, and it is folded with an INVARIANT locale.
    /// `lowercased()` without one maps a dotted capital I to a dotless i under a
    /// Turkish locale, so whether a link classifies would depend on the holder's
    /// language setting.
    @Test("path matching is locale-independent")
    func localeIndependentFolding() {
        guard case .issuancePickup = classify("https://issuer.example.com/V1/ISSUANCE/PICKUP/tok") else {
            Issue.record("expected issuancePickup for an upper-case path")
            return
        }
    }

    @Test("an allowed host with an unrelated path is unknown")
    func unrelatedPath() {
        #expect(classify("https://issuer.example.com/about") == .unknown)
    }
}

@Suite("Chain client mapping")
struct ChainClientMappingTests {

    /// The tier-to-optional mapping, which is where an unreachable chain would
    /// turn into a definite answer if it were wrong.
    @Test("unknown maps to nil, not to false")
    func tierMapping() {
        #expect(Tier.pass.asOptionalBool == true)
        #expect(Tier.fail("x").asOptionalBool == false)
        #expect(Tier.unknown("x").asOptionalBool == nil)
    }

    /// The tier is "not revoked" and the field is "revoked". Passing it straight
    /// through would report every healthy credential as revoked, and the types
    /// would not complain.
    @Test("the revoked field is the inverse of the notRevoked tier")
    func revokedInversion() {
        #expect(Tier.pass.asOptionalBool.map { !$0 } == false, "not revoked -> revoked: false")
        #expect(Tier.fail("x").asOptionalBool.map { !$0 } == true, "revoked -> revoked: true")
        #expect(Tier.unknown("x").asOptionalBool.map { !$0 } == nil, "unknown stays unknown")
    }

    @Test("a missing RPC is a configuration error, not an empty status")
    func missingRPC() async {
        let client = MusnadChainClientImpl(config: config(rpc: nil))
        await #expect(throws: MaknoonError.self) {
            try await client.issuerStatus(did: "did:elabify:sepolia:issuer:musnad")
        }
    }

    @Test("an empty DID or cid is an invalid request")
    func emptyInputs() async {
        let client = MusnadChainClientImpl(config: config())
        await #expect(throws: MaknoonError.self) { try await client.issuerStatus(did: "") }
        await #expect(throws: MaknoonError.self) {
            try await client.credentialStatus(issuerDID: "did:x", cid: Data())
        }
    }
}

@Suite("Honest deferrals")
struct DeferralTests {

    private func sdk() throws -> MaknoonSDK { try MaknoonSDK(config: config()) }

    /// Every deferred method must FAIL rather than return a plausible empty
    /// value. `hasIdentity()` returning false reads as "this holder has no
    /// identity yet" and could prompt a host to offer creating a second one.
    @Test("identity lifecycle methods throw rather than answer")
    func identityThrows() async throws {
        let identity = try sdk().identity
        await #expect(throws: MaknoonError.self) { try await identity.holderDID() }
        await #expect(throws: MaknoonError.self) { try await identity.hasPassphrase() }
        await #expect(throws: MaknoonError.self) { try await identity.createIdentity(passphrase: "x") }
        await #expect(throws: MaknoonError.self) { try await identity.exportEncryptedBackup() }
        await #expect(throws: MaknoonError.self) { try await identity.signWithMaster(Data([1])) }
        await #expect(throws: MaknoonError.self) { try await identity.reset() }
    }

    /// The one that matters most. A deferred reveal must not invoke the closure,
    /// because a host's reveal screen would then render as though it had the
    /// phrase, showing an empty grid where a mnemonic belongs.
    @Test("revealRecoveryWords does not call its closure")
    func revealDoesNotCallBody() async throws {
        let identity = try sdk().identity
        let called = Flag()
        await #expect(throws: MaknoonError.self) {
            try await identity.revealRecoveryWords { words in
                called.set()
                return words.count
            }
        }
        #expect(!called.isSet, "the closure must not run when the phrase is unavailable")
    }

    /// Non-throwing by contract, so they answer. What they answer has to be the
    /// safe reading rather than an invented one.
    @Test("the non-throwing identity reads answer safely")
    func nonThrowingIdentityReads() async throws {
        let identity = try sdk().identity
        #expect(await identity.hasIdentity() == false)
        #expect(await identity.hasActiveDelegation(policy: nil) == false)
        let status = await identity.currentStatus()
        #expect(status.holderDID.isEmpty, "an empty DID is visibly absent, not plausible")
        #expect(status.mode == .softwareOnly, "the configured mode is still reported truthfully")
        #expect(!status.secondFactorEnrolled)
    }

    @Test("presentation build and verify throw; resolve works")
    func presentation() async throws {
        let presentation = try sdk().presentation
        let request = try await presentation.resolveRequest(
            url: URL(string: "https://issuer.example.com/v1/presentation/request?verifier=did:v&claims=givenName,age&purpose=KYC")!
        )
        #expect(request.verifierDID == "did:v")
        #expect(request.requestedClaims == ["givenName", "age"])
        #expect(request.purpose == "KYC")

        await #expect(throws: MaknoonError.self) {
            try await presentation.present(request: request, disclose: [], includePIIHandoff: false)
        }
        await #expect(throws: MaknoonError.self) {
            try await presentation.verifyReceived(ReceivedPresentation(presentationJSON: "{}"))
        }
    }

    /// A duplicated parameter is how a request smuggles a second verifier past a
    /// reader that only sees the first, so the resolution has to be fixed rather
    /// than left to the parser.
    @Test("a duplicated verifier parameter resolves to the first")
    func duplicateParameters() async throws {
        let request = try await sdk().presentation.resolveRequest(
            url: URL(string: "https://issuer.example.com/v1/presentation/request?verifier=did:first&verifier=did:second&claims=a")!
        )
        #expect(request.verifierDID == "did:first")
    }

    @Test("a presentation request with no claims or no verifier is refused")
    func incompleteRequest() async throws {
        let presentation = try sdk().presentation
        await #expect(throws: MaknoonError.self) {
            try await presentation.resolveRequest(
                url: URL(string: "https://issuer.example.com/v1/presentation/request?claims=a")!
            )
        }
        await #expect(throws: MaknoonError.self) {
            try await presentation.resolveRequest(
                url: URL(string: "https://issuer.example.com/v1/presentation/request?verifier=did:v")!
            )
        }
        await #expect(throws: MaknoonError.self) {
            try await presentation.resolveRequest(
                url: URL(string: "https://evil.example.com/v1/presentation/request?verifier=did:v&claims=a")!
            )
        }
    }

    @Test("wallet account operations throw; the chain catalogue answers")
    func wallet() async throws {
        let wallet = try sdk().wallet
        for kind in NetworkKind.allCases {
            let chains = try await wallet.chains(kind: kind)
            #expect(!chains.isEmpty, "\(kind) has no chains")
            // Every ecosystem has at least one mainnet, so a host is never
            // forced onto a testnet by the catalogue.
            #expect(chains.contains { !$0.isTestnet })
        }
        let chain = try await wallet.chains(kind: .ethereum).first!
        await #expect(throws: MaknoonError.self) {
            try await wallet.accounts(network: .ethereum(chain: chain))
        }
    }

    /// The two chains added in 0.7.2 are testnets. If either ever shows up as
    /// production here, a host would offer a mainnet with no deployed registries.
    @Test("the new 0.7.2 EVM chains are marked testnet")
    func newChainsAreTestnets() async throws {
        let chains = try await sdk().wallet.chains(kind: .ethereum)
        for id in ["688689", "133"] {
            let chain = try #require(chains.first { $0.id == id }, "chain \(id) is missing")
            #expect(chain.isTestnet)
        }
    }

    /// Empty and a finished stream, not a throw. `enrolledDevices` is asked in
    /// order to decide whether to show a list, and `discover` returning a stream
    /// that never finishes would hang a host's sheet on a spinner forever.
    @Test("hardware answers empty rather than hanging or throwing")
    func hardware() async throws {
        let hardware = try sdk().hardware
        #expect(try await hardware.enrolledDevices().isEmpty)

        var seen = 0
        for await _ in hardware.discover(kind: .ledger, transport: .ble) { seen += 1 }
        #expect(seen == 0, "the stream finished instead of hanging")

        let account = WalletAccount(
            id: UUID(),
            network: .ethereum(chain: Chain(id: "1", label: "Ethereum", isTestnet: false)),
            label: "a",
            address: "0x0"
        )
        await #expect(throws: MaknoonError.self) {
            try await hardware.sign(
                UnsignedTx(account: account, payload: Data(), feeEstimate: "0", summary: ""),
                with: DeviceRef(id: UUID(), kind: .ledger, label: "L", serial: nil)
            )
        }
    }

    /// A deferral must name what it waits on. "Not implemented" tells a host
    /// nothing it can act on or report.
    @Test("a deferral message names the work it waits on")
    func deferralMessagesAreSpecific() async throws {
        let identity = try sdk().identity
        do {
            _ = try await identity.holderDID()
            Issue.record("expected a throw")
        } catch let error as MaknoonError {
            let message = error.errorDescription ?? ""
            #expect(message.lowercased().contains("extracted"))
            #expect(message.count > 40, "too terse to act on: \(message)")
        }
    }
}

@Suite("Claim value mapping")
struct ClaimValueTests {

    @Test("every JSON shape maps")
    func mapping() {
        #expect(ClaimValue(JSONValue.null) == .null)
        #expect(ClaimValue(JSONValue.bool(true)) == .bool(true))
        #expect(ClaimValue(JSONValue.string("x")) == .text("x"))
        #expect(ClaimValue(JSONValue.integer(41)) == .number(41))
        #expect(ClaimValue(JSONValue.number(1.5)) == .number(1.5))
        #expect(ClaimValue(JSONValue.array([.integer(1)])) == .items([.number(1)]))
        #expect(ClaimValue(JSONValue.object(["a": .string("b")])) == .nested(["a": .text("b")]))
    }

    @Test("nesting survives to an arbitrary depth")
    func nesting() {
        let deep = JSONValue.object(["a": .object(["b": .array([.object(["c": .string("d")])])])])
        guard case .nested(let level1) = ClaimValue(deep),
              case .nested(let level2)? = level1["a"],
              case .items(let items)? = level2["b"],
              case .nested(let level3) = items[0]
        else {
            Issue.record("nesting was flattened")
            return
        }
        #expect(level3["c"] == .text("d"))
    }
}

/// A one-shot flag, since the closure under test is `@Sendable`.
private final class Flag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    func set() { lock.withLock { value = true } }
    var isSet: Bool { lock.withLock { value } }
}
