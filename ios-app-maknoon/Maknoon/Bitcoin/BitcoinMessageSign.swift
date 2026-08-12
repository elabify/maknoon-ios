// Sign-message and verify-message sheets, modelled on Sparrow's Tools
// menu. Implements the legacy "Bitcoin Signed Message" format (BIP-137,
// the one Bitcoin Core's signmessage / verifymessage and Electrum
// produce): the magic-prefixed double-SHA256 digest is signed with
// secp256k1 recoverable ECDSA and base64-encoded (header byte 31..34 for
// a compressed-key P2PKH). The signature binds to the signing key's
// legacy P2PKH address on the active network; verification recovers the
// public key and checks it against that address.
//
// Hand-rolled over Trust Wallet Core's secp256k1 primitives (sign +
// PublicKey.recover) rather than TWC's BitcoinMessageSigner, which only
// accepts mainnet addresses. Doing it directly makes signing work on
// EVERY network (mainnet, testnet3, signet) and matches what the Ledger
// and Trezor message-signing flows produce. Signing needs the private
// key (software wallets); verification is keyless and works for any
// legacy P2PKH address + message + base64 signature from any source.

import SwiftUI
import UIKit
import WalletCore

enum BitcoinMessageSigningError: LocalizedError {
    case identityRequired
    case hardwareUnsupported
    case noWallet
    case keyDerivationFailed
    case signingFailed

    var errorDescription: String? {
        switch self {
        case .identityRequired:
            return Loc.t("Unlock Maknoon first; signing needs your wallet's private key.")
        case .hardwareUnsupported:
            return Loc.t("Message signing is available for software wallets only. This wallet is hardware-backed; its key never leaves the device.")
        case .noWallet:
            return Loc.t("No active Bitcoin wallet. Pick one in the Bitcoin tab first.")
        case .keyDerivationFailed:
            return Loc.t("Couldn't derive the signing key for this wallet.")
        case .signingFailed:
            return Loc.t("The signer did not produce a signature.")
        }
    }
}

/// Legacy "Bitcoin Signed Message" signing + verification via Trust
/// Wallet Core. Stateless; both entry points are pure functions of
/// their inputs (plus, for signing, a biometric-gated seed read).
enum BitcoinMessageSigning {
    /// Sign `message` with the key at `derivationPath` (a full BIP32 path,
    /// e.g. "m/84'/0'/0'/0/0"), in the Electrum "Bitcoin Signed Message"
    /// format for `scriptType` on `network`. The signature binds to that
    /// key's address of the given type (native segwit by default), which is
    /// what `verify` checks against.
    ///
    /// The crypto runs in the shared Rust core (rust-bitcoin), so iOS,
    /// Android, and the Ledger/Trezor flows stay byte-identical and
    /// interoperate with Electrum / Bitcoin Core.
    static func sign(
        message: String,
        derivationPath: String,
        scriptType: BIP32Path.BitcoinScriptType,
        network: BitcoinNetwork,
        sandwich: IdentitySandwich,
        biometricReason: String
    ) throws -> (address: String, signature: String) {
        let material = try sandwich.recoveryMaterial(localizedReason: biometricReason)
        return try sign(
            message: message,
            derivationPath: derivationPath,
            scriptType: scriptType,
            network: network,
            mnemonic: material.words.joined(separator: " "),
            passphrase: material.hasPassphrase ? material.passphrase : ""
        )
    }

    /// Pure form: derive the key from a mnemonic + passphrase and sign via
    /// the shared core. No biometric read; exercised by the round-trip tests.
    static func sign(
        message: String,
        derivationPath: String,
        scriptType: BIP32Path.BitcoinScriptType,
        network: BitcoinNetwork,
        mnemonic: String,
        passphrase: String
    ) throws -> (address: String, signature: String) {
        guard let hd = HDWallet(mnemonic: mnemonic, passphrase: passphrase) else {
            throw BitcoinMessageSigningError.keyDerivationFailed
        }
        let key = hd.getKey(coin: .bitcoin, derivationPath: derivationPath)
        let signed = try btcSignMessage(
            secretKey: key.data,
            message: message,
            scriptType: scriptType.coreScriptType,
            networkKind: network.coreNetwork
        )
        return (signed.address, signed.signature)
    }

    /// Verify an Electrum "Bitcoin Signed Message" signature (legacy or
    /// segwit). Keyless: works for any address + message + base64 signature.
    static func verify(address: String, message: String, signature: String) -> Bool {
        btcVerifyMessage(address: address, message: message, signature: signature)
    }
}

private extension BIP32Path.BitcoinScriptType {
    var coreScriptType: BtcMsgScriptType {
        switch self {
        case .legacy:       return .legacy
        case .nestedSegwit: return .nestedSegwit
        case .nativeSegwit: return .nativeSegwit
        }
    }
}

private extension BitcoinNetwork {
    var coreNetwork: BtcMsgNetwork {
        switch self {
        case .mainnet:  return .mainnet
        case .testnet3: return .testnet
        case .signet:   return .signet
        }
    }
}

struct BitcoinSignMessageSheet: View {
    let activeWallet: BitcoinWalletDescriptor?
    /// A specific address to sign with (from a long-press in the Addresses
    /// screen). When nil, signs with the wallet's first receive address.
    var target: AddressTarget? = nil
    @Environment(HolderStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    /// Identifies a specific derived address (keychain + index) to sign with.
    struct AddressTarget: Equatable {
        let chain: UInt32   // 0 = receive (external), 1 = change (internal)
        let index: UInt32
        let address: String
    }

    @State private var message: String = ""
    @State private var signedAddress: String?
    @State private var signature: String?
    @State private var errorText: String?
    @State private var signing = false
    @State private var copiedField: String?
    /// Host-typed passphrase for a hidden hardware wallet (never stored).
    @State private var hostPassphrase: String = ""

    /// Account index for the derivation path: the software account, or 0 for
    /// a hardware wallet (whose kind doesn't carry an account index).
    private var accountIndex: UInt32 {
        if case .software(let a) = activeWallet?.kind { return a }
        return 0
    }

    private var isHardware: Bool {
        guard let w = activeWallet, case .hardware = w.kind else { return false }
        return true
    }

    /// A host-typed hidden (passphrase) wallet needs the passphrase entered
    /// up front so the device opens the matching session to sign.
    private var needsPassphrase: Bool {
        activeWallet?.hidden?.needsHostPassphrase == true
    }

    /// Account-level path: the wallet's custom path if set, else the standard
    /// BIP84 account path. Its purpose selects the script type.
    private var accountPath: String? {
        guard let w = activeWallet else { return nil }
        return w.derivationPath ?? BIP32Path.standardBitcoin(account: accountIndex, coinType: w.network.coinType)
    }

    private var scriptType: BIP32Path.BitcoinScriptType {
        guard let p = accountPath else { return .nativeSegwit }
        return BIP32Path.bitcoinScriptType(forPath: p) ?? .nativeSegwit
    }

    /// Full derivation path of the address being signed: the target row's
    /// (keychain, index) if long-pressed, else the first receive key (0/0).
    private var fullPath: String? {
        guard let p = accountPath else { return nil }
        return "\(p)/\(target?.chain ?? 0)/\(target?.index ?? 0)"
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    walletSummary
                } header: {
                    Text("Wallet")
                } footer: {
                    Text(target == nil
                         ? "Signs with the wallet's first receive address using the standard \"Bitcoin Signed Message\" format (Electrum-compatible). The signature is bound to that address, which is what a verifier checks against."
                         : "Signs with the selected address using the standard \"Bitcoin Signed Message\" format (Electrum-compatible). The signature is bound to this address.")
                        .font(.caption)
                }

                Section {
                    TextField("Message", text: $message, axis: .vertical)
                        .lineLimit(3...10)
                } header: {
                    Text("Message")
                }

                if needsPassphrase {
                    Section {
                        RevealableSecureField(placeholder: "Hidden wallet passphrase", text: $hostPassphrase)
                    } footer: {
                        Text("This wallet is a hidden (passphrase) wallet. Enter its passphrase to sign; it is never stored.")
                            .font(.caption)
                    }
                }

                Section {
                    Button {
                        Task { await sign() }
                    } label: {
                        HStack {
                            if signing { ProgressView().controlSize(.small) }
                            Text(signing ? (isHardware ? "Confirm on your device…" : "Signing…")
                                         : (isHardware ? "Sign on device" : "Sign message"))
                        }
                    }
                    .disabled(signing || activeWallet == nil || message.isEmpty || (needsPassphrase && hostPassphrase.isEmpty))
                    if isHardware {
                        Text("You'll confirm the message on the device screen.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    if let errorText {
                        Text(errorText).foregroundStyle(.red).font(.callout)
                    }
                    if let signature, let signedAddress {
                        VStack(alignment: .leading, spacing: 8) {
                            labeledCopyable(Loc.t("Address"), signedAddress)
                            labeledCopyable(Loc.t("Signature"), signature)
                        }
                    }
                }
            }
            .navigationTitle("Sign message")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Close") { dismiss() }
                }
            }
        }
    }

    @ViewBuilder
    private var walletSummary: some View {
        if let w = activeWallet {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(w.label).font(.callout.weight(.semibold))
                    Spacer()
                    Text(w.network.displayName).font(.caption).foregroundStyle(.secondary)
                }
                if let target {
                    Text(target.address)
                        .font(.system(.caption2, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
        } else {
            Text("No active wallet. Pick one in the Bitcoin tab first.").foregroundStyle(.red)
        }
    }

    @ViewBuilder
    private func labeledCopyable(_ label: String, _ value: String) -> some View {
        let isCopied = copiedField == label
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            Text(value)
                .font(.system(.caption, design: .monospaced))
                .padding(6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(isCopied ? Color.green.opacity(0.18) : Color.secondary.opacity(0.08))
                )
                .animation(.easeOut(duration: 0.2), value: isCopied)
            Button {
                UIPasteboard.general.string = value
                copiedField = label
                Task {
                    try? await Task.sleep(nanoseconds: 1_400_000_000)
                    if copiedField == label { copiedField = nil }
                }
            } label: {
                Label(isCopied ? "Copied" : "Copy", systemImage: isCopied ? "checkmark" : "doc.on.doc")
            }
            // Independent tap target: without an explicit style, multiple
            // buttons in one Form row all fire the last button's action.
            .buttonStyle(.borderless)
            .font(.caption)
            .foregroundStyle(isCopied ? Color.green : Color.accentColor)
        }
    }

    @MainActor
    private func sign() async {
        signing = true
        errorText = nil
        signature = nil
        signedAddress = nil
        defer { signing = false }
        do {
            guard let w = activeWallet, let path = fullPath else {
                throw BitcoinMessageSigningError.noWallet
            }
            switch w.kind {
            case .software:
                guard let sandwich = store.sandwich else {
                    throw BitcoinMessageSigningError.identityRequired
                }
                // Require a fresh biometric / passcode before signing (ADR-0045
                // Authorization invariant); refreshes the cache so the sign call
                // below does not prompt again.
                _ = try await sandwich.recoveryMaterialFresh(
                    localizedReason: Loc.t("Sign a message with your Bitcoin wallet")
                )
                let result = try BitcoinMessageSigning.sign(
                    message: message,
                    derivationPath: path,
                    scriptType: scriptType,
                    network: w.network,
                    sandwich: sandwich,
                    biometricReason: Loc.t("Sign a message with your Bitcoin wallet")
                )
                signedAddress = result.address
                signature = result.signature
            case .hardware(let deviceId, _, _):
                guard let device = store.devices.find(id: deviceId) else {
                    throw BitcoinMessageSigningError.noWallet
                }
                let result = try await BitcoinSigningHelpers.signMessageOverBLE(
                    device: device,
                    path: path,
                    message: Data(message.utf8),
                    network: w.network,
                    hidden: w.hidden,
                    hostEntered: hostPassphrase
                )
                signedAddress = result.address
                signature = result.signature
            }
        } catch {
            errorText = (error as? LocalizedError)?.errorDescription ?? "\(error)"
        }
    }
}

struct BitcoinVerifyMessageSheet: View {
    @Environment(\.dismiss) private var dismiss

    @State private var address: String = ""
    @State private var message: String = ""
    @State private var signature: String = ""
    @State private var result: VerifyResult?
    @State private var verifying = false

    enum VerifyResult: Equatable {
        case valid
        case invalid
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Address", text: $address, axis: .vertical)
                        .font(.system(.callout, design: .monospaced))
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .lineLimit(2...4)
                    TextField("Message", text: $message, axis: .vertical)
                        .lineLimit(3...10)
                    TextField("Signature", text: $signature, axis: .vertical)
                        .font(.system(.callout, design: .monospaced))
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .lineLimit(2...4)
                } header: {
                    Text("Verify")
                } footer: {
                    Text("Checks that a signature was produced by the owner of an address. Paste the address, message, and signature.")
                        .font(.caption)
                }

                Section {
                    Button {
                        Task { await verify() }
                    } label: {
                        HStack {
                            if verifying { ProgressView().controlSize(.small) }
                            Text(verifying ? "Verifying…" : "Verify signature")
                        }
                    }
                    .disabled(verifying || address.isEmpty || message.isEmpty || signature.isEmpty)
                    if let r = result {
                        switch r {
                        case .valid:
                            Label("Signature valid", systemImage: "checkmark.seal.fill")
                                .foregroundStyle(.green)
                        case .invalid:
                            Label("Signature does not match this address and message", systemImage: "xmark.seal.fill")
                                .foregroundStyle(.red)
                        }
                    }
                }
            }
            .navigationTitle("Verify message")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Close") { dismiss() }
                }
            }
        }
    }

    @MainActor
    private func verify() async {
        verifying = true
        result = nil
        defer { verifying = false }
        let ok = BitcoinMessageSigning.verify(
            address: address.trimmingCharacters(in: .whitespacesAndNewlines),
            message: message,
            signature: signature.trimmingCharacters(in: .whitespacesAndNewlines)
        )
        result = ok ? .valid : .invalid
    }
}
