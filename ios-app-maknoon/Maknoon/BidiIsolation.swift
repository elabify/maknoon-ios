// Directional isolation for values shown inside right-to-left text.
//
// WHY THIS EXISTS
// ---------------
// Measured with CoreText in an RTL paragraph, not reasoned about:
//
//     logical  "-0.05 ETH"            visual  "ETH 0.05-"
//     logical  "الرسوم: -0.05 ETH"     visual  "ETH 0.05: -الرسوم"
//
// The sign is a neutral character, so the bidi algorithm reorders it to the far
// side of the number. In a sentence it detaches completely and lands against the
// LABEL. An outgoing amount can therefore read as though it has no sign at all,
// or as though the minus belongs to the preceding word. Five RTL locales ship.
//
// Wrapping the value in an LTR isolate fixes it, also measured:
//
//     logical  "الرسوم: <LRI>-0.05 ETH<PDI>"    visual  "-0.05 ETH : الرسوم"
//
// The amount stays contiguous and correctly ordered, and is still placed on the
// visual left where an RTL reader expects a value.
//
// WHAT DOES *NOT* NEED THIS
// -------------------------
// Also measured: a shortened hex address ("0xA228…F372") and a bech32 address
// ("bc1qxy…k4bd") do NOT reorder, because they begin with strong-LTR characters
// that anchor the whole run. My assumption that the head and tail of a truncated
// address could swap around the ellipsis was wrong. Isolating them anyway is
// harmless, but the sign is the case that actually matters.
//
// DISPLAY ONLY. THIS MUST NEVER REACH A NON-DISPLAY PATH.
// -------------------------------------------------------
// U+2066 and U+2069 are real characters. If an isolated string is copied to the
// clipboard, written into a QR payload, put in a URI, or compared against an
// address, it will not match and may be silently corrupt. Isolate at the point
// of rendering, never in the model, and never on a value that is about to be
// copied, hashed, signed or transmitted.

import Foundation

enum BidiIsolation {

    /// U+2066 LEFT-TO-RIGHT ISOLATE
    static let lri = "\u{2066}"
    /// U+2069 POP DIRECTIONAL ISOLATE
    static let pdi = "\u{2069}"

    /// Wrap a value so surrounding RTL text cannot reorder its interior.
    ///
    /// Use at render time only, e.g. `Text(BidiIsolation.ltr(signedAmount))`.
    static func ltr(_ value: String) -> String {
        guard !value.isEmpty else { return value }
        return lri + value + pdi
    }

    /// Remove any isolation characters. Defensive: use before copying,
    /// comparing, or handing a string to anything that is not a label.
    static func stripped(_ value: String) -> String {
        value.replacingOccurrences(of: lri, with: "")
             .replacingOccurrences(of: pdi, with: "")
             .replacingOccurrences(of: "\u{2067}", with: "")  // RLI
             .replacingOccurrences(of: "\u{2068}", with: "")  // FSI
    }

    /// True if the string carries any directional control character.
    /// `check.py` and the tests use this to assert model values stay clean.
    static func containsIsolation(_ value: String) -> Bool {
        value.unicodeScalars.contains { (0x2066...0x2069).contains($0.value) }
    }
}
