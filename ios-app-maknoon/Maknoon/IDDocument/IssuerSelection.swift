// Shared issuer-selection + issuance plumbing used by both the
// post-scan "minted" step (TapIDDocumentSheet) and the full document
// detail screen (IDDocumentDetailView). Keeping the picker, the URL
// resolver, and the submit-and-queue logic in one place means the two
// entry points can't drift apart.

import SwiftUI

/// Resolves the issuer Picker selection (a `KnownIssuersStore` host /
/// `host:port` entry, or the Custom sentinel plus a typed URL) into the
/// outbound base URL the issuance POST should target.
enum IssuerSelection {
    /// Sentinel value placed at the end of the issuer Picker; selecting
    /// it reveals an inline TextField for a one-off URL (e.g. an ngrok
    /// tunnel, or a LAN dev server not yet added to Known Issuers).
    static let customSentinel = "__custom__"

    /// Elabify's canonical Privacy Policy, linked wherever we name the issuer
    /// or explain what leaves the device.
    static let privacyPolicyURL = URL(string: "https://elabify.com/support/compliance/privacy-policy/")!

    /// Friendly, human name for an issuer host.
    ///
    /// This used to map every *musnad*.elabify.com host to the one literal
    /// "Musnad by Elabify", which made the registrar, the demo bank and the
    /// demo corporation indistinguishable at the moment the holder picks where
    /// to send a passport. Each issuer publishes its own `humanLabel`, so the
    /// label is read from the host (see `IssuerLabelStore`) and this is only
    /// the fallback until that arrives.
    ///
    /// A label never stands alone in the UI: it is served by the host it names,
    /// so the host is shown with it and stays the thing the holder checks.
    @MainActor
    static func displayName(forHost host: String, labels: IssuerLabelStore? = nil) -> String {
        if let label = labels?.label(forEntry: host), !label.isEmpty { return label }
        return host
    }

    /// The base URL the issuance / sanctions calls should target.
    /// Returns nil when the user picked Custom and hasn't typed a
    /// parseable URL yet, callers use that nil to disable the submit
    /// action so we don't fire half-formed requests.
    ///
    /// When `selectedEntry` is empty (picker hasn't seeded a selection
    /// yet, or is off screen) we fall back to the first known issuer so
    /// actions stay enabled whenever a trusted issuer is configured.
    static func resolveBaseURL(
        selectedEntry: String,
        customURL: String,
        knownIssuers: KnownIssuersStore
    ) -> URL? {
        let entry = selectedEntry.isEmpty
            ? (knownIssuers.hosts.first ?? customSentinel)
            : selectedEntry
        if entry == customSentinel {
            let trimmed = customURL.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return nil }
            // Accept either a full URL (`http://...`) or a bare
            // host[:port]; fall back to the known-issuers helper for the
            // second case so the local-dev scheme heuristic applies.
            if let url = URL(string: trimmed), url.scheme != nil, url.host != nil {
                return url
            }
            return knownIssuers.outboundBaseURL(forEntry: trimmed)
        }
        return knownIssuers.outboundBaseURL(forEntry: entry)
    }
}

/// The plain-language "what leaves your phone" disclosure shown before a
/// passport is submitted to an issuer. Shared by the post-scan minted step
/// (TapIDDocumentSheet) and the document detail screen (IDDocumentDetailView)
/// so the two consent surfaces never drift apart. ADR-0069.
struct IssuanceConsentDisclosure: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Shared with Musnad: your name, document number, dates, nationality, and sex. Not shared: your passport photo and chip data stay on this phone.")
            Text("Purpose: to verify your passport and issue your credential.")
            Text("Elabify issuers do not keep, track, or share your identity information beyond processing your verification.")
            Link("Privacy policy", destination: IssuerSelection.privacyPolicyURL)
        }
        .font(.caption)
        .foregroundStyle(.secondary)
    }
}

/// Dropdown of known issuers (host / host:port entries from Settings →
/// Identity → Known Issuers) plus a "Custom URL…" sentinel that reveals
/// a free-form URL field. The selected entry is resolved to a base URL
/// at submit time via `IssuerSelection.resolveBaseURL`.
struct IssuerPickerField: View {
    let knownIssuers: KnownIssuersStore
    @Binding var selectedEntry: String
    @Binding var customURL: String
    @State private var labels = IssuerLabelStore.shared

    var body: some View {
        let entries = knownIssuers.hosts
        Picker("Verified by", selection: $selectedEntry) {
            if entries.isEmpty {
                // The default-seeded store always ships with at least
                // the production issuers; this branch only hits if the
                // user removed every entry. Show the sentinel so the
                // picker remains usable.
                Text("Custom URL").tag(IssuerSelection.customSentinel)
            } else {
                ForEach(entries, id: \.self) { entry in
                    // Name AND host. The name is served by the host it names,
                    // so it is a convenience, not proof; the host is what the
                    // holder can actually check before sending a passport.
                    let label = labels.label(forEntry: entry)
                    Text(label.map { "\($0) (\(entry))" } ?? entry).tag(entry)
                }
                Text("Custom URL…").tag(IssuerSelection.customSentinel)
            }
        }
        .pickerStyle(.menu)
        .onAppear {
            labels.refresh(entries: entries, knownIssuers: knownIssuers)
            // Seed the selection the first time this renders. Prefer a
            // previously-picked entry; otherwise the first known issuer;
            // otherwise drop to Custom.
            if selectedEntry.isEmpty {
                selectedEntry = entries.first ?? IssuerSelection.customSentinel
            }
        }
        if selectedEntry == IssuerSelection.customSentinel {
            TextField("http://192.168.1.50:4000", text: $customURL)
                .keyboardType(.URL)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .font(.callout.monospaced())
        }
    }
}

/// Submit-and-queue logic shared by both issuance entry points. Posts
/// the passport attestation packet and, on an auto-approved ack, queues
/// the background pickup so the credential lands on the Identity tab on
/// its own.
enum IDDocumentIssuance {
    enum Outcome: Equatable {
        /// Issuer auto-approved on submit; pickup is now queued in the
        /// holder's background poller.
        case submittedForAnchor(credentialId: String)
        /// Packet accepted but waiting for an operator to approve (or
        /// pre-verification didn't pass).
        case pendingReview(pendingId: String, proofPreVerified: Bool, reason: String)
    }

    @MainActor
    static func submit(
        doc: IDDocument,
        store: HolderStore,
        baseURL: URL
    ) async throws -> Outcome {
        // Write the submission down BEFORE it leaves the device.
        //
        // Everything that can go wrong from here on used to erase the fact
        // that a submission happened: a dismissed sheet, a backgrounded app,
        // a timeout, or an issuer that answered `pending_review` instead of
        // `approved`. The durable record started only at the ack, so any of
        // those left the holder with no row, no notification and no retry,
        // while the issuer sat holding (or later minting) their credential.
        //
        // The row is keyed by the holder-generated packetId, which exists
        // before the POST, so the issuer can be asked about it afterwards no
        // matter what happened to the reply.
        var reservedPacketId: String?
        let ack: AttestationSubmitAck
        do {
            ack = try await IDDocumentIssuanceClient.submit(
                document: doc,
                store: store,
                issuerBaseURL: baseURL.absoluteString,
                onPacketId: { packetId in
                    reservedPacketId = packetId
                    store.pendingPickups.add(
                        PendingPickup(
                            id: packetId,
                            credentialId: "",
                            pickupURL: "",
                            schemaURI: "elabify://schema/global/passport/v1",
                            humanLabel: "Verified Identity",
                            startedAt: Date(),
                            packetId: packetId,
                            issuerBaseURL: baseURL.absoluteString
                        )
                    )
                }
            )
        } catch {
            // The POST failed, but we do not know whether the issuer got it:
            // a timeout can follow a packet the server accepted. Leave the
            // reserved row in place so the poller asks, and either promotes
            // it or reports that the issuer never saw it.
            throw error
        }
        // Auto-mint branch: server pre-verified + auto-approved. Queue
        // the pickup with the holder-store background poller so the user
        // can close this screen and continue while the credential
        // anchors. The pending row appears at the top of the Identity tab
        // with a cancel button.
        if ack.status == "approved",
           let pickup = ack.pickupUrl,
           let credentialId = ack.credentialId {
            let resolvedPickup = rewritePickupURLForLAN(pickup, fallbackBase: baseURL)
            // Promote the reserved row in place rather than adding a second
            // one: it is the same submission, and `add` ignores a duplicate
            // id, which would otherwise strand the reserved row forever.
            if let reservedPacketId {
                store.pendingPickups.promote(
                    id: reservedPacketId,
                    credentialId: credentialId,
                    pickupURL: resolvedPickup
                )
            } else {
                store.pendingPickups.add(
                    PendingPickup(
                        id: credentialId,
                        credentialId: credentialId,
                        pickupURL: resolvedPickup,
                        schemaURI: "elabify://schema/global/passport/v1",
                        humanLabel: "Verified Identity",
                        startedAt: Date()
                    )
                )
            }
            return .submittedForAnchor(credentialId: credentialId)
        }
        // Pending-review branch: operator approves later (or
        // pre-verification failed and the operator is the backstop). The
        // reserved row stays queued and the poller watches it, so an
        // approval that lands tomorrow still reaches the holder.
        return .pendingReview(
            pendingId: ack.pendingId,
            proofPreVerified: ack.proofPreVerified,
            reason: ack.proofPreVerifiedReason
        )
    }

    /// The issuer builds pickup URLs from its configured base (typically
    /// `http://localhost:4000/...` in dev mode). When the holder reaches
    /// the issuer through a LAN IP, the localhost URL won't resolve from
    /// the phone, rewrite it to use the same base we submitted to.
    /// Production deployments configure ELABIFY_PICKUP_BASE_URL with
    /// their public hostname and this rewrite is a no-op.
    static func rewritePickupURLForLAN(_ url: String, fallbackBase: URL) -> String {
        guard let original = URL(string: url),
              let host = original.host,
              host == "localhost" || host == "127.0.0.1"
        else { return url }
        var comps = URLComponents(url: original, resolvingAgainstBaseURL: false)
        comps?.host = fallbackBase.host
        comps?.port = fallbackBase.port
        comps?.scheme = fallbackBase.scheme
        return comps?.url?.absoluteString ?? url
    }
}
