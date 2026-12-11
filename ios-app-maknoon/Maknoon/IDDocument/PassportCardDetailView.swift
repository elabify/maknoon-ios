// The retail passport detail: one navy hero card merging the scanned chip with
// its pinned-network anchors (ADR-0039). Replaces the old IDDocumentDetailView
// as the primary passport screen; the technical table + management actions move
// behind "Advanced options" (the existing IDDocumentDetailView, lightly edited).
//
// Tap a passport badge on the Identity tab → here. One tap on the card's QR icon
// (or the Show QR button) produces the server-assisted verifier QR; Share offers
// the rendered card image; Advanced options pushes the full detail.

import SwiftUI
import UIKit
import LocalAuthentication

struct PassportCardDetailView: View {
    let documentId: UUID
    @Environment(HolderStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    /// Advanced opt-in (Settings, Identity) to also show testnet anchor badges.
    /// Off by default: the credential always shows, but testnet anchor chips
    /// (Sepolia, Base Sepolia) are hidden unless the holder turns this on.
    @AppStorage("maknoon.showTestnetAnchors") private var showTestnetAnchors = false

    /// Credential chosen for presentation (issued match when present, else a
    /// freshly minted self-signed one). Drives the Show-QR sheet.
    @State private var presentCredential: Credential?
    @State private var presentError: String?
    @State private var shareImage: ShareableImage?
    @State private var sharing = false
    @State private var passiveAuthRunning = false

    /// In-app privacy mask. Defaults to ON (blurred) every time the passport is
    /// opened: the photo + all personal fields are blurred until the holder taps
    /// the eyeball. This is a VIEW-ONLY state. It never affects what a QR or the
    /// Share image contains (those render `forSharing: true`, always unmasked).
    @State private var revealed = false
    /// Blur strength for the masked state.
    private let maskBlur: CGFloat = 9
    /// Tap-to-expand "what was checked" facts behind the chip seal.
    @State private var showChipFacts = false
    /// True while a screen recording or mirror is active. Forces the mask on
    /// (overriding the reveal) so passport values don't leak into a capture.
    @State private var screenCaptured = false
    /// Drives the full anchor list. The strip can only fit three chips, so
    /// beyond that the card showed "+6" and the holder had no way to find out
    /// which six.
    @State private var showAllAnchors = false

    private var doc: IDDocument? { store.idDocuments.documents.first { $0.id == documentId } }

    private var matchedCredential: Credential? {
        guard let doc else { return nil }
        return PassportPairing.matchedCredential(
            for: doc, in: store.credentials, holderDID: store.sandwich?.holderDID
        )
    }

    private var anchors: [AnchorEntry] { matchedCredential?.anchor?.anchors ?? [] }

    /// Anchors shown on the card: production always, everything else only when
    /// the holder opted in via Settings, Identity, Advanced.
    ///
    /// The second arm is deliberately `showTestnetAnchors` alone rather than
    /// `showTestnetAnchors && isTestnet(...)`. An anchor on a chain the app does
    /// not recognise satisfied NEITHER arm and was therefore invisible in both
    /// modes: Pharos and HashKey anchors landed on chain and never appeared,
    /// with no way for a holder to see them. Any chain we add from now on shows
    /// up under the toggle without needing an app release first.
    /// Sorted, so the strip is identical on every device holding this
    /// credential. The issuer returns anchors in batch-landing order, which is
    /// a race between chains; without this the gold primary ring landed on
    /// whichever chain confirmed first.
    private var shownAnchors: [AnchorEntry] {
        ChainMark.sortedForDisplay(
            anchors.filter { ChainMark.isProduction($0.chain) || showTestnetAnchors }
        )
    }

    var body: some View {
        Group {
            if let doc {
                ScrollView {
                    VStack(spacing: 16) {
                        heroCard(doc)
                        actions(doc)
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 10)
                    .padding(.bottom, 28)
                }
                .navigationTitle("Passport")
                .navigationBarTitleDisplayMode(.inline)
                .trackingScreenCapture($screenCaptured)
                .sheet(item: $presentCredential) { cred in
                    NavigationStack {
                        CredentialPresentView(credential: cred, passportMode: true).environment(store)
                    }
                }
                .sheet(item: $shareImage) { wrap in
                    ActivityView(items: [wrap.image] + (wrap.link.map { [$0 as Any] } ?? []))
                }
                .sheet(isPresented: $showAllAnchors) {
                    // The testnet toggle applies here too, but the sheet is
                    // told how many it removed: a credential anchored only on
                    // test networks must not read as anchored on nothing.
                    AnchorListSheet(anchors: shownAnchors,
                                    hiddenCount: anchors.count - shownAnchors.count,
                                    credentialId: matchedCredential?.header.cid)
                }
                // Resolve the chip-authenticity badge on first appear (a safety
                // net in case the post-import run hasn't finished or the app was
                // relaunched); ensurePassiveAuth is a no-op once a result exists.
                .task(id: documentId) {
                    guard doc.passiveAuthResult == nil else { return }
                    passiveAuthRunning = true
                    await store.ensurePassiveAuth(for: doc)
                    passiveAuthRunning = false
                }
            } else {
                Color.clear.onAppear { dismiss() }
            }
        }
    }

    // MARK: -- hero card

    @ViewBuilder
    private func heroCard(_ doc: IDDocument, forSharing: Bool = false) -> some View {
        let palette = SchemaPalette.forSchema(passportSchemaURI)
        let fg = palette.foreground
        // Masked on-screen unless the holder revealed it; never masked in the
        // shareable render (forSharing), so Share / QR are unaffected. A live
        // screen capture (recording / mirror) forces the mask back on even if
        // the holder had revealed the values.
        let masked = !forSharing && (!revealed || screenCaptured)
        VStack(alignment: .leading, spacing: 0) {
            // header: icon + Passport + version, eyeball + logo
            HStack(alignment: .center, spacing: 9) {
                Image(systemName: palette.iconSystemName).font(.title3)
                Text("Passport").font(.title3.weight(.bold))
                Text("v\(doc.displaySchemaVersion)")
                    .font(.caption2.weight(.semibold))
                    .padding(.horizontal, 6).padding(.vertical, 1)
                    .overlay(Capsule().stroke(fg.opacity(0.4), lineWidth: 1))
                Spacer()
                // Privacy toggle, immediately left of the Maknoon logo. Off (eye
                // slash) = blurred, the default; tap to reveal the underlying data.
                if !forSharing {
                    Button {
                        withAnimation(.easeInOut(duration: 0.15)) { revealed.toggle() }
                    } label: {
                        Image(systemName: revealed ? "eye" : "eye.slash")
                            .font(.title3)
                            // Pulse while masked so it reads as the "tap to reveal"
                            // control; stops once revealed.
                            .symbolEffect(.pulse, options: .repeating, isActive: !revealed)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(revealed ? "Hide passport details" : "Show passport details")
                }
                Image("MaknoonLogo")
                    .resizable()
                    .scaledToFit()
                    .frame(width: 28, height: 28)
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).stroke(fg.opacity(0.25), lineWidth: 0.5))
                    .accessibilityLabel("Maknoon")
            }
            .foregroundStyle(fg)

            // issuer + passport number
            HStack(alignment: .firstTextBaseline) {
                HStack(spacing: 6) {
                    Text(flagEmoji(forAlpha3: doc.issuingAuthority))
                    Text("Issued by \(issuerCode(doc))")
                        .font(.caption.weight(.semibold))
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 1) {
                    // Label stays visible; only the value is blurred.
                    Text("Passport No").font(.system(size: 9, weight: .semibold)).opacity(0.7)
                    Text(doc.documentNumber)
                        .font(.system(.callout, design: .monospaced).weight(.semibold))
                        .blur(radius: masked ? maskBlur : 0)
                        .modifier(SelectableUnlessMasked(masked: masked))
                }
            }
            .foregroundStyle(fg)
            .padding(.top, 10)

            // photo + fields
            HStack(alignment: .top, spacing: 14) {
                photo(doc, fg: fg)
                    .blur(radius: masked ? maskBlur : 0)
                VStack(alignment: .leading, spacing: 7) {
                    field("Surname", name(doc.latinSurname ?? doc.surname), fg: fg, masked: masked)
                    field("Given names", name(doc.latinGivenNames ?? doc.givenNames), fg: fg, masked: masked)
                    HStack(alignment: .top, spacing: 18) {
                        field("Nationality", issuerCodeFor(doc.nationality), fg: fg, masked: masked)
                        if let sex = doc.sex, !sex.isEmpty { field("Sex", sex.uppercased(), fg: fg, masked: masked) }
                        field("Date of birth", isoDate(doc.dateOfBirth, kind: .birth), fg: fg, masked: masked)
                    }
                    HStack(alignment: .top, spacing: 18) {
                        field("Issued", issueDate(doc) ?? "—", fg: fg, masked: masked)
                        field("Expires", isoDate(doc.dateOfExpiry, kind: .expiry), fg: fg, masked: masked)
                    }
                    if let pob = doc.formattedPlaceOfBirth, !pob.isEmpty {
                        field("Place of birth", pob, fg: fg, masked: masked)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.top, 12)

            Rectangle().fill(fg.opacity(0.16)).frame(height: 1).padding(.vertical, 9)

            // genuine seal (expiry now lives with the other attributes above).
            // On screen the seal is tappable and reveals exactly what was
            // checked, including the honest "holder match not performed" fact.
            HStack(alignment: .center) {
                if forSharing {
                    genuineSeal(doc, fg: fg)
                } else {
                    Button {
                        showChipFacts = true
                    } label: {
                        HStack(spacing: 6) {
                            genuineSeal(doc, fg: fg)
                            Image(systemName: "info.circle")
                                .font(.caption)
                                .foregroundStyle(fg.opacity(0.7))
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("What was checked")
                    .accessibilityHint("Shows what the chip check confirmed")
                    .popover(isPresented: $showChipFacts) {
                        chipFactsPopover(doc)
                            .presentationCompactAdaptation(.popover)
                    }
                }
                Spacer()
            }

            // pinned-network strip — on-screen only. The shared picture omits
            // the registry / address / chain marks (ledger detail isn't part of
            // a shareable ID card) and uses a cleaner rectangular shape.
            // Shown when there is an anchor to display: production always, plus
            // testnets when the holder opted in (ADR-0040 / ADR-0043).
            // Rendered even with nothing to show. A credential with no
            // visible anchor is the one that most needs the networks sheet,
            // and gating the strip on a non-empty list made that case the
            // only one with no way in.
            if !forSharing {
                pinnedStrip(fg: fg)
                    .padding(.top, 9)
            }
        }
        .padding(15)
        .background(palette.gradient)
        .clipShape(RoundedRectangle(cornerRadius: forSharing ? 12 : 22, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: forSharing ? 12 : 22, style: .continuous)
                .stroke(fg.opacity(0.08), lineWidth: 0.5)
        )
        .shadow(color: forSharing ? .clear : .black.opacity(0.35), radius: 18, x: 0, y: 8)
    }

    @ViewBuilder
    private func photo(_ doc: IDDocument, fg: Color) -> some View {
        if let img = store.idDocuments.photo(for: doc) {
            Image(uiImage: img).resizable().aspectRatio(contentMode: .fill)
                .frame(width: 88, height: 108)
                .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).stroke(fg.opacity(0.3), lineWidth: 0.5))
        } else {
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(fg.opacity(0.12))
                .frame(width: 88, height: 108)
                .overlay(Text(monogram(doc)).font(.system(size: 30, weight: .bold)).foregroundStyle(fg.opacity(0.8)))
        }
    }

    private func field(_ label: String, _ value: String, fg: Color, masked: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            // The attribute label stays visible; only the value is blurred.
            Text(LocalizedStringKey(label)).font(.system(size: 9, weight: .semibold)).foregroundStyle(fg.opacity(0.7))
            Text(value).font(.callout.weight(.semibold)).foregroundStyle(fg)
                .blur(radius: masked ? maskBlur : 0)
                .modifier(SelectableUnlessMasked(masked: masked))
        }
    }

    @ViewBuilder
    private func genuineSeal(_ doc: IDDocument, fg: Color) -> some View {
        if passiveAuthRunning && doc.passiveAuthResult == nil {
            // Authenticity check in flight (first import / first open): show a
            // neutral "Checking…" state instead of a premature "Not verified".
            HStack(spacing: 7) {
                ProgressView().controlSize(.small)
                Text("Checking chip…").font(.callout.weight(.semibold)).foregroundStyle(fg)
            }
        } else {
            let g = genuineState(doc)
            HStack(spacing: 7) {
                Image(systemName: g.icon)
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 21, height: 21)
                    .background(g.color, in: Circle())
                Text(LocalizedStringKey(g.label)).font(.callout.weight(.semibold)).foregroundStyle(fg)
            }
        }
    }

    @ViewBuilder
    private func pinnedStrip(fg: Color) -> some View {
        // Production anchors always; testnet anchors only when the holder opted
        // in (Settings, Identity, Advanced, "Show testnet anchors").
        let shown = shownAnchors
        let primary = shown.first
        VStack(alignment: .leading, spacing: 8) {
        HStack(spacing: 10) {
            if let primary, let url = ChainMark.explorerAddressURL(chain: primary.chain, address: primary.registry) {
                // Visibly a hyperlink (accent colour + underline) so it reads as
                // tappable on the navy card, opening the registry contract on the
                // chain's block explorer.
                Link(destination: url) {
                    HStack(spacing: 5) {
                        Image(systemName: "link").font(.caption2)
                        Text("Musnad Registry").font(.caption.weight(.semibold)).underline()
                        Image(systemName: "arrow.up.right").font(.system(size: 9, weight: .bold))
                    }
                }
                .foregroundStyle(Color(hex: 0x9DC0FF))
            } else {
                Text("Musnad Registry").font(.caption.weight(.semibold)).foregroundStyle(fg)
            }
            Spacer(minLength: 6)
            // The whole cluster is the tap target, not just the "+N" bubble:
            // the holder's question is "which networks?", and that question is
            // just as reasonable when all of them happen to fit.
            Button { showAllAnchors = true } label: {
                HStack(spacing: 6) {
                    if shown.isEmpty {
                        Text(Loc.t("Networks")).font(.caption.weight(.semibold)).foregroundStyle(fg)
                        Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold)).foregroundStyle(fg.opacity(0.6))
                    } else {
                        ForEach(Array(shown.prefix(3).enumerated()), id: \.offset) { idx, a in
                            ChainMarkChip(mark: ChainMark.forCAIP2(a.chain), pinned: idx == 0, size: 22)
                        }
                        if shown.count > 3 {
                            Text("+\(shown.count - 3)").font(.caption2.weight(.bold)).foregroundStyle(fg)
                                .frame(width: 22, height: 22).background(fg.opacity(0.14), in: Circle())
                        }
                    }
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel(
                String(
                    format: Loc.t("Anchored on %@ networks. Show all."),
                    String(shown.count)
                )
            )
        }
        // The credential id sits with the registry link because they answer one
        // question together: which record on that registry is this card?
        if let cid = matchedCredential?.header.cid {
            Rectangle().fill(fg.opacity(0.14)).frame(height: 1)
            CopyableIDRow(title: Loc.t("Credential ID"), value: cid, tint: fg)
        }
        }
        .padding(.horizontal, 11).padding(.vertical, 9)
        .background(fg.opacity(0.07), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(fg.opacity(0.10), lineWidth: 1))
    }

    // MARK: -- actions

    @ViewBuilder
    private func actions(_ doc: IDDocument) -> some View {
        VStack(spacing: 12) {
            // A locked sandwich is a state the holder can DO something about,
            // so say so and offer the unlock. Previously this screen only
            // disabled the button below, which rendered a dead control with no
            // explanation: `presentError` only draws after a tap, and a
            // disabled button cannot be tapped.
            SandwichLockedBanner(visible: store.isIdentityLocked)

            Button { showQR(doc) } label: {
                Label("Share QR", systemImage: "qrcode").frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            // Stay tappable while locked so the tap can route to the unlock
            // sheet. Only a passport with nothing to present AND no unlock to
            // offer is genuinely inert.
            .disabled(store.sandwich == nil && matchedCredential == nil && !store.isIdentityLocked)

            HStack(spacing: 12) {
                Button { share(doc) } label: {
                    HStack(spacing: 6) {
                        if sharing { ProgressView().controlSize(.small) }
                        Label("Share", systemImage: "square.and.arrow.up")
                    }.frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .disabled(sharing)
                NavigationLink {
                    IDDocumentDetailView(documentId: documentId).environment(store)
                } label: {
                    Label("Advanced", systemImage: "slider.horizontal.3").frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
            }
            if let presentError {
                Text(presentError).font(.caption).foregroundStyle(.red)
            }
        }
    }

    private func showQR(_ doc: IDDocument) {
        // Gate ENTRY to the Build/Share QR flow with biometric (matches Android).
        // The builder's own actions (Build Online/Offline QR, Copy) don't
        // re-prompt: this single check covers the session.
        Task {
            guard await authorize("Show your passport QR") else { return }
            await MainActor.run {
                presentError = nil
                // Lock check FIRST, ahead of the matched-credential path.
                // A matched credential used to skip this entirely, so the
                // holder reached the QR builder and only discovered the lock
                // when signing failed deep inside the sandwich, reported as
                // "Master seed is not in Keychain (biometric or passcode
                // prompt was denied, or wallet not provisioned)". That names
                // neither cause: the seed is sealed pending a hardware
                // unlock, and no amount of retrying Face ID resolves it.
                if store.isIdentityLocked {
                    store.showHardwareUnlock = true
                    return
                }
                if let matched = matchedCredential {
                    presentCredential = matched
                    return
                }
                guard let sandwich = store.sandwich else {
                    presentError = "Unlock your identity first."
                    return
                }
                do {
                    presentCredential = try LocalCredentialFactory.mint(from: doc, sandwich: sandwich)
                } catch {
                    presentError = (error as? LocalizedError)?.errorDescription ?? "\(error)"
                }
            }
        }
    }

    @MainActor
    private func share(_ doc: IDDocument) { Task { await buildShare(doc) } }

    /// Biometric / device-passcode gate. Returns true when there is no
    /// biometric available (simulator) so the flow still works in dev.
    private func authorize(_ reason: String) async -> Bool {
        let ctx = LAContext()
        ctx.localizedCancelTitle = "Cancel"
        var err: NSError?
        guard ctx.canEvaluatePolicy(.deviceOwnerAuthentication, error: &err) else { return true }
        return (try? await ctx.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)) ?? false
    }

    /// Build the shareable picture: the rectangular card (no ledger strip) with
    /// the default all-attributes verifier QR embedded below it, plus the
    /// verifiable link as share text. Falls back to the card image alone if the
    /// presentation / drop can't be built (offline, locked).
    @MainActor
    private func buildShare(_ doc: IDDocument) async {
        guard await authorize("Share your passport") else { return }
        presentError = nil
        sharing = true
        defer { sharing = false }

        let cardRenderer = ImageRenderer(content: heroCard(doc, forSharing: true).frame(width: 360).environment(store))
        cardRenderer.scale = 3
        let cardImage = cardRenderer.uiImage

        // Credential to present: the issued (anchored) one if matched, else mint.
        let cred: Credential?
        if let matched = matchedCredential {
            cred = matched
        } else if let sandwich = store.sandwich {
            cred = try? LocalCredentialFactory.mint(from: doc, sandwich: sandwich)
        } else {
            cred = nil
        }

        var qr: UIImage?
        var expiresAt: Int64?
        if let cred {
            do {
                let allKeys = Set(cred.merkleTree.sortedKeys)
                let presentation = try await PresentationFactory.build(
                    credential: cred, selectedClaims: allKeys,
                    challenge: "0x" + PresentationFactory.selfNonceHex(),
                    verifierDid: "did:elabify:open", pendingRequest: nil, store: store
                )
                let env = try await PresentationDrop.upload(host: HolderStore.elabifyDropHost, presentation: presentation)
                // Encode the same DropEnvelope JSON the on-screen Online QR uses
                // so a verifier's Maknoon app scans it identically.
                qr = BadgeQR.render(try JSONEncoder().encode(env), scale: 8)
                expiresAt = env.expiresAt
            } catch {
                // image-only fallback
            }
        }

        // No web link in the share: the verifiable QR is the artifact a verifier
        // scans with their Maknoon app. (A public web-verify page is pending
        // backend work; until then a URL would 404.)
        let composed = composeShareImage(card: cardImage, qr: qr, expiresAt: expiresAt)
        if let img = composed ?? cardImage {
            shareImage = ShareableImage(image: img, link: nil)
        } else {
            // Surface rather than silently doing nothing (the button felt dead).
            presentError = cred == nil
                ? "Unlock your identity first, then tap Share."
                : "Could not render the share image. Try again."
        }
    }

    /// Stack the card image over the QR on a light card so the shared picture
    /// reads as one ID with a scannable verifier QR. A footer always carries the
    /// download call-to-action; when the drop carries an expiry it also states
    /// how long the QR stays valid plus the exact ISO 8601 / UTC expiry stamp.
    @MainActor
    private func composeShareImage(card: UIImage?, qr: UIImage?, expiresAt: Int64?) -> UIImage? {
        guard let card else { return nil }
        let pad: CGFloat = 24
        let gap: CGFloat = 20

        let footer = footerString(expiresAt: expiresAt)
        let contentWidth = max(card.size.width, qr?.size.width ?? 0)
        let width = contentWidth + pad * 2
        let footerHeight = ceil(footer.boundingRect(
            with: CGSize(width: width - pad * 2, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil
        ).height)

        var height = pad + card.size.height
        if let qr { height += gap + qr.size.height }
        height += gap + footerHeight + pad

        let renderer = UIGraphicsImageRenderer(size: CGSize(width: width, height: height))
        return renderer.image { _ in
            UIColor(white: 0.97, alpha: 1).setFill()
            UIRectFill(CGRect(x: 0, y: 0, width: width, height: height))
            var y = pad
            card.draw(in: CGRect(x: (width - card.size.width) / 2, y: y, width: card.size.width, height: card.size.height))
            y += card.size.height
            if let qr {
                y += gap
                qr.draw(in: CGRect(x: (width - qr.size.width) / 2, y: y, width: qr.size.width, height: qr.size.height))
                y += qr.size.height
            }
            y += gap
            footer.draw(in: CGRect(x: pad, y: y, width: width - pad * 2, height: footerHeight))
        }
    }

    /// Centered footer lines. Always ends with the download call-to-action; when
    /// an expiry is known it leads with a human "valid for next X minutes" line
    /// and the exact machine-readable ISO 8601 expiry timestamp in UTC (`Z`).
    @MainActor
    private func footerString(expiresAt: Int64?) -> NSAttributedString {
        let para = NSMutableParagraphStyle()
        para.alignment = .center
        para.lineSpacing = 2
        let s = NSMutableAttributedString()
        if let expiresAt {
            let mins = max(0, Int(ceil((TimeInterval(expiresAt) - Date().timeIntervalSince1970) / 60)))
            let iso = ISO8601DateFormatter()   // defaults to UTC, "yyyy-MM-dd'T'HH:mm:ss'Z'"
            let stamp = iso.string(from: Date(timeIntervalSince1970: TimeInterval(expiresAt)))
            s.append(NSAttributedString(
                string: "This QR is valid for the next \(mins) minutes.\n",
                attributes: [
                    .font: UIFont.systemFont(ofSize: 13, weight: .semibold),
                    .foregroundColor: UIColor(white: 0.25, alpha: 1),
                    .paragraphStyle: para,
                ]
            ))
            s.append(NSAttributedString(
                string: "Expires \(stamp) (UTC)\n",
                attributes: [
                    .font: UIFont.monospacedSystemFont(ofSize: 11, weight: .regular),
                    .foregroundColor: UIColor(white: 0.45, alpha: 1),
                    .paragraphStyle: para,
                ]
            ))
        }
        s.append(NSAttributedString(
            string: "Download Elabify Maknoon for Apple and Android to verify",
            attributes: [
                .font: UIFont.systemFont(ofSize: 12, weight: .semibold),
                .foregroundColor: UIColor(white: 0.30, alpha: 1),
                .paragraphStyle: para,
            ]
        ))
        return s
    }

    // MARK: -- formatting helpers

    private func name(_ s: String) -> String {
        let cleaned = s.replacingOccurrences(of: "<", with: " ")
            .split(whereSeparator: { $0 == " " }).joined(separator: " ")
        return cleaned.isEmpty ? "—" : cleaned
    }
    private func issuerCode(_ doc: IDDocument) -> String { issuerCodeFor(doc.issuingAuthority) }
    private func issuerCodeFor(_ alpha3: String) -> String { ISO3166.alpha2(for: alpha3) ?? alpha3.uppercased() }

    private enum DateKind { case birth, expiry }

    /// MRZ YYMMDD → ISO 8601 "YYYY-MM-DD". Birth uses a sliding century window
    /// (yy ≤ current 2-digit year → 2000s, else 1900s); expiry is always 2000s.
    /// Dashes (not slashes) per ISO 8601, and safe to copy into input fields.
    /// Empty / malformed input → "—".
    private func isoDate(_ yymmdd: String, kind: DateKind) -> String {
        guard yymmdd.count == 6, yymmdd.allSatisfy(\.isNumber),
              let yy = Int(yymmdd.prefix(2)) else { return "—" }
        let c = Array(yymmdd)
        let century: Int
        switch kind {
        case .birth:
            var cal = Calendar(identifier: .gregorian)
            cal.timeZone = TimeZone(identifier: "UTC")!
            let currentYY = cal.component(.year, from: Date()) % 100
            century = yy <= currentYY ? 2000 : 1900
        case .expiry:
            century = 2000
        }
        return "\(century + yy)-\(c[2])\(c[3])-\(c[4])\(c[5])"
    }

    /// Date of issue from DG12 tag 0x5F26 (ASCII "YYYYMMDD"), rendered as ISO
    /// 8601 "YYYY-MM-DD". The MRZ never carries an issue date and DG12 is often
    /// absent, so this is nil for many passports (the field then shows "—").
    /// We do NOT substitute the credential's estimated issue date (expiry − 10y)
    /// here: that is an approximation and must not read as a chip-attested fact.
    private func issueDate(_ doc: IDDocument) -> String? {
        guard let dg12 = store.idDocuments.rawDataGroup("dg12", for: doc) else { return nil }
        let b = [UInt8](dg12)
        var i = 0
        while i + 2 < b.count {
            // BER-TLV tag 0x5F26 (date is 8 bytes). Accept short-form length
            // (0x08) and long-form one-byte length (0x81 0x08); some issuers
            // encode it long-form, which a short-form-only scan would miss.
            if b[i] == 0x5F, b[i + 1] == 0x26 {
                var p = i + 2
                var len = Int(b[p])
                if len == 0x81, p + 1 < b.count { p += 1; len = Int(b[p]) }
                let start = p + 1
                if len == 8, start + len <= b.count {
                    let s = String(decoding: b[start..<start + len], as: UTF8.self)
                    if s.count == 8, s.allSatisfy(\.isNumber) {
                        let c = Array(s)
                        return "\(c[0])\(c[1])\(c[2])\(c[3])-\(c[4])\(c[5])-\(c[6])\(c[7])"
                    }
                }
            }
            i += 1
        }
        return nil
    }

    private func truncatedAddress(_ a: String) -> String {
        guard a.count > 12 else { return a }
        return "\(a.prefix(6))…\(a.suffix(4))"
    }

    private func monogram(_ doc: IDDocument) -> String {
        let given = (doc.latinGivenNames ?? doc.givenNames).trimmingCharacters(in: .whitespaces)
        let family = (doc.latinSurname ?? doc.surname).trimmingCharacters(in: .whitespaces)
        let a = given.first.map(String.init) ?? ""
        let b = family.first.map(String.init) ?? ""
        let m = (a + b).uppercased()
        return m.isEmpty ? "ID" : m
    }

    /// alpha-3 → flag emoji via alpha-2 regional indicators. Empty when unknown.
    private func flagEmoji(forAlpha3 alpha3: String) -> String {
        guard let a2 = ISO3166.alpha2(for: alpha3), a2.count == 2 else { return "" }
        let base: UInt32 = 0x1F1E6
        var s = ""
        for u in a2.uppercased().unicodeScalars {
            guard u.value >= 65, u.value <= 90, let scalar = Unicode.Scalar(base + (u.value - 65)) else { return "" }
            s.unicodeScalars.append(scalar)
        }
        return s
    }

    private func genuineState(_ doc: IDDocument) -> (icon: String, color: Color, label: String) {
        if doc.passiveAuthResult?.status == .verified || doc.activeAuthVerifiedLocally == true {
            // Full CSCA-verified chip. "Chip verified" is deliberately narrow:
            // it states the chip was checked, not that the holder was matched.
            return ("checkmark", Color(hex: 0x34d399), "Chip verified")
        }
        switch doc.passiveAuthResult?.status {
        // Chip data is intact + validly signed; the signer just isn't in the
        // on-device CSCA trust list (or is expired). Still a genuine chip, so a
        // confident blue "Chip genuine" badge, not a cautionary yellow. The nuance
        // lives in Advanced options and the tap-to-expand facts.
        case .integrityOnly: return ("checkmark", Color(hex: 0x3b82f6), "Chip genuine")
        case .failed:        return ("xmark", Color(hex: 0xf87171), "Chip check failed")
        default:             return ("questionmark", Color.gray, "Chip not checked")
        }
    }

    private enum ChipFactState { case ok, neutral, fail }

    /// Break the single seal into the three facts it actually stands for, so
    /// the badge never implies the holder was matched to the live person.
    private func chipFacts(_ doc: IDDocument) -> [(label: String, state: ChipFactState)] {
        let sigValid: ChipFactState
        let tracesAuthority: ChipFactState
        switch doc.passiveAuthResult?.status {
        case .verified:
            sigValid = .ok; tracesAuthority = .ok
        case .integrityOnly:
            // Validly signed, but the national signer isn't confirmed on this
            // device (expired, or its CSCA isn't in the on-device trust list).
            sigValid = .ok; tracesAuthority = .neutral
        case .failed:
            sigValid = .fail; tracesAuthority = .fail
        default:
            if doc.activeAuthVerifiedLocally == true { sigValid = .ok; tracesAuthority = .ok }
            else { sigValid = .neutral; tracesAuthority = .neutral }
        }
        // NOTE: we intentionally do NOT surface a "holder match" fact. Maknoon
        // does not compare the live person to the passport photo, and until it
        // can, advertising the gap is misleading (possession is not ownership).
        // Confirming the holder is the verifier's responsibility. ADR-0069.
        return [
            (Loc.t("Chip signature valid"), sigValid),
            (Loc.t("Data traces to a national passport authority"), tracesAuthority),
        ]
    }

    @ViewBuilder
    private func chipFactsPopover(_ doc: IDDocument) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(Loc.t("What was checked")).font(.subheadline.weight(.semibold))
            ForEach(Array(chipFacts(doc).enumerated()), id: \.offset) { _, fact in
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: fact.state == .ok
                          ? "checkmark.circle.fill"
                          : fact.state == .fail ? "xmark.circle.fill" : "minus.circle")
                        .foregroundStyle(fact.state == .ok ? .green : fact.state == .fail ? .red : .secondary)
                    Text(fact.label)
                        .font(.callout)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(16)
        .frame(maxWidth: 320)
    }
}

/// Enables text selection unless masked. A ternary `.textSelection(masked ? .disabled
/// : .enabled)` won't type-check (the two selectabilities are distinct types), so a
/// @ViewBuilder conditional picks one. Masked values can't be selected/copied.
private struct SelectableUnlessMasked: ViewModifier {
    let masked: Bool
    @ViewBuilder func body(content: Content) -> some View {
        if masked { content.textSelection(.disabled) }
        else { content.textSelection(.enabled) }
    }
}

/// Identifiable wrapper so a rendered image can drive a `.sheet(item:)`.
private struct ShareableImage: Identifiable {
    let id = UUID()
    let image: UIImage
    let link: String?
}

/// Minimal UIActivityViewController bridge for sharing the rendered card image.
private struct ActivityView: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }
    func updateUIViewController(_ vc: UIActivityViewController, context: Context) {}
}

/// Every network a credential is anchored on, in canonical order.
///
/// The card's strip fits three chips and then says "+6", which names nothing.
/// This is where the holder finds out which six, and can follow each one to
/// the chain to check the claim rather than trusting the card.
///
/// Scrolls, so the list is never truncated however many chains are added.
/// Android's AnchorListSheet mirrors this.
struct AnchorListSheet: View {
    let anchors: [AnchorEntry]
    /// Anchors the testnet toggle removed from `anchors`. Shown as a count so
    /// a filtered list never reads as "anchored on nothing".
    var hiddenCount: Int = 0
    /// The credential these anchors belong to. The new-networks action is
    /// scoped to it: acting across every credential the holder owns would
    /// re-mint, and pay gas for, cards the holder never asked about.
    var credentialId: String?
    @Environment(HolderStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    @State private var busy = false
    @State private var result: String?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    if anchors.isEmpty && hiddenCount == 0 {
                        // An empty list is still worth showing. A credential
                        // with no anchor the holder can see is exactly the one
                        // that needs this screen most, and hiding the list hid
                        // the only way to reach the action.
                        Text(Loc.t("Not anchored on any network you can see yet."))
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(Array(anchors.enumerated()), id: \.offset) { _, a in
                            AnchorRow(anchor: a)
                        }
                    }
                } footer: {
                    if hiddenCount > 0 {
                        Text(String(
                            format: Loc.t("%@ anchored on test networks, hidden by your settings."),
                            String(hiddenCount)
                        ))
                        .font(.caption)
                    }
                }
                if let credentialId { newNetworksSection(credentialId: credentialId) }

            }
            .navigationTitle(Loc.t("Anchored networks"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(Loc.t("Done")) { dismiss() }
                }
            }
        }
    }

    /// Both the collect and the reissue paths hand back a credential with a
    /// NEW cid, which supersedes the one this sheet was opened for. Nothing
    /// told the sheet that: it kept showing the anchors it captured on open,
    /// so a successful collect looked identical to a hang. Wait for the old
    /// credential to disappear from the wallet, then close so the card behind
    /// redraws from the replacement.
    private func waitForReplacement(of credentialId: String) async {
        // The pickup poller runs on a 10-second cadence; give it a few turns
        // before giving up and leaving the message on screen.
        for _ in 0..<12 {
            try? await Task.sleep(for: .seconds(5))
            if !store.credentials.contains(where: { $0.header.cid == credentialId }) {
                dismiss()
                return
            }
        }
    }

    @ViewBuilder
    private func newNetworksSection(credentialId: String) -> some View {
        Section {
            Button {
                Task {
                    busy = true
                    result = nil
                    let outcome = await store.upgradeCredentialToNewLedgers(credentialId: credentialId)
                    busy = false
                    switch outcome {
                    case .upgraded(let networks):
                        result = String(
                            format: Loc.t("Reissuing onto %@. The updated credential arrives shortly."),
                            networks.map { ChainMark.forCAIP2($0).name }.joined(separator: ", ")
                        )
                        await waitForReplacement(of: credentialId)
                    case .collect:
                        // The case that made this look broken: the wallet held
                        // an older card while the issuer already had a newer
                        // one, so "nothing to do" was true of the issuer's
                        // latest and false of what the holder could see.
                        result = Loc.t("A newer version of this credential is ready. Collecting it now.")
                        await waitForReplacement(of: credentialId)
                    case .anchoring(let chains):
                        // No new credential: the card keeps its identity and
                        // simply gains anchors, so nothing to wait for here.
                        result = String(
                            format: Loc.t("Anchoring on %@. This can take a few minutes."),
                            chains.map { ChainMark.forCAIP2($0).name }.joined(separator: ", ")
                        )
                    case .declined(let why):
                        result = why
                    case .alreadyCurrent:
                        result = Loc.t("Already on every available network.")
                    case .failed(let why):
                        // Never silently report "nothing to do" for a failure:
                        // they are different answers and only one is worth
                        // retrying.
                        result = String(format: Loc.t("Could not reach the issuer: %@"), why)
                    }
                }
            } label: {
                HStack {
                    Text(Loc.t("Add to new networks"))
                    if busy { Spacer(); ProgressView() }
                }
            }
            .disabled(busy)
            if let result {
                Text(result).font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

private struct AnchorRow: View {
    let anchor: AnchorEntry

    private var mark: ChainMark { ChainMark.forCAIP2(anchor.chain) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                ChainMarkChip(mark: mark, size: 26)
                VStack(alignment: .leading, spacing: 2) {
                    Text(mark.name).font(.body.weight(.semibold))
                    // The raw CAIP-2 id, because the friendly name for an
                    // unrecognised chain IS the id and a holder checking an
                    // anchor needs the exact one either way.
                    Text(anchor.chain)
                        .font(.caption2.monospaced())
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }
            Text(
                String(
                    format: Loc.t("Anchored %@"),
                    Date(timeIntervalSince1970: TimeInterval(anchor.anchoredAt))
                        .formatted(date: .abbreviated, time: .shortened)
                )
            )
            .font(.caption)
            .foregroundStyle(.secondary)

            HStack(spacing: 14) {
                if let tx = ChainMark.explorerTxURL(chain: anchor.chain, txHash: anchor.batchTxHash) {
                    Link(destination: tx) {
                        Label(Loc.t("Transaction"), systemImage: "arrow.up.right.square")
                            .font(.caption.weight(.medium))
                    }
                }
                if let reg = ChainMark.explorerAddressURL(chain: anchor.chain, address: anchor.registry) {
                    Link(destination: reg) {
                        Label(Loc.t("Registry"), systemImage: "doc.text.magnifyingglass")
                            .font(.caption.weight(.medium))
                    }
                }
            }
        }
        .padding(.vertical, 4)
    }
}
