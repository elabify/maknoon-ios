// A long opaque identifier the holder needs to read back, check against
// something, or hand to an issuer: shown elided, copied in full.
//
// Three surfaces need exactly this (the wallet id on Identity, the credential
// id on a passport card, and the holder DID in Settings), and they drifted
// apart when each rolled its own. One component keeps the eliding, the copy
// feedback and the accessibility label identical everywhere.

import SwiftUI

/// Middle-elided form of a bare hex/opaque id: `0x157bf4…8ea8`.
func truncatedID(_ s: String, lead: Int = 8, trail: Int = 4) -> String {
    guard s.count > lead + trail + 1 else { return s }
    return String(s.prefix(lead)) + "…" + String(s.suffix(trail))
}

/// Middle-elided DID that keeps the readable method and role segments and
/// elides only the address, which is the part nobody reads but everyone
/// copies: `did:elabify:key:holder:0xa269…9ddf`.
func truncatedDID(_ s: String) -> String {
    guard let r = s.range(of: ":0x") else { return truncatedID(s, lead: 16, trail: 6) }
    let head = s[..<r.lowerBound]
    let hex = s[s.index(after: r.lowerBound)...]
    guard hex.count > 12 else { return s }
    return "\(head):\(hex.prefix(6))…\(hex.suffix(4))"
}

struct CopyableIDRow: View {
    let title: String
    /// Copied in full, never truncated.
    let value: String
    /// What to show. Defaults to the bare-id eliding.
    var display: String?
    /// Foreground for dark card backgrounds; nil uses the standard hierarchy.
    var tint: Color?

    @State private var copied = false

    var body: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.caption2)
                    .foregroundStyle(tint?.opacity(0.7) ?? Color.secondary)
                Text(display ?? truncatedID(value))
                    .font(.caption.monospaced())
                    .foregroundStyle(tint ?? Color.primary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 6)
            Button {
                UIPasteboard.general.string = value
                copied = true
                Task {
                    try? await Task.sleep(nanoseconds: 1_500_000_000)
                    copied = false
                }
            } label: {
                Image(systemName: copied ? "checkmark" : "doc.on.doc")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(tint ?? Color.accentColor)
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(
                copied ? Loc.t("Copied") : String(format: Loc.t("Copy %@"), title)
            )
        }
    }
}
