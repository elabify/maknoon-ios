// Normalizing an OS/app locale tag down to a shipped mini-app locale.
//
// The mini-app bundles carry one string table per locale, keyed by the codes in
// scripts/i18n/locales.json. A device can report anything (`ar-AE`,
// `zh-Hant-TW`, `pt-BR`), so the host has to reduce that to a code the bundle
// actually has.
//
// Longest-prefix, not first-match. The old logic collapsed every `zh-*` to
// Simplified, so `zh-Hant-TW` would have shown Traditional readers the wrong
// script. Longest-prefix also puts `ckb` ahead of any shorter accidental match,
// which matters because Sorani and Kurmanji are different languages sharing a
// name in English.
//
// Kept in step with the mini-apps' own `normLocale()`; `check.py` G1 asserts the
// host and the bundles agree on both the roster and the RTL set.

import Foundation

enum MiniAppLocale {
    static func normalize(_ tag: String) -> String {
        let lower = tag.lowercased().replacingOccurrences(of: "_", with: "-")
        let codes = AppLanguageCatalog.all.map(\.code)
        if let exact = codes.first(where: { $0.lowercased() == lower }) { return exact }
        let prefixed = codes.filter { lower.hasPrefix($0.lowercased() + "-") }
        if let best = prefixed.max(by: { $0.count < $1.count }) { return best }
        // Bare language subtag: `pt-BR` -> `pt`, `he-IL` -> `he`.
        let base = lower.split(separator: "-").first.map(String.init) ?? lower
        if let m = codes.first(where: { $0.lowercased() == base }) { return m }
        // A script-bearing roster entry for that language, e.g. `zh` -> `zh-Hans`.
        if let m = codes.first(where: { $0.lowercased().hasPrefix(base + "-") }) { return m }
        return "en"
    }
}
