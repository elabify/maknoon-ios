// Forces the UIKit side of the window to follow the in-app language choice.
//
// `.environment(\.layoutDirection, ...)` flips SwiftUI's own layout, and that
// part already worked. What it does NOT touch is UIKit: a UIWindow carries a
// `semanticContentAttribute` seeded from the app's effective localization at
// PROCESS LAUNCH, and every UIKit-backed thing inside it inherits that. The
// navigation bar, its back chevron, the tab bar and anything presented as a
// sheet keep the launch-time direction.
//
// The symptom on device: switch Arabic to English and the settings screens stay
// mirrored until the app is force-quit. SwiftUI content had flipped back to
// left-to-right, the UIKit chrome around it had not, so the two disagreed.
// `.id(prefs.language)` re-roots the SwiftUI tree but cannot re-seed a window
// attribute that UIKit read before any of that existed.
//
// A soft language switch therefore has to write the attribute itself. Setting
// it on the window covers the live hierarchy; setting the appearance proxy
// covers views UIKit creates afterwards, which is what a freshly presented
// sheet is made of.

import SwiftUI
import UIKit

struct WindowDirectionHost: UIViewRepresentable {
    let direction: LayoutDirection?

    func makeUIView(context: Context) -> DirectionProbeView {
        let v = DirectionProbeView()
        v.isUserInteractionEnabled = false
        v.backgroundColor = .clear
        v.apply(direction)
        return v
    }

    func updateUIView(_ uiView: DirectionProbeView, context: Context) {
        uiView.apply(direction)
    }
}

/// Zero-sized helper: reaches its window once attached and pins the semantic
/// content attribute there.
final class DirectionProbeView: UIView {
    /// Last attribute actually applied to the window, so a no-op update does
    /// not re-walk the hierarchy. Static: there is one window.
    private static var lastApplied: UISemanticContentAttribute?

    private var pending: LayoutDirection??

    func apply(_ direction: LayoutDirection?) {
        pending = .some(direction)
        guard let window else { return }   // re-applied in didMoveToWindow
        Self.pin(direction, on: window)
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if case .some(let d) = pending, let window {
            Self.pin(d, on: window)
        }
    }

    /// nil means "follow the phone": hand the decision back to UIKit with
    /// `.unspecified` rather than pinning whatever we last forced, or a user who
    /// returns to "Use phone setting" keeps the previous choice's direction.
    static func pin(_ direction: LayoutDirection?, on window: UIWindow) {
        let attribute: UISemanticContentAttribute
        switch direction {
        case .rightToLeft?: attribute = .forceRightToLeft
        case .leftToRight?: attribute = .forceLeftToRight
        default:            attribute = .unspecified
        }

        // updateUIView fires on every SwiftUI update, and the sweep below walks
        // the entire view tree, so do the work only when the direction actually
        // changes. The window's own attribute is not a sufficient test: after a
        // sweep it already equals `attribute`, yet a later language change still
        // needs a fresh sweep. Track what we last applied.
        guard lastApplied != attribute else { return }
        lastApplied = attribute

        // Views UIKit builds AFTER this point read the appearance proxy.
        UIView.appearance().semanticContentAttribute = attribute
        window.semanticContentAttribute = attribute

        // AND clear the attribute off everything already on screen.
        //
        // This is the half the first version missed, and the appearance proxy
        // line above is precisely what made it necessary. `semanticContentAttribute`
        // is only INHERITED by a view whose own value is `.unspecified`; an
        // explicit value wins over its ancestors. While Arabic was active the
        // proxy stamped `.forceRightToLeft` onto every view UIKit created, so
        // those views each carried an explicit RTL of their own. Later setting
        // the window to `.forceLeftToRight` changed nothing for them: they were
        // not inheriting. English text kept a mirrored layout until the process
        // restarted and the views were built afresh.
        //
        // Resetting descendants to `.unspecified` hands them back to the window.
        // Nothing else in the app sets this attribute, so there is no
        // deliberate per-view direction to clobber.
        clearInherited(window)
        window.setNeedsLayout()
        window.layoutIfNeeded()
    }

    private static func clearInherited(_ view: UIView) {
        for sub in view.subviews {
            if sub.semanticContentAttribute != .unspecified {
                sub.semanticContentAttribute = .unspecified
            }
            sub.setNeedsLayout()
            clearInherited(sub)
        }
    }
}
