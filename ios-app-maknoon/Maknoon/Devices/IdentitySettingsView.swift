// Settings > Identity. Picks which registered device (if any) is
// the active second factor on the Identity Sandwich. Devices that
// haven't been registered yet, or that don't support the .identity
// capability, are not shown.

import SwiftUI

struct IdentitySettingsView: View {
    @Environment(HolderStore.self) private var store

    @State private var newIssuerDraft: String = ""
    /// Live health per known-issuer host. Drives the status indicator; the green
    /// shield only shows when the issuer is reachable over valid TLS and returns
    /// a well-formed /v1/issuer/info document.
    @State private var health: [String: IssuerHealth] = [:]

    // Cached CSCA trust-list state (for the Passport trust list section).
    @State private var cscaVersion: String?
    @State private var cscaCount: Int?
    @State private var cscaRefreshedAt: Date?
    @State private var cscaUpdating = false

    /// Advanced disclosure state (0.6.1 friendliness pass): the technical
    /// controls a normal user rarely touches are collapsed by default.
    @State private var showAdvanced = false
    /// Opt-in to show testnet anchor badges on credential cards (off by default).
    @AppStorage("maknoon.showTestnetAnchors") private var showTestnetAnchors = false

    var body: some View {
        Form {
            biometricSection
            advancedToggleSection
            if showAdvanced {
                showTestnetAnchorsSection
                registeredSection
                knownIssuersSection
                cscaSection
                relaySection
            }
        }
        .navigationTitle("Identity")
        .navigationBarTitleDisplayMode(.inline)
        // Re-check on appear and whenever the host list changes (add/remove);
        // pull-to-refresh forces a re-check.
        .task(id: store.knownIssuers.hosts) { await refreshAll() }
        .task { await loadCscaState() }
        .refreshable { await refreshAll() }
    }

    /// Allow-list of credential issuers. The Receive flow consults
    /// this at fetch time; unknown issuers trigger a one-time-trust
    /// prompt instead of silently issuing.
    private var knownIssuersSection: some View {
        Section {
            ForEach(store.knownIssuers.hosts, id: \.self) { host in
                HStack(alignment: .top, spacing: 8) {
                    statusIcon(health[host])
                        .frame(width: 18, alignment: .center)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(host)
                            .font(.callout.monospaced())
                        if let sub = statusSubtitle(health[host]) {
                            Text(sub)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                    }
                    Spacer()
                }
                .swipeActions(edge: .trailing) {
                    Button(role: .destructive) {
                        store.knownIssuers.remove(host)
                        health[host] = nil
                    } label: {
                        Label("Remove", systemImage: "trash")
                    }
                }
            }
            HStack {
                TextField("issuer.example.com", text: $newIssuerDraft)
                    .keyboardType(.URL)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .font(.callout.monospaced())
                Button {
                    let raw = newIssuerDraft
                    newIssuerDraft = ""
                    store.knownIssuers.add(raw)
                } label: {
                    Image(systemName: "plus.circle.fill")
                }
                .disabled(newIssuerDraft.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        } header: {
            Text("Known issuers")
        }
    }

    // MARK: -- passport trust list (CSCA)

    private var cscaSection: some View {
        Section {
            HStack {
                Text("Trust list")
                Spacer()
                Text(cscaCount.map { "\($0) certificates" } ?? "Not downloaded")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            if let v = cscaVersion {
                HStack {
                    Text("Version").font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Text(v).font(.system(.caption, design: .monospaced)).foregroundStyle(.secondary)
                }
            }
            if let d = cscaRefreshedAt {
                HStack {
                    Text("Updated").font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Text(d, style: .relative).font(.caption).foregroundStyle(.secondary)
                }
            }
            Button {
                Task { await updateCsca() }
            } label: {
                HStack(spacing: 8) {
                    if cscaUpdating {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: "arrow.down.circle")
                    }
                    Text(cscaUpdating ? "Updating…" : "Update now").fontWeight(.medium)
                }
            }
            .disabled(cscaUpdating || store.knownIssuers.hosts.isEmpty)
        } header: {
            Text("Passport trust list (CSCA)")
        }
    }

    private func loadCscaState() async {
        cscaVersion = await CSCATrustStore.shared.version
        cscaCount = await CSCATrustStore.shared.certCount
        cscaRefreshedAt = await CSCATrustStore.shared.lastRefreshedAt
    }

    private func updateCsca() async {
        guard let host = store.knownIssuers.hosts.first,
              let base = store.knownIssuers.outboundBaseURL(forEntry: host) else { return }
        cscaUpdating = true
        defer { cscaUpdating = false }
        _ = await CSCATrustStore.shared.refresh(from: base, force: true)
        await loadCscaState()
    }

    // MARK: -- known-issuer health

    /// Re-check every known issuer concurrently. A host is healthy only when
    /// GET {host}/v1/issuer/info succeeds over valid TLS with a well-formed body.
    @MainActor
    private func refreshAll() async {
        let hosts = store.knownIssuers.hosts
        await withTaskGroup(of: (String, IssuerHealth).self) { group in
            for host in hosts {
                guard let base = store.knownIssuers.outboundBaseURL(forEntry: host) else {
                    health[host] = .invalid("bad host")
                    continue
                }
                health[host] = .checking
                group.addTask { (host, await IssuerHealthCheck.check(baseURL: base)) }
            }
            for await (host, status) in group {
                health[host] = status
            }
        }
    }

    @ViewBuilder
    private func statusIcon(_ status: IssuerHealth?) -> some View {
        switch status ?? .checking {
        case .checking:
            ProgressView().controlSize(.small)
        case .healthy:
            Image(systemName: "checkmark.shield.fill").foregroundStyle(.green)
        case .unreachable:
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
        case .invalid:
            Image(systemName: "xmark.shield.fill").foregroundStyle(.red)
        }
    }

    private func statusSubtitle(_ status: IssuerHealth?) -> String? {
        guard let status else { return nil }
        switch status {
        case .checking: return Loc.t("Checking…")
        case .healthy(let did): return String(format: Loc.t("Verified · %@"), did)
        case .unreachable(let reason): return String(format: Loc.t("Unreachable · %@"), "\(reason)")
        case .invalid(let reason): return String(format: Loc.t("Not a valid issuer · %@"), "\(reason)")
        }
    }

    // MARK: -- always-on biometric / passcode

    // Tap-to-expand "Advanced" row: reveals the technical sections below.
    private var advancedToggleSection: some View {
        Section {
            Button {
                withAnimation { showAdvanced.toggle() }
            } label: {
                HStack {
                    Text("Advanced").foregroundStyle(.primary)
                    Spacer()
                    Image(systemName: showAdvanced ? "chevron.down" : "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private var showTestnetAnchorsSection: some View {
        Section {
            Toggle("Show testnet anchors", isOn: $showTestnetAnchors)
        } footer: {
            Text("Show on-chain anchor badges for Testnet chains (Sepolia, Base Sepolia) on credential cards. Off by default; the credential itself always shows.")
                .font(.caption)
        }
    }

    private var biometricSection: some View {
        Section {
            HStack {
                Image(systemName: "cpu.fill").foregroundStyle(.blue)
                VStack(alignment: .leading) {
                    Text("Mobile Phone Signing").font(.callout.weight(.semibold))
                    Text("Authorized by your preferred configured biometric, phone passcode, or optional hardware second factor.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        } header: {
            Text("How you approve on this phone")
        }
    }

    // MARK: -- registered devices that can protect Identity

    private var identityDevices: [RegisteredDevice] {
        store.devices.devicesSupporting(.identity)
    }

    private var registeredSection: some View {
        Section {
            if identityDevices.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("No identity-capable devices registered yet.")
                        .font(.callout.weight(.semibold))
                    Text("Register a YubiKey or a Ledger Nano X from Settings > Devices, then return here to enable it as a second factor.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            } else {
                ForEach(identityDevices) { dev in
                    deviceRow(dev)
                }
            }
        } header: {
            Text("Hardware second factor")
        } footer: {
            Text("Enabling a hardware device adds extra protection for your identity and asset transactions. The device is then required to unlock.")
                .font(.caption)
        }
    }

    @ViewBuilder
    private func deviceRow(_ dev: RegisteredDevice) -> some View {
        let active = dev.promotions.identity != nil
        HStack(spacing: 12) {
            Image(systemName: dev.kind.systemImage)
                .font(.title3)
                .foregroundStyle(active ? .green : .purple)
                .frame(width: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(dev.label).font(.callout.weight(.semibold))
                Text("\(dev.kind.displayName) - \(dev.serialDisplay)")
                    .font(.caption).foregroundStyle(.secondary)
                if active {
                    Label("Enabled", systemImage: "checkmark.shield.fill")
                        .font(.caption2)
                        .foregroundStyle(.green)
                }
            }
            Spacer()
            NavigationLink {
                DeviceDetailView(deviceId: dev.id)
                    .environment(store)
            } label: {
                Text("Configure").font(.caption.weight(.medium))
            }
            .buttonStyle(.bordered)
        }
        .padding(.vertical, 2)
    }

    /// Presentation relay (drop host) override + on/off (#61). The relay carries
    /// a sealed presentation as a one-shot link when sharing over the network.
    private var relaySection: some View {
        @Bindable var settings = store.relaySettings
        return Section {
            Toggle("Use network relay", isOn: $settings.enabled)
            if settings.enabled {
                TextField("Relay host URL", text: $settings.host)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                    .font(.system(.body, design: .monospaced))
                Button("Use default") {
                    settings.host = RelaySettings.defaultHost
                }
            }
        } header: {
            Text("Presentation relay")
        } footer: {
            Text("When on, you can share a verified credential over the internet using a private one-time link. Turn it off to share only by offline QR code.")
                .font(.caption)
        }
    }
}

/// Live health/validity of a known issuer, surfaced in Settings → Identity. A
/// host is only `healthy` (green shield) when its `/v1/issuer/info` is reachable
/// over a valid TLS connection and returns a well-formed Elabify issuer document.
enum IssuerHealth: Equatable, Sendable {
    case checking
    case healthy(did: String)
    case unreachable(String)   // DNS / TLS / connection / timeout
    case invalid(String)       // reachable, but not a valid issuer (non-2xx or bad body)
}

enum IssuerHealthCheck {
    private struct InfoResponse: Decodable { let did: String }

    /// GET {baseURL}/v1/issuer/info with a short timeout. URLError (incl. TLS
    /// failures) → `.unreachable`; non-2xx or undecodable body → `.invalid`.
    static func check(baseURL: URL) async -> IssuerHealth {
        guard let url = URL(string: baseURL.absoluteString + "/v1/issuer/info") else {
            return .invalid("bad URL")
        }
        var req = URLRequest(url: url, timeoutInterval: 8)
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        do {
            let (data, response) = try await URLSession.shared.data(for: req)
            guard let http = response as? HTTPURLResponse else { return .invalid("no response") }
            guard (200..<300).contains(http.statusCode) else { return .invalid("HTTP \(http.statusCode)") }
            guard let info = try? JSONDecoder().decode(InfoResponse.self, from: data),
                  !info.did.isEmpty else {
                return .invalid("not an Elabify issuer")
            }
            return .healthy(did: info.did)
        } catch let err as URLError {
            return .unreachable(err.shortReason)
        } catch {
            return .unreachable(error.localizedDescription)
        }
    }
}

private extension URLError {
    /// Short, human-readable reason for the status subtitle.
    var shortReason: String {
        switch code {
        case .timedOut: return Loc.t("timed out")
        case .cannotConnectToHost: return Loc.t("cannot connect")
        case .cannotFindHost, .dnsLookupFailed: return Loc.t("host not found")
        case .secureConnectionFailed: return Loc.t("TLS handshake failed")
        case .serverCertificateUntrusted, .serverCertificateHasBadDate,
             .serverCertificateHasUnknownRoot, .serverCertificateNotYetValid:
            return Loc.t("untrusted TLS certificate")
        case .appTransportSecurityRequiresSecureConnection: return Loc.t("insecure (HTTP) blocked")
        case .notConnectedToInternet: return Loc.t("no internet")
        default: return localizedDescription
        }
    }
}
