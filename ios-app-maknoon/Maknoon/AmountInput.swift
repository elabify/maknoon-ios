// Sanitizer for amount entry fields.
//
// WHY THIS EXISTS
// ---------------
// `Decimal(string:)` does not validate, it stops at the first character it does
// not understand and returns what it read so far. Measured:
//
//     "0,05"   -> 0        a comma-locale user typing their decimal separator
//     "1,234"  -> 1        sends ONE, not 1234 and not 1.234
//     "1 234"  -> 1
//     "1.2.3"  -> 1.2
//     "1e-8"   -> 0.00000001
//     "٠٫٠٥"   -> nil      (safely rejected, but the field is then unusable)
//
// `1,234 -> 1` is a wrong-amount send that passes the `> 0` guard, and it hits
// English users today typing a grouping separator out of habit. It has nothing
// to do with the new locales.
//
// THE RULE
// --------
// The field only ever CONTAINS characters we can sign: ASCII digits and at most
// one `.`. Everything is normalized as the user types, so what is on screen is
// exactly what will be parsed. There is no hidden reinterpretation later.
//
//   * any Unicode decimal digit  -> its ASCII equivalent (٠١٢ -> 012), so a user
//     with an Arabic, Persian or Bengali keypad can actually type an amount and
//     still only ever SEES Latin digits
//   * the first `,` `.` or `٫` (U+066B Arabic decimal separator) -> `.`
//   * any FURTHER separator      -> dropped
//   * everything else            -> dropped: spaces, NBSP, ZWSP, `٬` (U+066C
//     Arabic thousands), apostrophes, `e`, `+`, `-`, letters
//
// Dropping `e`/`-` also removes scientific notation and negative amounts from
// the grammar, neither of which is meaningful for a transfer.
//
// THE GROUPING CAVEAT, STATED HONESTLY
// ------------------------------------
// `1,234` is genuinely ambiguous: 1.234 to a German reader, 1234 to an English
// one. No parser can resolve that, so this treats the first separator as the
// decimal point and shows the result immediately. An English user typing
// `1,234.5` watches the field become `1.2345` and corrects it.
//
// That is strictly better than today, where the same input silently becomes `1`
// at parse time with nothing on screen to reveal it. Visible-and-wrong beats
// invisible-and-wrong. The send confirmation, which echoes the parsed amount, is
// the second line of defence.

import Foundation

enum AmountInput {

    /// Characters that mean "decimal point" somewhere in the world.
    private static let separators: Set<Character> = [".", ",", "\u{066B}"]

    /// Normalize a raw field value. Idempotent: `normalize(normalize(x)) == normalize(x)`,
    /// which matters because SwiftUI re-applies this on every keystroke.
    static func normalize(_ raw: String) -> String {
        var out = ""
        var seenSeparator = false

        for ch in raw {
            if separators.contains(ch) {
                // First one becomes the decimal point; later ones are dropped
                // rather than accepted, which is what makes grouping
                // un-enterable and the value unambiguous.
                if !seenSeparator {
                    seenSeparator = true
                    out.append(".")
                }
                continue
            }
            // `wholeNumberValue` covers every Unicode decimal digit, so this one
            // branch handles arab, arabext, beng, deva and the rest without a
            // per-script table.
            if ch.isWholeNumber, let v = ch.wholeNumberValue, (0...9).contains(v) {
                out.append(Character(String(v)))
                continue
            }
            // Everything else is silently dropped.
        }
        return out
    }

    /// True when the raw input contained anything the field had to discard.
    /// Lets a caller surface "we changed what you typed" rather than silently
    /// altering an amount.
    static func wasAltered(_ raw: String) -> Bool {
        normalize(raw) != raw
    }

    /// Parse a NORMALIZED field value. Returns nil rather than a truncated
    /// value, so a malformed amount can never reach a signing path.
    ///
    /// Deliberately not `Decimal(string:)` on raw input: that is the function
    /// whose truncation started all of this.
    static func parse(_ normalized: String) -> Decimal? {
        guard !normalized.isEmpty, normalized != "." else { return nil }
        guard normalized.allSatisfy({ $0.isASCII && ($0.isNumber || $0 == ".") }) else {
            return nil
        }
        guard normalized.filter({ $0 == "." }).count <= 1 else { return nil }
        // Locale-independent by construction: the string is ASCII digits and a
        // dot, and en_US_POSIX reads exactly that.
        return Decimal(string: normalized, locale: AmountFormatting.valueLocale)
    }
}
