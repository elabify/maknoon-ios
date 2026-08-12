// Curated list of fiat currencies Maknoon can render reference
// prices in. The codes here are the lowercase strings CoinGecko's
// /simple/price endpoint expects (e.g. "usd", "eur", "aed"). The
// human-readable names and currency symbols come from Locale so
// we don't have to maintain a translation table.

import Foundation

enum FiatCurrencyCatalog {

    /// Supported codes. Source list, not the display order. The
    /// Settings picker sorts these alphabetically by ISO code via
    /// `sortedCodes` so the user can scan a long list without
    /// hunting through an arbitrary "popularity" order.
    static let codes: [String] = [
        "usd", "eur", "gbp", "jpy", "chf",
        "aud", "cad", "nzd", "cny", "hkd", "sgd",
        "krw", "inr", "aed", "sar", "qar",
        "bhd", "kwd", "omr", "ils",
        "brl", "mxn", "ars", "clp", "cop", "pen",
        "zar", "ngn", "egp",
        "myr", "idr", "php", "thb", "vnd",
        "try", "rub", "uah",
        "pln", "czk", "huf", "ron",
        "sek", "nok", "dkk", "isk",
    ]

    /// Alphabetised view of `codes` for UI lists.
    static var sortedCodes: [String] {
        codes.sorted()
    }

    /// Compact picker label: `USD ($), US Dollar`. Sticks the
    /// symbol right after the code so the user can disambiguate at
    /// a glance even when several currencies share a symbol (USD,
    /// AUD, CAD all show `$`, KWD vs DZD both show "د.ك"/"د.ج",
    /// etc).
    static func pickerLabel(_ code: String) -> String {
        let upper = code.uppercased()
        let sym = symbol(code)
        let symPart = sym == upper ? "" : " (\(sym))"
        return "\(upper)\(symPart), \(displayName(code))"
    }

    /// Localized currency name (e.g. "US Dollar", "Emirati Dirham").
    /// Falls back to the uppercase code when Locale doesn't recognise
    /// the currency (shouldn't happen for any entry in `codes`).
    static func displayName(_ code: String) -> String {
        let upper = code.uppercased()
        // Loc.locale, NOT Locale.current. Locale.current is bootstrapped from
        // AppleLanguages at launch, so after an in-app language switch it still
        // reports the OLD language: a user on Hindi saw every currency name in
        // the language the process started in. Android has no equivalent bug
        // because LocaleSupport.wrap sets the JVM default, so its
        // Locale.getDefault() already follows the app's choice.
        return Loc.locale.localizedString(forCurrencyCode: upper) ?? upper
    }

    /// Currency symbol if the system locale has one (`$`, `€`, etc.),
    /// otherwise the ISO code in upper-case. Used for compact balance
    /// captions where the full name is too long.
    static func symbol(_ code: String) -> String {
        let upper = code.uppercased()
        let locale = Locale(identifier: "en_US@currency=\(upper)")
        return locale.currencySymbol ?? upper
    }

    /// Format an amount in the requested fiat, always with the target currency's
    /// symbol and always in Latin digits.
    ///
    /// This deliberately no longer follows `Locale.current`. A fiat caption sits
    /// directly beneath the crypto amount being signed, so under `ar`, `fa`, `ur`
    /// or `bn` the old behaviour rendered the two in different numbering systems
    /// (see AmountFormatting). Decimals still default to the currency's standard
    /// fractional unit: 2 for most, 0 for JPY/KRW, 3 for BHD/KWD/OMR.
    static func format(_ amount: Decimal, code: String) -> String {
        let f = AmountFormatting.formatter()
        f.numberStyle = .currency
        f.currencyCode = code.uppercased()
        return f.string(from: NSDecimalNumber(decimal: amount))
            ?? "\(amount) \(code.uppercased())"
    }
}
