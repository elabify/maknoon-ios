#if canImport(UIKit) && canImport(SwiftUI)
import SwiftUI
import UIKit

#if canImport(LocalAuthentication)
import LocalAuthentication
#endif

/// The approval surface, rendered INSIDE the SDK.
///
/// The trust contract says a host must not replace the body: the verifier's
/// identity and the exact claims being handed over are the only things standing
/// between a holder and disclosing more than they meant to, so a host cannot be
/// the one drawing them.
///
/// ONE CORRECTION TO THE CONTRACT. It describes this as an "iOS secure overlay".
/// There is no such API: an app cannot prevent a screenshot, and nothing in UIKit
/// will. What it CAN do is observe capture state and mask while a recording or
/// mirror is active, which is what the reference app's passport card does and what
/// this does. That is detect-and-mask, and it does nothing about the
/// volume-plus-side-button screenshot. Calling it an overlay overstates the
/// protection, so section 3.5 of the contract is corrected rather than the code
/// being written to match the claim.
///
/// NOT DEVICE-VERIFIED as of 0.7.2. The structure and the gate are unit-testable;
/// the capture notification and the biometric prompt are not, off-device.
public struct PresentationApprovalView: View {

    private let request: PresentationRequest
    private let availableClaims: Set<String>
    private let onApprove: @MainActor (Set<String>) -> Void
    private let onDeny: @MainActor () -> Void

    @State private var selected: Set<String>
    /// Starts MASKED and is corrected on appear.
    ///
    /// The safe direction. Resolving the real value needs the window scene,
    /// which does not exist when the state is initialised, so the choice is
    /// between one masked frame when nothing is recording and one unmasked frame
    /// when something is. The first is invisible; the second is the leak this
    /// exists to prevent.
    @State private var screenCaptured = true
    @State private var authenticating = false
    @State private var authFailure: String?

    /// - Parameters:
    ///   - availableClaims: what the holder's credential actually carries. The
    ///     request's claims are intersected with this, so a verifier asking for a
    ///     claim the holder does not have cannot make it appear as a toggle.
    ///   - onApprove: called ONLY after the biometric gate succeeds, with the
    ///     claims the holder left enabled.
    public init(
        request: PresentationRequest,
        availableClaims: Set<String>,
        onApprove: @escaping @MainActor (Set<String>) -> Void,
        onDeny: @escaping @MainActor () -> Void
    ) {
        self.request = request
        self.availableClaims = availableClaims
        self.onApprove = onApprove
        self.onDeny = onDeny
        // Pre-selected to exactly what was asked for AND is available. Starting
        // with everything selected would make "approve" hand over more than the
        // request; starting with nothing hides that a choice is being made.
        _selected = State(initialValue: request.requestedClaims.intersection(availableClaims))
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            header
            Divider()
            claimList
            if let authFailure {
                Text(authFailure)
                    .font(.footnote)
                    .foregroundStyle(.red)
                    .accessibilityAddTraits(.isStaticText)
            }
            Spacer(minLength: 8)
            buttons
        }
        .padding(20)
        .onAppear { screenCaptured = Self.anySceneIsCaptured() }
        .onReceive(UIScreen.capturedDidChangeNotification) {
            screenCaptured = Self.anySceneIsCaptured()
        }
    }

    /// True when ANY connected window scene's screen is being captured.
    ///
    /// Per scene rather than via `UIScreen.main`, which iOS 26 deprecates
    /// because an app can be on more than one display. "Any" is the conservative
    /// reading: on an iPad mirroring to a second screen, the mirror is the one
    /// being recorded and asking only about the scene this view happens to be in
    /// would answer no.
    @MainActor
    private static func anySceneIsCaptured() -> Bool {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .contains { $0.screen.isCaptured }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Share credential details")
                .font(.title3.weight(.semibold))
            // The verifier DID is shown in full and never truncated in the
            // middle. An abbreviated identifier is exactly what a lookalike
            // verifier relies on.
            Text(request.verifierDID)
                .font(.footnote.monospaced())
                .textSelection(.enabled)
                .foregroundStyle(.secondary)
            if let purpose = request.purpose {
                Text(purpose).font(.footnote)
            }
            if screenCaptured {
                Label(
                    "Screen recording is active, so values are hidden.",
                    systemImage: "eye.slash"
                )
                .font(.footnote.weight(.medium))
            }
        }
    }

    private var claimList: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(request.requestedClaims).sorted(), id: \.self) { key in
                let available = availableClaims.contains(key)
                Toggle(isOn: binding(for: key)) {
                    HStack {
                        Text(screenCaptured ? String(repeating: "•", count: max(4, key.count)) : key)
                            .font(.callout)
                        if !available {
                            Text("not held")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .disabled(!available)
            }
        }
    }

    private var buttons: some View {
        HStack(spacing: 12) {
            Button("Deny", role: .cancel) { onDeny() }
                .buttonStyle(.bordered)
            Button(authenticating ? "Confirming…" : "Approve") { approve() }
                .buttonStyle(.borderedProminent)
                // Nothing to approve is not an approval. Without this a holder
                // can tap through and the verifier receives an empty
                // presentation that still looks consented to.
                .disabled(selected.isEmpty || authenticating)
        }
    }

    private func binding(for key: String) -> Binding<Bool> {
        Binding(
            get: { selected.contains(key) },
            set: { isOn in
                if isOn { selected.insert(key) } else { selected.remove(key) }
            }
        )
    }

    private func approve() {
        authFailure = nil
        authenticating = true
        Task { @MainActor in
            defer { authenticating = false }
            do {
                try await authenticate()
                onApprove(selected)
            } catch {
                authFailure = error.localizedDescription
            }
        }
    }

    private func authenticate() async throws {
        #if canImport(LocalAuthentication)
        let context = LAContext()
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
            // Fail closed. An unauthenticated approval is not an approval, and
            // proceeding would make the gate advisory.
            throw MaknoonError.configuration(
                "This device has no authentication set up, so a disclosure cannot be approved"
            )
        }
        let ok = try await context.evaluatePolicy(
            .deviceOwnerAuthentication,
            localizedReason: "Confirm sharing these credential details"
        )
        guard ok else { throw MaknoonError.userCancelled("Approval was not confirmed") }
        #else
        throw MaknoonError.configuration("This platform has no local authentication")
        #endif
    }
}

private extension View {
    /// `onReceive` for a plain `Notification.Name`, so the capture observer does
    /// not need a Combine import in the view body.
    func onReceive(
        _ name: Notification.Name,
        perform action: @escaping @MainActor () -> Void
    ) -> some View {
        task {
            for await _ in NotificationCenter.default.notifications(named: name) {
                await MainActor.run { action() }
            }
        }
    }
}
#endif
