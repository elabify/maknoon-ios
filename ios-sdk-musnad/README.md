# MaknoonSDK (iOS)

The embeddable Swift Package a host application uses to get **Musnad identity**
and the **Maknoon self-custody wallet**, without embedding the whole Maknoon app.

**Status: partially implemented, and this document says which parts.** Several
facades are present with their final signatures and throw an error naming what
they wait on. That is deliberate: see [What is wired](#what-is-wired) before
integrating, because a facade that throws is not a facade that works.

The canonical API contract is `the wire-format spec` sections
3.1 to 3.9. That document is the reference, not this implementation; changes to it
require an ADR touch (ADR-0016).

> This README replaces a 2026-05 specification that described an API which was
> never built and which the contract has since superseded. The old document is
> not preserved here: keeping a superseded spec next to a real implementation is
> how the two get confused.

## Install

```swift
.package(url: "https://github.com/elabify/maknoon-ios.git", from: "0.7.1")
```

and depend on the `MaknoonSDK` product. Within this repository the package sits
next to the app, so a local checkout resolves by relative path.

Requirements: **iOS 26** (CryptoKit's native ML-DSA-65, ADR-0066), Swift 6.2
toolchain. macOS 15 is also declared so the package builds and tests without a
simulator; the iOS-only paths are behind `canImport(UIKit)`.

**No binary dependencies.** Worth stating because a reader expects the five Rust
cores (four Ledger chains, Trezor) to be here. Nothing this package currently
implements needs them, and they arrive with `MaknoonHardware`; see
[Native cores](#native-cores).

## Use

```swift
import MaknoonSDK

let sdk = try MaknoonSDK(config: MaknoonConfig(
    mode: .softwareOnly,
    allowedIssuerHosts: ["issuer.example.com"],
    pinnedFingerprintsByHost: ["issuer.example.com": [fingerprint]],
    chainRpcURL: URL(string: "https://sepolia.example.com")
))

// On-chain issuer status, read directly from the registry. No issuer server and
// no verifier server are involved.
let issuer = try await sdk.chain.issuerStatus(did: issuerDID)

// Pick up an issued credential.
let preview = try await sdk.issuance.resolvePickup(url: pickupURL)
let id = try await sdk.issuance.acceptIssuance(preview)
```

Construct **one** instance and keep it for the process lifetime. Re-initialising
drops in-memory ephemeral key handles, so an instance per screen would discard a
live delegation.

`init` throws `MaknoonError.configuration` when a trust-contract invariant is not
met, at launch rather than at first use: an empty issuer allowlist would accept a
pickup link from any host, and a host is better told about that before a user is
standing in front of the screen.

## What is wired

| Facade | State |
|---|---|
| `MaknoonSDK` init / version / 7 accessors / `classify` | wired |
| `MusnadChainClient` (`issuerStatus`, `credentialStatus`) | wired |
| `MusnadIssuance` (`resolvePickup`, `acceptIssuance`) | wired |
| `MusnadIssuance` (`readPassport`, `submitPassportIssuance`) | deferred |
| `MusnadCredentials` (list / detail / disclose / refreshStatus) | wired |
| `MusnadPresentation` (`resolveRequest`) | wired |
| `MusnadPresentation` (`present`, `verifyReceived`) | deferred |
| `PresentationApprovalView` | wired (see the caveat below) |
| `MusnadIdentity` (all 14) | deferred |
| `MaknoonWallet` (`chains`) | wired |
| `MaknoonWallet` (accounts / assets / receive / send) | deferred |
| `MaknoonHardware` (`enrolledDevices`, `discover`) | answer empty |
| `MaknoonHardware` (`enroll`, `sign`) | deferred |
| `MaknoonConfig` / `MaknoonLogSink` / `MaknoonError` / value types | wired |

A **deferred** method throws `MaknoonError.configuration` with a message naming
the work it waits on. It does not return a plausible empty value, and that
distinction is the point: `hasIdentity()` answering `false` reads as "this holder
has no identity yet" and would invite a host to offer creating a second one.

Three methods answer instead of throwing, because the contract makes them
non-throwing and the safe answer is available: `hasActiveDelegation` is `false`,
`enrolledDevices()` is empty, and `discover` returns a stream that finishes
immediately rather than one that never finishes and hangs a discovery sheet.

### Why identity is deferred rather than implemented

The Identity Sandwich, key store, wrap, PBKDF2, BIP-39 and second-factor wrap all
live in the Maknoon app today, and roughly fifty app files reach them. Moving them
here breaks those call sites. **Copying** them here would compile, and would be
worse: two implementations of holder key handling, diverging quietly, each looking
authoritative. On the path that decides where a mnemonic and a master key live, a
second source of truth is a safety defect and not a maintenance cost. The
extraction is its own increment.

## Secret handling

Non-negotiable, and the reason the API looks the way it does (contract 3.2.1):

- **The recovery phrase** is only ever reached through
  `revealRecoveryWords { words in ... }`, biometric-gated, dropped on return.
  There is no `recoveryWords()` getter and there will not be one: it would hand a
  holder's mnemonic to every embedding host and make the SDK unusable by a
  regulated institution.
- **Backups** leave only as an AES-GCM sealed blob (`exportEncryptedBackup`).
  Raw entropy does not cross the API.
- **The master key** is a signing oracle (`signWithMaster`). It is reconstructed,
  used and zeroised inside the SDK.
- **Claim plaintext** exists only inside a `disclose` closure. A host that copies
  values out of that closure has taken plaintext into its own memory and owns that
  decision, which is a different thing from the SDK handing it over unasked.
- **Credentials at rest** are sealed with AES-GCM under a key held in the Keychain
  as `WhenUnlockedThisDeviceOnly`. That key is deliberately **not recoverable**:
  it does not sync and it is not in a backup, so a lost device loses the sealed
  copies and recovery goes through re-issuance rather than through a synced
  secret.
- **Logs** carry no claim values, no key bytes and no DIDs. A DID is a pseudonym
  rather than a name, and it is still a stable correlator across sessions, so it
  is redacted too.

### `PresentationApprovalView`, honestly

The approval surface renders inside the SDK and a host must not replace the body:
the verifier's identity and the exact claims being handed over are the only things
between a holder and disclosing more than they meant to.

**iOS cannot prevent a screenshot.** The facade contract described an "iOS secure
overlay"; there is no such API. What this view does is observe capture state per
window scene and mask while a recording or mirror is active. That is
detect-and-mask: it covers screen recording and mirroring, and it does nothing
about the volume-and-side-button screenshot. The contract has been corrected
rather than the code written to match the claim.

The biometric gate is real: `onApprove` is called only after
`LAContext.deviceOwnerAuthentication` succeeds, and it fails closed when no
authentication is configured.

## The module boundary

The package vends **one** library product, and the engine behind it lives in the
same module with `internal` declarations. Both halves are deliberate, and the
second came from testing a design rather than reasoning about it.

The first shape put the engine in a **separate target the product did not
export**, on the understanding that a consumer then could not reach it. That is
false. Swift module search paths are transitive: a throwaway package depending on
this one compiled `import MusnadEngine` and called into it. An unexported target
hides a module from the product list and from nothing else.

One module and `internal` gets what the separate target was meant to provide, plus
something stronger: the compiler rejects any public signature that names an engine
type, at the declaration, in this package's own build. `swift test` cannot check
that, so `scripts/check-ios-sdk-boundary.sh` builds a real consumer and asserts
the engine module is unreachable, its types unnameable, and the product resolvable
from an empty cache. It runs in CI.

`internal` is load-bearing here only because nothing outside the module needs the
engine. Where a host consumes engine types directly that stops being true, and the
boundary has to be enforced on the source instead.

## Cryptography

- **ML-DSA-65 and X-Wing** come from Apple CryptoKit. No PQClean, no vendored PQ
  code. Byte-exact with the `elabify-core` TypeScript reference through a frozen
  KAT corpus, which is what keeps a credential issued anywhere readable here.
- **Keccak-256** is implemented here in pure Swift rather than pulled from Trust
  Wallet Core, which would put a large C++ binary and a matched dynamic
  SwiftProtobuf framework into every host's dependency graph for a hash function.
  It is Ethereum's Keccak and **not** SHA3-256 (the padding domain byte is `0x01`,
  not `0x06`), which is a one-byte difference that produces a plausible digest
  matching nothing on chain. The tests pin values from `cast keccak` and `cast
  sig`, including the three padding boundaries at rate-1, rate and rate+1.
- **AES-GCM, SHA-256 and PBKDF2** come from CryptoKit.

## Tests

```sh
swift build && swift test          # 108 tests, no network, no simulator
bash ../../scripts/check-ios-sdk-boundary.sh
```

`Sources/EmbedApiExercise` is a **compile gate and not a test**. It depends only
on the product, calls every facade method, and carries no assertions on purpose:
the value is entirely in whether it builds, which proves the surface is reachable
and that no engine type leaked into a public signature.

**Not covered by any of the above**, and worth knowing rather than inferring from
a green run: the Keychain key provider and both biometric gates need a device. A
Mac keychain does not enforce the same access-control semantics as an iPhone's,
and evaluating `LAContext` in a test either fails for unrelated reasons or puts up
a real prompt and blocks the suite.

## Native cores

Ledger and Trezor support is five Rust crates compiled to XCFrameworks with UniFFI
Swift glue, built from sibling workspaces and referenced by relative path. A
distributable package cannot reference a path outside itself, so they have to
arrive as versioned, checksummed `binaryTarget`s first.

`scripts/package-ios-core-xcframeworks.sh` produces the zips, their checksums and
a paste-ready manifest snippet. It deliberately does **not** publish: adding a
`binaryTarget` whose URL does not exist yet makes the package unresolvable from a
clean checkout for every consumer, at dependency resolution rather than at link
time.

One thing that script does not solve, and which the wiring also needs: each core
ships a generated Swift glue file that the app compiles directly from its sibling
workspace. A binary target carries the framework, not the glue, so where the glue
lives is still an open decision.

`pq-crypto-rs` is **not** needed here: PQ crypto comes from CryptoKit, so this is
five cores rather than six.

## Known gaps

- **Per-chain RPC.** `MaknoonConfig` carries a single `chainRpcURL`, but a
  credential's anchors are per chain and revocation and root are read on the
  **anchor's** chain. The facade cannot express the question, so a credential
  anchored only on a chain the host has no RPC for reports its root tier unknown
  rather than failing. Contract 6.2.
- **Anchor choice is fixed policy**, not host-influenced.
- **`credentialStatus` cannot answer `rootCurrent`.** Since ADR-0022's amendment
  that tier is a provenance question needing the anchor transaction, and the
  method's inputs do not carry one. It returns `nil`, which means "not
  determined" and never `false`.
- **No app has been migrated onto this package.** Every wired surface is attested
  by tests and by the compile gate, and compiling against an API says nothing
  about whether the API is right. Migrating one small store through a facade like
  this has previously surfaced four defects in units, error taxonomy and policy
  defaults, none of which a type checker or a reachability harness can see. Treat
  every surface here as unvalidated by real use.

## Licence

Apache-2.0. See `LICENSE` at the repository root.
