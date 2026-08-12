// First-launch onboarding for the Identity Sandwich.
//
// Flow (per the Maknoon onboarding spec):
//
//   welcome
//      ├─ create new identity ─►  passphraseEntry ─►  provisioning ─►
//      │                          encryptedBackup ─►  passportScan ─►  recommendWallet ─►  done
//      │                              └─ skip (not recommended) ─►  passportScan ─►  …
//      └─ restore ─►  RecoveryView (separate)
//
// Notes:
//   - The 24-word seed phrase is NOT shown or verified during onboarding;
//     it stays viewable later in Settings, Local Key. The encrypted backup
//     is the primary recovery path. (The reveal/verify views below are kept
//     only for the restore flow's re-reveal affordance.)
//   - Passphrase is MANDATORY. There is no "skip passphrase" branch.
//   - The encrypted backup can be skipped (not recommended); it can be
//     created later from Settings. On free Apple ID teams the upload step
//     fails at runtime with a clear message because CloudKit needs the paid
//     Developer Program.

import SwiftUI

struct OnboardingView: View {
    @Environment(HolderStore.self) private var store

    enum Phase: Equatable {
        case welcome
        /// Restore from a written-down 24-word recovery phrase. Lands
        /// on RecoveryView's picker so the user can also pivot to the
        /// encrypted-file path from there if they change their mind.
        case restore
        /// Restore from an encrypted backup file. Lands directly on
        /// RecoveryView's file-import path, skipping the picker.
        case restoreEncryptedBackup
        case reveal
        case verify
        case passphraseEntry
        case encryptedBackup
        case provisioning
        /// Post-identity steps (sandwich already adopted): optionally scan a
        /// passport to mint a credential, then recommend a first wallet.
        case passportScan
        case recommendWallet
    }

    @State private var phase: Phase = .welcome
    @State private var revealed = false
    @State private var confirmedOffline = false
    @State private var passphrase = ""
    @State private var passphraseConfirm = ""
    @State private var pendingEntropy: Data?
    @State private var pendingWords: [String] = []
    @State private var pendingSandwich: IdentitySandwich?
    @State private var errorMessage: String?
    @State private var backupWorking = false
    @State private var showBackupExporter = false
    @State private var pendingBackupDocument: MaknoonBackupDocument?
    @State private var showOnboardingPassport = false
    @State private var showHardwarePicker = false

    var body: some View {
        NavigationStack {
            content
                .navigationTitle(navigationTitle)
                .navigationBarTitleDisplayMode(.inline)
                .padding(.horizontal, 20)
                .padding(.bottom, 24)
        }
        .preferredColorScheme(.dark)
        // Lock the welcome / onboarding flow to portrait; release it when the
        // flow ends (RootView swaps to ContentView, dismissing this view).
        .onAppear {
            AppOrientation.lockPortrait = true
            AppOrientation.apply()
        }
        .onDisappear {
            AppOrientation.lockPortrait = false
            AppOrientation.apply()
        }
    }

    private var navigationTitle: String {
        switch phase {
        case .welcome:                  return Loc.t("Welcome")
        case .restore:                  return Loc.t("Restore")
        case .restoreEncryptedBackup:   return Loc.t("Restore backup")
        case .reveal:                   return Loc.t("Recovery phrase")
        case .verify:                   return Loc.t("Verify phrase")
        case .passphraseEntry:          return Loc.t("Set password")
        case .encryptedBackup:          return Loc.t("Encrypted backup")
        case .provisioning:             return Loc.t("Setting up")
        case .passportScan:             return Loc.t("Scan passport")
        case .recommendWallet:          return Loc.t("First wallet")
        }
    }

    // MARK: -- phase routing

    @ViewBuilder
    private var content: some View {
        switch phase {
        case .welcome:                welcomeView
        case .restore:                RecoveryView(onCancel: { phase = .welcome })
        case .restoreEncryptedBackup: RecoveryView(onCancel: { phase = .welcome }, initialMode: .file)
        case .reveal:                 revealView
        case .verify:                 verifyView
        case .passphraseEntry:        passphraseEntryView
        case .encryptedBackup:        encryptedBackupView
        case .provisioning:           provisioningView
        case .passportScan:           passportScanView
        case .recommendWallet:        recommendWalletView
        }
    }

    // MARK: -- welcome

    private var welcomeView: some View {
        // GeometryReader + minHeight keeps the Spacers centring the content
        // when there's room (portrait), but lets it scroll instead of
        // clipping when the viewport is short (landscape).
        GeometryReader { geo in
            ScrollView {
                VStack(spacing: 24) {
                    Spacer(minLength: 0)
                    VStack(spacing: 10) {
                        Image("MaknoonLogo")
                            .resizable()
                            .scaledToFit()
                            .frame(width: 120, height: 120)
                            .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                            .shadow(color: .black.opacity(0.30), radius: 12, y: 6)
                        Text("Maknoon").font(.title.bold())
                        VStack(spacing: 4) {
                            Text("Own your Identity, Assets, and Privacy")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                            Text("Your data lives on this phone. No account, no tracking.")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                        .multilineTextAlignment(.center)
                    }
                    VStack(alignment: .leading, spacing: 12) {
                        bullet("Verify and carry your passport as a digital identity")
                        bullet("Hold assets in a secure hardware wallet")
                        bullet("Share only what you choose, with people you trust")
                    }
                    .padding(.horizontal, 8)
                    Spacer(minLength: 0)
                    VStack(spacing: 10) {
                        Button(action: { startNewIdentity() }) {
                            Text("Create new").frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)

                        Button(action: { phase = .restoreEncryptedBackup }) {
                            Text("Restore encrypted backup").frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                    }
                    if let errorMessage {
                        Text(errorMessage).font(.callout).foregroundStyle(.red)
                    }
                }
                .frame(minHeight: geo.size.height)
            }
        }
    }

    private func bullet(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "checkmark.seal.fill")
                .foregroundStyle(.purple)
                .font(.callout)
            Text(text).font(.callout).foregroundStyle(.primary)
        }
    }

    // MARK: -- reveal

    private var revealView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 6) {
                    // Emphasis is weight and colour, not capitals: Hebrew, Arabic,
                    // Persian, Sorani, Urdu and every Indic script are caseless, so
                    // an ALL-CAPS warning simply vanishes in a third of the release.
                    Label("Store this offline", systemImage: "exclamationmark.shield")
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(.orange)
                    Text("The only safe place for these 24 words without encryption is paper or stamped metal, stored offline, in a locked safe. Never type them into any computer or phone. Never take a photo or screenshot. Anyone with this recovery phrase and your password can recreate your identity.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(12)
                .background(Color.orange.opacity(0.10))
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

                wordGrid(words: pendingWords, masked: !revealed)
                    .onTapGesture {
                        withAnimation(.snappy(duration: 0.2)) { revealed.toggle() }
                    }

                if !revealed {
                    Text("Tap the grid to reveal. Tap again to hide before walking away or screen-sharing.")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                } else {
                    Text("Hide before screen-sharing or putting the phone down.")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }

                Divider().padding(.vertical, 4)

                Toggle(isOn: $confirmedOffline) {
                    // Impersonal on purpose. A first-person consent sentence forces a
                    // grammatical gender in Hebrew, Arabic, Urdu, Persian, Sorani,
                    // Hindi and the Romance languages, and this is the seed-loss
                    // checkbox: it shipped masculine in two locales before this.
                    Text("This is written on paper or metal and stored offline. Losing it means losing access.")
                        .font(.callout)
                }
                .toggleStyle(.switch)
                .tint(.purple)

                Button(action: { phase = .verify }) {
                    Text("Continue to verification").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .disabled(!confirmedOffline)

                Button(action: { skipRecoveryStorage() }) {
                    Text("Skip for now, remind me in 7 days").frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)

                if let errorMessage {
                    Text(errorMessage).font(.callout).foregroundStyle(.red)
                }
            }
        }
    }

    private func wordGrid(words: [String], masked: Bool) -> some View {
        let columns = [
            GridItem(.flexible(), alignment: .leading),
            GridItem(.flexible(), alignment: .leading),
        ]
        return LazyVGrid(columns: columns, spacing: 8) {
            ForEach(Array(words.enumerated()), id: \.offset) { idx, word in
                HStack(spacing: 6) {
                    Text("\(idx + 1).")
                        .font(.caption2.monospaced())
                        .foregroundStyle(.tertiary)
                        .frame(width: 22, alignment: .trailing)
                    Text(masked ? "•••••" : word)
                        .font(.callout.monospaced())
                        .foregroundStyle(masked ? .tertiary : .primary)
                }
                .padding(.vertical, 6)
                .padding(.horizontal, 10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(masked ? Color(white: 0.15) : Color.purple.opacity(0.12))
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
        }
    }

    // MARK: -- verify

    private var verifyView: some View {
        VerifyPhraseView(
            words: pendingWords,
            allowSkip: false,
            onVerified: {
                try? BackupState.markVerified()
                phase = .passphraseEntry
            },
            onSkipped: {
                // Skip is not allowed from verify, but VerifyPhraseView
                // still calls this on its (hidden) Skip path.
                phase = .passphraseEntry
            },
            onReReveal: { phase = .reveal }
        )
    }

    // MARK: -- passphrase

    private var passphraseEntryView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("Set a password")
                    .font(.title3.weight(.semibold))

                Text("A username is not required because all your data is owned on your phone. A password is used to encrypt the backup of your identity and any local assets.")
                    .font(.callout)
                    .foregroundStyle(.secondary)

                VStack(alignment: .leading, spacing: 6) {
                    Text("Password").font(.caption).foregroundStyle(.secondary)
                    RevealableSecureField(text: $passphrase)
                }

                VStack(alignment: .leading, spacing: 6) {
                    Text("Confirm password").font(.caption).foregroundStyle(.secondary)
                    RevealableSecureField(text: $passphraseConfirm)
                }

                if !passphrase.isEmpty,
                   passphraseConfirm.isEmpty == false,
                   passphrase != passphraseConfirm {
                    Text("Passwords do not match")
                        .font(.caption)
                        .foregroundStyle(.red)
                }

                // Hidden unless the password actually contains something we
                // cannot carry through PBKDF2 identically to a spec-conformant
                // wallet, so almost nobody ever sees it. See PassphraseCharset.
                if let problem = PassphraseCharset.rejectionMessage(for: passphrase) {
                    Label {
                        Text(problem)
                    } icon: {
                        Image(systemName: "exclamationmark.triangle.fill")
                    }
                    .font(.caption)
                    .foregroundStyle(.red)
                    .padding(10)
                    .background(Color.red.opacity(0.10))
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                }

                VStack(alignment: .leading, spacing: 6) {
                    Label("Save it to a password manager now", systemImage: "key.horizontal")
                        .font(.callout.weight(.semibold))
                    Text("This is the last time the password will be shown. Add it to a vetted password manager before you continue.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(12)
                .background(Color.orange.opacity(0.12))
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

                Button(action: { Task { await buildSandwich() } }) {
                    Text("Continue").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .disabled(
                    passphrase.isEmpty
                    || passphrase != passphraseConfirm
                    // Refuse to CREATE a passphrase we cannot reproduce
                    // byte-for-byte in a spec-conformant wallet. Restore paths
                    // deliberately only warn: see PassphraseCharset.
                    || !PassphraseCharset.isAcceptable(passphrase)
                )

                if let errorMessage {
                    Text(errorMessage).font(.callout).foregroundStyle(.red)
                }
            }
        }
    }

    // MARK: -- encrypted backup

    private var encryptedBackupView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Label("Encrypted backup", systemImage: "lock.doc")
                    .font(.title3.weight(.semibold))

                Text("Maknoon will store an encrypted backup in any location you prefer using your password. Without the password, the encrypted backup is useless and nobody can unlock it.")
                    .font(.callout)
                    .foregroundStyle(.secondary)

                if let errorMessage {
                    Text(errorMessage).font(.callout).foregroundStyle(.red)
                }

                Button(action: { Task { await prepareBackupFile() } }) {
                    HStack {
                        if backupWorking { ProgressView().tint(.white) }
                        Text(backupWorking ? "Preparing…" : "Save encrypted backup…").frame(maxWidth: .infinity)
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(backupWorking)

                Button(action: { beginPostIdentitySteps() }) {
                    Text("Skip, not recommended").frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .disabled(backupWorking)

                Text("Without a backup, losing this phone means losing your identity and any software wallet keys. You can still create one later in Settings.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .fileExporter(
            isPresented: $showBackupExporter,
            document: pendingBackupDocument,
            contentType: .json,
            defaultFilename: EncryptedBackup.defaultFilename()
        ) { result in
            pendingBackupDocument = nil
            switch result {
            case .success:
                beginPostIdentitySteps()
            case .failure(let err):
                errorMessage = String(format: Loc.t("Save was canceled: %@"), "\(err.localizedDescription)")
            }
        }
    }

    private func bulletRow(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "circle.fill").font(.system(size: 6)).padding(.top, 6)
                .foregroundStyle(.secondary)
            Text(text).font(.callout)
        }
    }

    @MainActor
    private func prepareBackupFile() async {
        errorMessage = nil
        backupWorking = true
        defer { backupWorking = false }
        do {
            let entropy = try BIP39.seedFromMnemonic(pendingWords)
            // Bundle the current settings so a restore brings RPC
            // overrides + known issuers + registered devices back
            // alongside the master entropy.
            let snapshot = SettingsBackup.capture(from: store)
            let lightning = store.lightningAccountStore.exportForEncryptedBackup()
            let blob = try EncryptedBackup.encrypt(
                entropy: entropy,
                passphrase: passphrase,
                settings: snapshot,
                lightningAccounts: lightning.isEmpty ? nil : lightning
            )
            pendingBackupDocument = MaknoonBackupDocument(blob: blob)
            showBackupExporter = true
        } catch {
            errorMessage = String(format: Loc.t("Encrypted backup failed: %@"), "\(error.localizedDescription)")
        }
    }

    // MARK: -- provisioning + done

    private var provisioningView: some View {
        VStack(spacing: 18) {
            Spacer()
            ProgressView().scaleEffect(1.3)
            Text("Provisioning your Secure Enclave…")
                .font(.callout)
                .foregroundStyle(.secondary)
            if let errorMessage {
                Text(errorMessage).font(.callout).foregroundStyle(.red).padding(.top, 18)
            }
            Spacer()
        }
    }

    // MARK: -- actions

    /// Create-a-new-identity entry. Generates 32 bytes of entropy
    /// (no Keychain write yet), derives the 24-word mnemonic, and
    /// advances straight to the passphrase screen. The seed phrase is
    /// no longer shown or verified during onboarding (it stays
    /// viewable later in Settings, Local Key); the mandatory encrypted
    /// backup is the primary recovery path. The actual sandwich (and
    /// its Keychain writes) is built once the user has set a passphrase.
    private func startNewIdentity() {
        errorMessage = nil
        do {
            var entropyBytes = [UInt8](repeating: 0, count: 32)
            let status = SecRandomCopyBytes(kSecRandomDefault, 32, &entropyBytes)
            guard status == errSecSuccess else {
                throw NSError(domain: "Maknoon", code: Int(status),
                              userInfo: [NSLocalizedDescriptionKey: Loc.t("Could not generate entropy")])
            }
            pendingEntropy = Data(entropyBytes)
            pendingWords = BIP39.mnemonicFromSeed(Data(entropyBytes))
            phase = .passphraseEntry
        } catch {
            errorMessage = String(format: Loc.t("Could not generate a new identity: %@"), "\(error.localizedDescription)")
        }
    }

    /// "Skip, remind me in 7 days" on the reveal screen. Per the
    /// spec we assume the user has NOT actually stored the phrase
    /// and mark the verification state accordingly. The 7-day
    /// reminder banner picks this up.
    private func skipRecoveryStorage() {
        try? BackupState.markReminded()
        // confirmedOffline stays false so future passes through this
        // screen still show the toggle. Proceed to the passphrase
        // step because the passphrase is mandatory and independent
        // of whether the user wrote down the phrase.
        phase = .passphraseEntry
    }

    /// Build the sandwich now that entropy + passphrase are both set,
    /// and advance to the encrypted-backup step.
    @MainActor
    private func buildSandwich() async {
        guard let entropy = pendingEntropy else {
            errorMessage = Loc.t("Internal error: no pending entropy")
            phase = .welcome
            return
        }
        phase = .provisioning
        errorMessage = nil
        do {
            let sandwich = try IdentitySandwich.restoreFromEntropy(entropy, passphrase: passphrase)
            pendingSandwich = sandwich
            phase = .encryptedBackup
        } catch {
            errorMessage = String(format: Loc.t("Could not provision identity: %@"), "\(error.localizedDescription)")
            phase = .passphraseEntry
        }
    }

    // MARK: -- post-identity: passport scan

    private var passportScanView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Label("Hold your passport to the phone", systemImage: "person.text.rectangle")
                    .font(.title3.weight(.semibold))
                Text("Maknoon reads your passport's chip on this phone and creates a digital identity that you control.")
                    .font(.callout)
                    .foregroundStyle(.secondary)

                Button(action: { showOnboardingPassport = true }) {
                    Label("Add Passport", systemImage: "wave.3.right")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)

                Button(action: { phase = .recommendWallet }) {
                    Text("Skip for now").frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)

                VStack(alignment: .leading, spacing: 6) {
                    bulletRow(Loc.t("Read here: your passport chip is read on this phone."))
                    bulletRow(Loc.t("Stays here: the photo and chip data never leave this phone."))
                    bulletRow(Loc.t("Sent only if you choose: nothing is shared unless you ask for a verified credential later."))
                    bulletRow(Loc.t("The credential is signed by your key and can be checked by another Maknoon user offline, with no server."))
                }
            }
        }
        .sheet(isPresented: $showOnboardingPassport) {
            TapIDDocumentSheet(onFinish: { _ in
                showOnboardingPassport = false
                phase = .recommendWallet
            }, skipKindPicker: true).environment(store)
        }
    }

    // MARK: -- post-identity: first wallet (Bitcoin-first)

    private var recommendWalletView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Label("Create your first wallet", systemImage: "creditcard")
                    .font(.title3.weight(.semibold))
                Text("Maknoon supports many digital asset networks. For holding value, we only recommend Bitcoin: it is the only cryptocurrency we trust as a long-term store of value. The safest option is a hardware wallet, but a software Bitcoin wallet is convenient for small amounts.")
                    .font(.callout)
                    .foregroundStyle(.secondary)

                Button(action: { showHardwarePicker = true }) {
                    Label("Add a hardware wallet", systemImage: "externaldrive.badge.plus")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)

                Button(action: {
                    store.bitcoinWalletStore.seedDefaultIfNeeded()
                    completeOnboarding()
                }) {
                    Label("Create Bitcoin software wallet", systemImage: "bitcoinsign.circle.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)

                Button(action: { completeOnboarding() }) {
                    Text("Skip for now").frame(maxWidth: .infinity)
                }

                Text("Use applications with your identity and assets in your wallets together.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .sheet(isPresented: $showHardwarePicker) {
            NavigationStack {
                AddHardwareDeviceFlow(
                    kinds: DeviceKind.walletCapableRegistrableCases,
                    autoDiscoverBitcoin: true,
                    onFinished: { registered in
                        showHardwarePicker = false
                        if registered { completeOnboarding() }
                    }
                )
                .environment(store)
                .navigationTitle("Add a hardware wallet")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Cancel") { showHardwarePicker = false }
                    }
                }
            }
        }
    }

    /// Adopt the freshly-built sandwich and move into the post-identity steps
    /// (passport scan, first wallet). The launch router stays on
    /// OnboardingView because `isCompletingOnboarding` is set, so these steps
    /// run with a live `store.sandwich`.
    private func beginPostIdentitySteps() {
        guard let s = pendingSandwich else {
            errorMessage = Loc.t("Internal error: no pending sandwich")
            phase = .welcome
            return
        }
        store.isCompletingOnboarding = true
        store.adopt(s)
        phase = .passportScan
    }

    /// Finish onboarding: clear the post-identity flag (so the launch router
    /// swaps to the main app) and wipe transient onboarding state.
    private func completeOnboarding() {
        store.isCompletingOnboarding = false
        pendingSandwich = nil
        pendingEntropy = nil
        pendingWords = []
        passphrase = ""
        passphraseConfirm = ""
        confirmedOffline = false
    }
}
