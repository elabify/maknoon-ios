import Foundation

/// ``MusnadIdentity``, deferred pending the identity engine's extraction.
///
/// WHY THIS IS NOT WIRED, since a reader will reasonably assume it should be.
///
/// The Identity Sandwich, the key store, the wrap, PBKDF2, BIP-39 and the
/// second-factor wrap all live in the reference app target today, and about
/// fifty app files reach them. Moving them into this package breaks those call
/// sites, because the package vends one product and the engine target is not in
/// it. COPYING them here would compile and would be worse: two implementations
/// of holder key handling, diverging silently, each looking authoritative. On a
/// path that decides where a mnemonic and a master key live, a second source of
/// truth is a safety defect and not a maintenance cost, so it is not done.
///
/// The extraction is its own increment. Every method here throws
/// ``MaknoonError/configuration(_:)``, naming what it waits on, so a host learns
/// at the call rather than getting a plausible empty answer: `hasIdentity()`
/// returning false would read as "this holder has no identity yet" and could
/// prompt someone to create a second one.
struct MusnadIdentityImpl: MusnadIdentity {

    let config: MaknoonConfig

    private static let deferral =
        "MusnadIdentity is wired when the identity engine (IdentitySandwich, IdentityStore, "
        + "IdentityWrap, SecondFactorWrap) is extracted from the reference app into the SDK"

    private func unwired() -> MaknoonError { .configuration(Self.deferral) }

    func holderDID() async throws -> String { throw unwired() }

    /// False, and deliberately not a throw.
    ///
    /// The contract makes this non-throwing, and a host uses it to decide
    /// whether to offer a delegation-backed action. Reporting no active
    /// delegation is the correct answer for an SDK that cannot create one; a
    /// crash would be a worse one.
    func hasActiveDelegation(policy: DelegationPolicy?) async -> Bool { false }

    func createDelegation(
        lifetime: TimeInterval,
        scope: [DelegationScope]
    ) async throws -> Delegation { throw unwired() }

    func revokeActiveDelegation() async throws { throw unwired() }

    /// Non-throwing per the contract, so it reports the configured mode and an
    /// empty identity rather than inventing one. The empty `holderDID` is the
    /// tell: a host that renders it will see nothing, not a plausible DID.
    func currentStatus() async -> IdentityStatus {
        IdentityStatus(
            holderDID: "",
            mode: config.mode,
            hasActiveDelegation: false,
            delegationExpiresAtSec: nil,
            secondFactorEnrolled: false
        )
    }

    func hasIdentity() async -> Bool { false }

    func hasPassphrase() async throws -> Bool { throw unwired() }

    func createIdentity(passphrase: String) async throws -> IdentityStatus { throw unwired() }

    func restoreFromMnemonic(
        words: [String],
        passphrase: String
    ) async throws -> IdentityStatus { throw unwired() }

    func restoreFromEncryptedBackup(
        blob: Data,
        passphrase: String
    ) async throws -> IdentityStatus { throw unwired() }

    func reset() async throws { throw unwired() }

    func revealRecoveryWords<T: Sendable>(
        _ body: @Sendable ([String]) async throws -> T
    ) async throws -> T {
        // Throws WITHOUT calling `body`. Invoking it with an empty array would
        // let a host's reveal screen render as though it had the phrase.
        throw unwired()
    }

    func exportEncryptedBackup() async throws -> Data { throw unwired() }

    func signWithMaster(_ message: Data) async throws -> Data { throw unwired() }

    /// Waits on the hardware layer as well as the identity engine, so it stays
    /// deferred even once the engine lands.
    func enrollSecondFactor(_ device: DeviceRef) async throws { throw unwired() }
}
