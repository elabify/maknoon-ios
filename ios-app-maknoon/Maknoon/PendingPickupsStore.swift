// Background-polling store for credentials that have been minted on
// the issuer side but not yet anchored / picked up.
//
// Lifecycle:
//   - The passport-issuance flow (or any future issuance path that
//     returns a pickup URL) appends a `PendingPickup` here and
//     returns the user to the Identity tab immediately.
//   - This store drives a single Task that polls every entry's
//     pickup URL on a 10-second cadence via the existing
//     `IssuerClient.pickup(url:)` API.
//   - When the issuer reports `.ready`, the store calls back to its
//     owner (HolderStore.addCredential) and removes the entry.
//   - Entries can be cancelled by the user; that just removes the
//     row locally, the server-side credential is untouched and can
//     still be re-fetched later through a fresh issuance request.
//   - Persisted to UserDefaults so a pending pickup survives an app
//     restart; the polling Task resumes on next launch.

import Foundation
import Observation

/// One credential the issuer has minted that we haven't anchored +
/// imported into the wallet yet.
struct PendingPickup: Codable, Identifiable, Hashable, Sendable {
    /// Stable id: the credentialId returned by the issuer when the
    /// packet was approved, or the holder-generated packetId for a
    /// submission that has not been decided yet. Unique either way.
    let id: String
    /// Same as `id` once a credential exists. Carried separately so the
    /// type is self-explanatory at call sites that just want the
    /// credential identifier. EMPTY while awaiting an issuer decision.
    var credentialId: String
    /// Fully-qualified pickup URL the issuer handed back. Already
    /// LAN-rewritten by the submitter if necessary. EMPTY while the
    /// submission is still awaiting an issuer decision.
    var pickupURL: String
    /// Credential schema URI, used to render the palette icon /
    /// gradient on the pending row. Optional for forward compat with
    /// future issuance flows that don't know the schema up front.
    let schemaURI: String?
    /// Human label shown on the pending row when `schemaURI` doesn't
    /// resolve to a known palette. For passports we set this to
    /// "Verified Identity" so the row is meaningful even before the
    /// schema-palette lookup runs.
    let humanLabel: String
    /// When the pickup was first queued. Drives the relative-time
    /// caption on the row and helps surface "stuck" entries.
    let startedAt: Date
    /// Holder-generated packet id, written down BEFORE the attestation
    /// POST leaves the device. Present only for passport submissions.
    ///
    /// This is what makes a submission recoverable. An entry can be queued
    /// with an empty `pickupURL` and only a packetId: the poller then asks
    /// the issuer what became of that packet, and promotes the row to a
    /// real pickup once it is approved. Before this, a submission that did
    /// not come straight back `approved` left no trace at all once the
    /// sheet closed.
    ///
    /// Optional, and decoded leniently, so rows persisted by an older
    /// build still load.
    var packetId: String? = nil
    /// Issuer base URL this packet was submitted to, needed to ask about
    /// it later. Only meaningful alongside `packetId`.
    var issuerBaseURL: String? = nil

    /// True while this row is a submission waiting on the issuer rather
    /// than a credential waiting to be collected.
    var isAwaitingIssuerDecision: Bool { pickupURL.isEmpty && packetId != nil }

    private enum CodingKeys: String, CodingKey {
        case id, credentialId, pickupURL, schemaURI, humanLabel, startedAt
        case packetId, issuerBaseURL
    }

    init(
        id: String,
        credentialId: String,
        pickupURL: String,
        schemaURI: String?,
        humanLabel: String,
        startedAt: Date,
        packetId: String? = nil,
        issuerBaseURL: String? = nil
    ) {
        self.id = id
        self.credentialId = credentialId
        self.pickupURL = pickupURL
        self.schemaURI = schemaURI
        self.humanLabel = humanLabel
        self.startedAt = startedAt
        self.packetId = packetId
        self.issuerBaseURL = issuerBaseURL
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        credentialId = try c.decode(String.self, forKey: .credentialId)
        pickupURL = try c.decode(String.self, forKey: .pickupURL)
        schemaURI = try c.decodeIfPresent(String.self, forKey: .schemaURI)
        humanLabel = try c.decode(String.self, forKey: .humanLabel)
        startedAt = try c.decode(Date.self, forKey: .startedAt)
        packetId = try c.decodeIfPresent(String.self, forKey: .packetId)
        issuerBaseURL = try c.decodeIfPresent(String.self, forKey: .issuerBaseURL)
    }
}

// Not `@MainActor`-isolated, instantiated from HolderStore.init
// which is nonisolated. All public mutating entry points run on the
// main actor (UI thread) by convention, mirroring the rest of
// HolderStore's sub-stores; the background polling Task explicitly
// hops to @MainActor when touching observable state.
@Observable
final class PendingPickupsStore {
    private(set) var pending: [PendingPickup] = []
    /// Per-id reason for the most recent poll error, if any. Sticky
    /// until the entry succeeds or is cancelled, keeps a misbehaving
    /// row visible in the UI without dropping it from the list.
    private(set) var lastError: [String: String] = [:]

    private static let storeKey = "pendingPickups.v1"
    private static let pollIntervalSeconds: UInt64 = 10
    private var pollingTask: Task<Void, Never>?
    private var importCredential: (@MainActor (Credential) -> Void)?

    init() {
        load()
    }

    /// Wire the credential-import callback. Called once at
    /// HolderStore.init so this store knows where to hand off a
    /// credential when the issuer reports `.ready`.
    func wire(importCredential: @escaping @MainActor (Credential) -> Void) {
        self.importCredential = importCredential
        ensurePollingRunning()
    }

    func add(_ pickup: PendingPickup) {
        if pending.contains(where: { $0.id == pickup.id }) { return }
        pending.append(pickup)
        persist()
        ensurePollingRunning()
    }

    /// Turn a reserved submission row into a collectable pickup, in place.
    /// Used when the issuer auto-approves on submit: the row already exists
    /// (reserved before the POST), so adding a second one would leave the
    /// first stranded under a different id.
    func promote(id: String, credentialId: String, pickupURL: String) {
        guard let i = pending.firstIndex(where: { $0.id == id }) else { return }
        pending[i].credentialId = credentialId
        pending[i].pickupURL = pickupURL
        lastError.removeValue(forKey: id)
        persist()
        ensurePollingRunning()
    }

    func cancel(id: String) {
        pending.removeAll { $0.id == id }
        lastError.removeValue(forKey: id)
        persist()
        if pending.isEmpty { pollingTask?.cancel(); pollingTask = nil }
    }

    // MARK: -- internals

    /// Start the polling loop if there's pending work and no Task is
    /// already running. Idempotent.
    private func ensurePollingRunning() {
        guard !pending.isEmpty, pollingTask == nil else { return }
        pollingTask = Task { @MainActor in
            await runPollLoop()
        }
    }

    private func runPollLoop() async {
        while !Task.isCancelled {
            // Snapshot so mutations during iteration don't surprise us.
            let snapshot = pending
            if snapshot.isEmpty { break }
            for entry in snapshot {
                if Task.isCancelled { return }
                // Stage one: the issuer has the packet but has not decided.
                // Ask about it, and promote the row to a real pickup when it
                // is approved. This is what lets an approval that happens
                // hours later, while the app is closed, still land.
                if entry.isAwaitingIssuerDecision {
                    await pollIssuerDecision(entry)
                    continue
                }
                guard let url = URL(string: entry.pickupURL) else {
                    lastError[entry.id] = "Bad pickup URL"
                    continue
                }
                do {
                    let outcome = try await IssuerClient.pickup(url: url)
                    switch outcome {
                    case .ready(let credential):
                        await importCredential?(credential)
                        pending.removeAll { $0.id == entry.id }
                        lastError.removeValue(forKey: entry.id)
                        persist()
                    case .pending:
                        lastError.removeValue(forKey: entry.id)
                    }
                } catch {
                    // Soft-fail: keep the entry in the list so the
                    // user sees the error and can cancel; the polling
                    // loop retries on the next tick. Hard transport
                    // errors (network down, server 5xx) are typically
                    // transient and recover on their own.
                    lastError[entry.id] = (error as? LocalizedError)?.errorDescription
                        ?? error.localizedDescription
                }
            }
            if pending.isEmpty { break }
            // Sleep between sweeps. CancellationError on the sleep
            // means we were stopped, propagate it through the while
            // check on the next iteration.
            try? await Task.sleep(nanoseconds: Self.pollIntervalSeconds * 1_000_000_000)
        }
        pollingTask = nil
    }

    /// Ask the issuer what became of a submitted packet, and act on it.
    /// Soft-fails like the pickup poll: a transport error leaves the row in
    /// place with a visible reason, and the next sweep retries.
    private func pollIssuerDecision(_ entry: PendingPickup) async {
        guard let packetId = entry.packetId, let base = entry.issuerBaseURL else { return }
        do {
            switch try await AttestationStatusClient.status(issuerBaseURL: base, packetId: packetId) {
            case .pendingReview:
                lastError.removeValue(forKey: entry.id)
            case .approved(let credentialId, let pickupUrl):
                guard let pickupUrl, !pickupUrl.isEmpty else {
                    // Approved but not collectable (revoked, or the issuance
                    // row is gone). Say so rather than spinning forever.
                    lastError[entry.id] = Loc.t("Approved, but the issuer could not hand back a pickup link.")
                    return
                }
                if let i = pending.firstIndex(where: { $0.id == entry.id }) {
                    pending[i].pickupURL = pickupUrl
                    if !credentialId.isEmpty { pending[i].credentialId = credentialId }
                    persist()
                }
                lastError.removeValue(forKey: entry.id)
            case .rejected(let reason):
                lastError[entry.id] = reason.map {
                    String(format: Loc.t("The issuer rejected this submission: %@"), $0)
                } ?? Loc.t("The issuer rejected this submission.")
            case .unknownPacket:
                // The POST never landed. Keep the row so the holder can see
                // it and resubmit, instead of waiting on a packet that does
                // not exist anywhere.
                lastError[entry.id] = Loc.t("The issuer never received this submission. Send it again.")
            }
        } catch {
            lastError[entry.id] = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }

    // MARK: -- persistence

    /// Drop the in-memory cache, cancel any in-flight polling, and
    /// re-read from UserDefaults. Used by the wallet-wide reset path
    /// so the wipe surfaces immediately without waiting for a
    /// force-quit.
    func reload() {
        pollingTask?.cancel()
        pollingTask = nil
        pending = []
        lastError = [:]
        load()
    }

    private func load() {
        guard let data = UserDefaults.standard.data(forKey: Self.storeKey),
              let arr = try? JSONDecoder().decode([PendingPickup].self, from: data)
        else { return }
        pending = arr
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(pending) {
            UserDefaults.standard.set(data, forKey: Self.storeKey)
        }
    }
}
