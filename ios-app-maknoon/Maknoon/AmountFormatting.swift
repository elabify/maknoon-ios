// Locale-independent formatting for numbers a user must VERIFY.
//
// WHY THIS EXISTS
// ---------------
// A bare `NumberFormatter()` follows `Locale.current`, which follows the
// `AppleLanguages` preference that `DisplayPreferences` writes when the user
// picks a language. For some locales the default numbering system is not Latin.
//
// MEASURED on this Foundation (formatting 12345.67), not taken from CLDR docs,
// because Apple's defaults do NOT match the raw CLDR tables and guessing gets it
// wrong in both directions:
//
//     fa   ->  ۱۲٬۳۴۵٫۶۷      arabext digits, Arabic separators
//     ckb  ->  ١٢٬٣٤٥٫٦٧      arab digits, Arabic separators
//     ar   ->  12,345.67      Latin  (contrary to the CLDR table)
//     ur   ->  12,345.67      Latin
//     bn   ->  12,345.67      Latin
//     hi ml ta am ti -> Latin
//
// So the hazard is narrower than a reading of CLDR suggests, but it is real and
// it ARRIVES WITH THIS RELEASE: `fa` and `ckb` are both newly added locales,
// and `ckb` in particular is easy to miss. The already-shipped `ar` is
// unaffected.
//
// Under those two locales `0.05 ETH` renders as `٠٫٠٥ ETH` in the send sheet.
// The user is then asked to approve a transfer whose amount they cannot compare
// against:
//
//   * the Ledger or Trezor screen they are confirming on (Latin digits, always),
//   * the block explorer they check afterwards (Latin digits),
//   * the invoice or exchange withdrawal page they are paying (Latin digits).
//
// A user who cannot reconcile those either aborts a legitimate payment or, worse,
// approves without checking. That is a safety problem, not a cosmetic one, which
// is why the rule is "the digits you verify are always Latin" rather than a
// preference.
//
// NOT EVERYTHING IS PINNED
// ------------------------
// This is deliberately scoped to VALUES the user reconciles against an external
// source: amounts, balances, fees, gas, rates, and anything rendered next to an
// address or hash. Dates, relative times ("3 minutes ago") and prose counts stay
// locale-formatted, because nobody cross-checks those against a hardware wallet
// and an Arabic reader genuinely prefers Arabic-Indic digits in prose.
//
// A HALF-FIX WAS ALREADY HERE
// ---------------------------
// Several call sites already set `decimalSeparator = "."` and
// `groupingSeparator = ","` by hand. That pins the SEPARATORS but not the
// numbering system, so under `ar` they would have produced `١٢,٣٤٥.٦٧`: Latin
// punctuation with Arabic-Indic digits, which is worse than either being
// consistent. Setting the locale fixes both at once and those manual overrides
// become redundant.

import Foundation

enum AmountFormatting {

    /// The locale every verifiable numeric value is rendered in.
    ///
    /// `en_US_POSIX` is the right choice rather than plain `en_US`: it is
    /// guaranteed stable across OS releases and user Region settings, which is
    /// exactly the property wanted for a value that must be reproducible.
    static let valueLocale = Locale(identifier: "en_US_POSIX")

    /// A `NumberFormatter` pinned to Latin digits, for any value the user
    /// reconciles against a hardware wallet, a block explorer or an invoice.
    ///
    /// Everything else (fraction digits, grouping, currency code) is left to the
    /// call site, so adopting this is a one-token change: replace
    /// `NumberFormatter()` with `AmountFormatting.formatter()`. Reading it at the
    /// call site is also the point, since `NumberFormatter()` looks locale-safe
    /// and is not.
    static func formatter() -> NumberFormatter {
        let f = NumberFormatter()
        f.locale = valueLocale
        return f
    }
}
