// The holder's wallet id as a QR, so an issuer can read it at a desk instead of
// transcribing 45 characters of hex by hand.
//
// The payload is the BARE DID string, deliberately:
//   - any phone camera or USB barcode scanner yields plain text, which the
//     operator pastes straight into the issuer console's holder field;
//   - a custom maknoon:// URI would make a desk scanner type a URL the console
//     does not understand, and a resolver URL would put the holder's
//     identifier in someone's server logs for no gain.
// Nothing is fetched and nothing leaves the device to render this.
//
// The wallet id is a pseudonymous public-key fingerprint, not a real-world
// identifier, and it is already handed to every issuer the holder deals with,
// so displaying it is not a disclosure step-change. It IS a stable correlatable
// handle, so it is shown only on request, never on an always-on surface.

import SwiftUI

struct WalletIDQRSheet: View {
    let did: String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    if let img = BadgeQR.render(Data(did.utf8), scale: 10) {
                        Image(uiImage: img)
                            // .none keeps the modules crisp instead of blurring
                            // them into an unscannable gradient when scaled.
                            .interpolation(.none)
                            .resizable()
                            .scaledToFit()
                            .frame(maxWidth: 280)
                            .padding(16)
                            // Always light behind a QR: inverted in dark mode
                            // many scanners refuse to read it.
                            .background(Color.white, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    } else {
                        Text(Loc.t("Could not render the code."))
                            .font(.callout).foregroundStyle(.secondary)
                    }

                    CopyableIDRow(title: Loc.t("Wallet ID"), value: did, display: truncatedDID(did))
                        .padding(.horizontal, 14).padding(.vertical, 10)
                        .background(Color(.secondarySystemBackground),
                                    in: RoundedRectangle(cornerRadius: 12, style: .continuous))

                    Text(Loc.t("An issuer scans this to address a credential to this wallet. It identifies the wallet only: it carries no personal information and grants no access."))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .padding()
            }
            .navigationTitle(Loc.t("Wallet ID"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(Loc.t("Done")) { dismiss() }
                }
            }
        }
        .maxBrightnessWhilePresented()
    }
}
