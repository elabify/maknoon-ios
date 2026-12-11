// Detail view for a saved ID document. Tap a card on the Identity
// tab to land here. Read-only; user can rename or delete.

import SwiftUI

struct IDDocumentDetailView: View {
    let documentId: UUID
    @Environment(HolderStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var nicknameDraft: String = ""
    @State private var isEditingNickname = false

    enum IssuanceState: Equatable {
        case idle
        case submitting
        /// Packet accepted but waiting for an operator to approve in
        /// /admin/pending-attestations. Reached when the issuer has
        /// auto-mint disabled or pre-verification didn't pass.
        case pendingReview(pendingId: String, proofPreVerified: Bool, reason: String)
        /// Issuer auto-approved on submit; the holder's
        /// PendingPickupsStore is now polling in the background and
        /// will deposit the credential into the wallet as soon as
        /// the issuer's batch flushes. User is free to close this
        /// screen, pending VCs appear at the top of the Identity
        /// tab where they can be cancelled.
        case submittedForAnchor(credentialId: String)
        case failed(String)
    }

    @State private var issuanceState: IssuanceState = .idle

    /// Sanctions-screening flow state, independent of issuance.
    enum SanctionsState: Equatable {
        case idle
        case checking
        case failed(String)
    }
    @State private var sanctionsState: SanctionsState = .idle
    @State private var passiveAuthRunning = false

    /// The selected entry in the issuer Picker. Stored as a host /
    /// `host:port` string from `KnownIssuersStore`, or the sentinel
    /// `__custom__` when the user wants to type a one-off URL.
    @State private var selectedIssuerEntry: String = ""
    /// Free-form URL the user types when the Custom row is selected.
    /// Either a bare host (`musnad.elabify.com`), a `host:port`, or a
    /// full URL with scheme + path. Resolved at submit time.
    @State private var customIssuerURL: String = ""

    private var doc: IDDocument? {
        store.idDocuments.documents.first { $0.id == documentId }
    }

    var body: some View {
        if let doc {
            Form {
                photoSection(doc)
                chipAuthSection(doc)
                issueVerifiedSection(doc)
                nicknameSection(doc)
                folderSection(doc)
                deleteSection(doc)
            }
            .navigationTitle("Advanced")
            .navigationBarTitleDisplayMode(.inline)
            .onAppear { nicknameDraft = doc.nickname ?? "" }
            // Run on-device Passive Authentication once the view appears (and
            // whenever the document changes). Idempotent + cheap to re-run.
            .task(id: documentId) { await runPassiveAuth(for: doc) }
        } else {
            // Defensive: if the document disappears from the store
            // while this view is on screen (deletion from anywhere,
            // background sync, etc.), auto-dismiss instead of
            // stranding the user on an empty view with broken
            // navigation chrome.
            Color.clear.onAppear { dismiss() }
        }
    }

/// Which credential this passport card is actually showing. Without it the
    /// cid only appeared transiently, right after issuing one, so a holder
    /// could not tell which of several credentials for the same passport the
    /// card was drawing from, nor which one an anchor question was about.
    @ViewBuilder
    private func credentialIdContent(_ doc: IDDocument) -> some View {
        let matched = PassportPairing.matchedCredential(
            for: doc, in: store.credentials, holderDID: store.sandwich?.holderDID
        )
        if let matched {
            VStack(alignment: .leading, spacing: 6) {
                Divider()
                CopyableIDRow(title: Loc.t("Credential ID"), value: matched.header.cid)
                VStack(alignment: .leading, spacing: 4) {
                    let chains = matched.anchor?.anchors.count ?? 0
                    Text(String(format: Loc.t("Anchored on %@ networks"), String(chains)))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                // The signed header fixes which networks this credential may
                // ever use, so it is the answer to "why will it not anchor
                // there?". A credential cannot gain a network; only a
                // replacement can carry a wider set.
                if let allowed = matched.header.allowedNetworks, !allowed.isEmpty {
                    DisclosureGroup(Loc.t("Networks it may use")) {
                        ForEach(allowed, id: \.self) { c in
                            HStack {
                                Text(ChainMark.forCAIP2(c).name).font(.caption)
                                Spacer()
                                Text(c).font(.caption2.monospaced()).foregroundStyle(.secondary)
                            }
                        }
                    }
                    .font(.caption)
                }
            }
        } else {
            Divider()
            Text(Loc.t("No verified credential for this document yet."))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private func photoSection(_ doc: IDDocument) -> some View {
        Section {
            HStack(spacing: 16) {
                if let img = store.idDocuments.photo(for: doc) {
                    Image(uiImage: img)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(width: 90, height: 110)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                } else {
                    RoundedRectangle(cornerRadius: 10)
                        .fill(Color.gray.opacity(0.15))
                        .frame(width: 90, height: 110)
                        .overlay(Image(systemName: doc.iconName)
                            .font(.title)
                            .foregroundStyle(.tertiary))
                }
                VStack(alignment: .leading, spacing: 6) {
                    Text(doc.displayName)
                        .font(.title3.weight(.semibold))
                    if let native = doc.nativeDisplayName {
                        Text(native)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    Text("\(doc.kindLabel) · \(doc.summary)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    // Small schema version so different record schemas are
                    // trackable (ADR-0037); replaces any unclear "v1" label.
                    Text("ID schema \(doc.displaySchemaVersion)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }
            .padding(.vertical, 4)
            // The credential and the document it was minted from are one
            // subject, so they read as one box rather than two.
            credentialIdContent(doc)
        }
    }

    @ViewBuilder
    private func issueVerifiedSection(_ doc: IDDocument) -> some View {
        Section {
            switch issuanceState {
            case .idle:
                Text("Send your passport's chip-signed details to Musnad by Elabify for verification and a sanctions check. You get back a verified credential in your wallet that you can share with any compatible app. Your passport details are never written on-chain; only a private anchor (a code with no personal data) is.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                IssuanceConsentDisclosure()
                IssuerPickerField(
                    knownIssuers: store.knownIssuers,
                    selectedEntry: $selectedIssuerEntry,
                    customURL: $customIssuerURL
                )
                Button {
                    Task { await runIssuance(for: doc) }
                } label: {
                    Label("Issue verified credential", systemImage: "checkmark.seal")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .disabled(
                    doc.sodFilename == nil
                    || store.sandwich == nil
                    || resolvedIssuerBaseURL == nil
                )
            case .submitting:
                HStack {
                    ProgressView().controlSize(.small)
                    Text("Submitting to \(IssuerSelection.displayName(forHost: submittingHost, labels: IssuerLabelStore.shared))…")
                        .font(.callout)
                }
            case .pendingReview(let pendingId, let preVerified, let reason):
                Label(
                    preVerified ? "Submitted, pre-verified" : "Submitted, awaiting manual review",
                    systemImage: preVerified ? "checkmark.seal" : "clock.badge.questionmark"
                )
                .font(.callout.weight(.semibold))
                .foregroundStyle(preVerified ? .green : .orange)
                if preVerified {
                    Text("Musnad accepted your passport's chip-signed data and confirmed it traces to a recognized national passport authority. It is now pending review; a reviewer will approve it shortly.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    Text("Automatic checks did not finish (\(reason)). A reviewer will look at your submission shortly; you can close this screen.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Text("Pending ID: \(pendingId)")
                    .font(.caption.monospaced())
                    .foregroundStyle(.tertiary)
                    .textSelection(.enabled)
                    .lineLimit(2)
                    .truncationMode(.middle)
            case .submittedForAnchor(let credentialId):
                Label("Submitted; anchoring in background", systemImage: "checkmark.seal")
                    .foregroundStyle(.green)
                    .font(.callout.weight(.semibold))
                Text("Your credential has been created and is being finalized. You can close this screen and keep using the app. It will appear on the Identity tab shortly; the pending item at the top of the tab has a cancel option. Your passport details are never written on-chain.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text("Credential: \(credentialId)")
                    .font(.caption.monospaced())
                    .foregroundStyle(.tertiary)
                    .textSelection(.enabled)
                    .lineLimit(2)
                    .truncationMode(.middle)
            case .failed(let msg):
                Label(msg, systemImage: "exclamationmark.triangle")
                    .font(.callout)
                    .foregroundStyle(.red)
                Button {
                    issuanceState = .idle
                } label: {
                    Text("Try again").frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
            }
            if doc.sodFilename == nil {
                Text("The chip's signed data wasn't captured. Hold your passport to the phone again so Maknoon can store it; the issuer needs it to verify.")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }

            // Sanctions screening sits immediately below the issue
            // action: it runs against the SAME selected issuer and its
            // result is part of the verification the credential carries.
            sanctionsCheckButton(doc)
            sanctionsResultView(doc)
        } header: {
            HStack(spacing: 6) {
                Text("Identity Verified Credential")
                HelpChip(
                    "How verification works",
                    accessibilityTitle: "How verification works",
                    message: "Musnad by Elabify checks your passport chip and screens your name against sanctions lists, then issues a credential your wallet can present. Your passport details are never written on-chain. Only a private anchor, a code with no personal data, is recorded so apps can confirm the credential is valid."
                )
            }
        }
    }

    /// Sanctions-check action, placed directly below the "Issue
    /// verified credential" button as its secondary counterpart. Runs
    /// against the same selected issuer.
    @ViewBuilder
    private func sanctionsCheckButton(_ doc: IDDocument) -> some View {
        Button {
            Task { await runSanctionsCheck(for: doc) }
        } label: {
            HStack(spacing: 8) {
                if sanctionsState == .checking {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: "shield.lefthalf.filled")
                }
                Text(doc.sanctionsResult == nil ? "Check against OpenSanctions" : "Re-check sanctions")
                    .fontWeight(.medium)
            }
        }
        .disabled(sanctionsState == .checking || resolvedIssuerBaseURL == nil)

        if case .failed(let msg) = sanctionsState {
            Label(msg, systemImage: "exclamationmark.triangle")
                .font(.caption)
                .foregroundStyle(.red)
        }
    }

    /// OpenSanctions screening outcome, rendered below the check
    /// button as a single grouped card. The trailing caption explains
    /// what data leaves the device.
    @ViewBuilder
    private func sanctionsResultView(_ doc: IDDocument) -> some View {
        if let result = doc.sanctionsResult {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Screening result")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    sanctionsPill(result.outcome)
                }
                row("Last screened", value: formattedScreenDate(result.screenedAt))
                row("Dataset", value: result.datasetVersion, monospaced: true)
                if result.outcome != .clean {
                    ForEach(Array(result.matches.enumerated()), id: \.offset) { _, m in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(m.name).font(.callout.weight(.medium))
                            Text(m.listName).font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                }
                if screenIsStale(result.screenedAt) {
                    Label("Last screened more than 30 days ago. Re-check recommended.", systemImage: "clock.arrow.circlepath")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }
            .padding(.vertical, 2)
        }

        Text("Sends only your name and date of birth to Musnad by Elabify for a sanctions check. Your photo and chip data stay on this phone.")
            .font(.caption)
            .foregroundStyle(.tertiary)
    }

    // MARK: -- on-device chip authenticity (ICAO 9303 Passive Auth)

    @ViewBuilder
    private func chipAuthSection(_ doc: IDDocument) -> some View {
        Section {
            HStack {
                Text("Chip authenticity")
                    .font(.callout.weight(.medium))
                Spacer()
                if passiveAuthRunning {
                    ProgressView().controlSize(.small)
                } else if let r = doc.passiveAuthResult {
                    chipAuthPill(r)
                } else {
                    Text("Not checked").font(.caption).foregroundStyle(.secondary)
                }
            }
            if let r = doc.passiveAuthResult, r.status != .verified {
                Text(chipAuthDetail(r))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Button {
                Task { await runPassiveAuth(for: doc, force: true) }
            } label: {
                Label("Re-check chip", systemImage: "arrow.clockwise")
                    .font(.callout)
            }
            .disabled(passiveAuthRunning)
        } header: {
            Text("Passport chip")
        }
    }

    @ViewBuilder
    private func chipAuthPill(_ r: PassiveAuthResult) -> some View {
        let (label, color, icon): (String, Color, String) = {
            switch r.status {
            case .verified:     return ("Verified", .green, "checkmark.seal.fill")
            case .integrityOnly:
                // Expired: the chain DID anchor to a trusted CSCA, it is simply
                // past its validity window, so "Authentic" is earned.
                //
                // Not-in-list: the signature verifies against a DSC carried by
                // the chip itself, but no trusted CSCA anchors it, so nothing
                // rules out a chip self-signed by a forger with their own DSC and
                // CSCA. This previously read "Genuine" in confident blue with a
                // checkmark seal, which asserted the strongest possible claim for
                // the one state that cannot support it. "Genuine" is now reserved
                // for an anchored result.
                return r.reason == "dsc_or_chain_expired"
                    ? ("Authentic", .orange, "clock.badge.exclamationmark.fill")
                    : ("Signer not recognized", .secondary, "questionmark.seal")
            case .failed:       return ("Failed", .red, "xmark.seal.fill")
            case .unavailable:  return ("Unavailable", .secondary, "questionmark.circle")
            }
        }()
        HStack(spacing: 4) {
            Image(systemName: icon)
            Text(label)
        }
        .font(.caption.weight(.semibold))
        .foregroundStyle(color)
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(color.opacity(0.12))
        .clipShape(Capsule())
    }

    private func chipAuthDetail(_ r: PassiveAuthResult) -> String {
        switch r.status {
        case .verified:      return ""
        case .integrityOnly:
            if r.reason == "dsc_or_chain_expired" {
                return Loc.t("The chip's data is intact and validly signed, but the signer certificate is past its validity window (expected for an expired passport). This checks chip authenticity, not document validity, so it is not a forgery signal.")
            }
            // no_matching_csca: genuine chip, but we don't carry its national signer.
            return Loc.t("The chip's data is genuine and validly signed, but this passport's national signing certificate (CSCA) isn't in the trust list on this phone, which doesn't cover every country. The issuer verifies it on its side. Not a sign of tampering.")
        case .failed:
            // Real failure - surface the signer DN for diagnosis.
            let signer = r.dscIssuer.map { "\n\nSigner (DSC) issuer: \($0)" } ?? ""
            return String(format: Loc.t("The check on this phone failed (%@): the chip's data did not match its signed hashes, or the SOD signature did not verify. The issuer makes the authoritative decision."), "\(r.reason)") + signer
        case .unavailable:   return String(format: Loc.t("Could not run the check on this phone (%@)."), "\(r.reason)")
        }
    }

    /// Resolve a CSCA-bundle source (first known issuer host), refresh the
    /// trust bundle, run Passive Auth from the stored chip bytes, and persist
    /// the verdict. Soft signal; never blocks issuance.
    private func runPassiveAuth(for doc: IDDocument, force: Bool = false) async {
        if passiveAuthRunning { return }
        if !force, doc.passiveAuthResult != nil { return }
        passiveAuthRunning = true
        defer { passiveAuthRunning = false }
        await store.ensurePassiveAuth(for: doc, force: force)
    }

    /// Host string shown in the "Submitting to …" line during the
    /// network request. Mirrors the URL the request actually targets
    /// so users with a custom issuer entry see their own host (and
    /// port, when one is set), not a hardcoded production hostname.
    private var submittingHost: String {
        guard let base = resolvedIssuerBaseURL,
              let host = base.host
        else { return Loc.t("issuer") }
        if let port = base.port { return "\(host):\(port)" }
        return host
    }

    /// The base URL that the issuance POST should target. Returns nil
    /// when the user picked Custom and hasn't typed a parseable URL
    /// yet, that nil disables the submit button so we don't fire
    /// half-formed requests.
    // MARK: -- sanctions screening

    @ViewBuilder
    private func sanctionsPill(_ outcome: SanctionsOutcome) -> some View {
        let (label, color, icon): (String, Color, String) = {
            switch outcome {
            // Text(String) is the verbatim initializer, so these must go through
            // Loc.t() or the pill renders English in every locale.
            case .clean:        return (Loc.t("No match"), .green, "checkmark.shield.fill")
            case .sanctioned:   return (Loc.t("Sanctioned"), .red, "xmark.shield.fill")
            case .pep:          return (Loc.t("PEP match"), .orange, "exclamationmark.shield.fill")
            case .inconclusive: return (Loc.t("Inconclusive"), .orange, "questionmark.diamond.fill")
            case .error:        return (Loc.t("Screening error"), .secondary, "wifi.exclamationmark")
            }
        }()
        HStack(spacing: 4) {
            Image(systemName: icon)
            Text(label)
        }
        .font(.caption.weight(.semibold))
        .foregroundStyle(color)
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(color.opacity(0.12))
        .clipShape(Capsule())
    }

    private func screenIsStale(_ date: Date) -> Bool {
        Date().timeIntervalSince(date) > 30 * 24 * 3600
    }

    private func formattedScreenDate(_ date: Date) -> String {
        let f = DateFormatter()
        f.dateStyle = .medium
        f.timeStyle = .short
        f.timeZone = TimeZone(identifier: "UTC")
        return "\(f.string(from: date)) UTC"
    }

    @MainActor
    private func runSanctionsCheck(for doc: IDDocument) async {
        guard let baseURL = resolvedIssuerBaseURL else {
            sanctionsState = .failed("Pick an issuer or enter a custom URL first.")
            return
        }
        sanctionsState = .checking
        // Use the Latin MRZ name so the screened identity matches what
        // the issuer screens at issuance time. DOB is converted from the
        // chip's YYMMDD to ISO 8601. Nationality is omitted: name + DOB
        // is the primary OpenSanctions matching signal, and it sidesteps
        // an alpha-3/alpha-2 mismatch in the holder-run path.
        let familyName = (doc.latinSurname ?? doc.surname)
            .replacingOccurrences(of: "<", with: " ")
            .trimmingCharacters(in: .whitespaces)
        let givenName = (doc.latinGivenNames ?? doc.givenNames)
            .replacingOccurrences(of: "<", with: " ")
            .trimmingCharacters(in: .whitespaces)
        let dob = Self.yymmddToISO(doc.dateOfBirth)
        do {
            let result = try await SanctionsScreeningClient.check(
                givenName: givenName,
                familyName: familyName,
                dateOfBirth: dob,
                nationality: nil,
                issuerBaseURL: baseURL,
            )
            store.idDocuments.setSanctionsResult(result, for: doc.id)
            sanctionsState = .idle
        } catch {
            sanctionsState = .failed((error as? LocalizedError)?.errorDescription ?? "\(error)")
        }
    }

    /// Convert a chip YYMMDD to ISO 8601 YYYY-MM-DD using the birth
    /// century heuristic (YY <= current 2-digit year → 2000s, else 1900s).
    static func yymmddToISO(_ yymmdd: String) -> String {
        guard yymmdd.count == 6, yymmdd.allSatisfy(\.isNumber) else { return yymmdd }
        let yy = Int(yymmdd.prefix(2)) ?? 0
        let mm = String(yymmdd.dropFirst(2).prefix(2))
        let dd = String(yymmdd.suffix(2))
        let currentYY = Calendar.current.component(.year, from: Date()) % 100
        let century = yy <= currentYY ? 2000 : 1900
        return String(format: "%04d-%@-%@", century + yy, mm, dd)
    }

    private var resolvedIssuerBaseURL: URL? {
        IssuerSelection.resolveBaseURL(
            selectedEntry: selectedIssuerEntry,
            customURL: customIssuerURL,
            knownIssuers: store.knownIssuers
        )
    }

    @MainActor
    private func runIssuance(for doc: IDDocument) async {
        guard let baseURL = resolvedIssuerBaseURL else {
            issuanceState = .failed("Pick an issuer or enter a custom URL.")
            return
        }
        issuanceState = .submitting
        do {
            switch try await IDDocumentIssuance.submit(doc: doc, store: store, baseURL: baseURL) {
            case .submittedForAnchor(let credentialId):
                issuanceState = .submittedForAnchor(credentialId: credentialId)
            case .pendingReview(let pendingId, let preVerified, let reason):
                issuanceState = .pendingReview(
                    pendingId: pendingId,
                    proofPreVerified: preVerified,
                    reason: reason
                )
            }
        } catch {
            issuanceState = .failed(
                (error as? LocalizedError)?.errorDescription ?? "\(error)"
            )
        }
    }

    private func nicknameSection(_ doc: IDDocument) -> some View {
        Section {
            HStack {
                TextField("Nickname (optional)", text: $nicknameDraft)
                    .autocorrectionDisabled()
                Button("Save") {
                    let trimmed = nicknameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                    store.idDocuments.setNickname(trimmed.isEmpty ? nil : trimmed, for: doc.id)
                }
                .disabled(nicknameDraft == (doc.nickname ?? ""))
            }
        } header: {
            Text("Nickname")
        } footer: {
            Text("Use a friendly label like \"Personal passport\" or \"Work ID\".")
                .font(.caption)
        }
    }

    /// Menu picker that lets the user move this scanned passport into
    /// a user-created folder, or back to the "All credentials" root.
    /// Same shape as the equivalent picker on CredentialPresentView so
    /// both kinds of cards share one Identity-tab folder space.
    private func folderSection(_ doc: IDDocument) -> some View {
        let cardId = "passport:\(doc.id.uuidString)"
        let folders = store.credentialFolderStore.folders
        let currentFolderId = store.credentialFolderStore.folderId(forCard: cardId)
        let currentFolderName = folders.first(where: { $0.id == currentFolderId })?.name ?? "None"
        return Section {
            Menu {
                Button {
                    store.credentialFolderStore.assign(cardId: cardId, to: nil)
                } label: {
                    if currentFolderId == nil {
                        Label("None (All credentials)", systemImage: "checkmark")
                    } else {
                        Text("None (All credentials)")
                    }
                }
                ForEach(folders, id: \.id) { folder in
                    Button {
                        store.credentialFolderStore.assign(cardId: cardId, to: folder.id)
                    } label: {
                        if currentFolderId == folder.id {
                            Label(folder.name, systemImage: "checkmark")
                        } else {
                            Text(folder.name)
                        }
                    }
                }
            } label: {
                HStack {
                    Text("Folder")
                    Spacer()
                    Text(currentFolderName)
                        .foregroundStyle(.secondary)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
            }
            .foregroundStyle(.primary)
        } header: {
            Text("Folder")
        } footer: {
            Text("Folders live at the root and group cards on the Identity tab.")
                .font(.caption)
        }
    }

    private func deleteSection(_ doc: IDDocument) -> some View {
        Section {
            Button(role: .destructive) {
                // Dismiss BEFORE mutating the store. The view body
                // resolves `doc` by re-querying `store.idDocuments`
                // through the `documentId` UUID; if we remove first
                // the computed `doc` is nil before `dismiss()` runs
                // and the sheet's NavigationStack is left rendering
                // an empty body, with the back / close affordance
                // tied to a phantom view.
                let idToRemove = doc.id
                dismiss()
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(350))
                    store.idDocuments.remove(id: idToRemove)
                }
            } label: {
                Label("Delete document", systemImage: "trash")
                    .frame(maxWidth: .infinity)
            }
        } footer: {
            Text("Removes the passport from Maknoon on this phone. Your physical passport is not affected. Elabify issuers do not keep, track, or share your identity information beyond processing your verification.")
                .font(.caption)
        }
    }

    private func row(_ label: String, value: String, monospaced: Bool = false) -> some View {
        HStack {
            Text(LocalizedStringKey(label)).foregroundStyle(.secondary)
            Spacer()
            Text(value)
                .font(monospaced ? .system(.body, design: .monospaced) : .body)
                .textSelection(.enabled)
        }
    }

    private func dateString(_ date: Date) -> String {
        let f = DateFormatter()
        f.dateStyle = .medium
        f.timeStyle = .short
        return f.string(from: date)
    }
}
