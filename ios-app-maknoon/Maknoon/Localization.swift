// Runtime-language-aware string lookup.
//
// SwiftUI `Text("literal")` / `LocalizedStringKey` resolve against the
// `.environment(\.locale, ...)` we set in MaknoonApp, so they update live once the
// view rebuilds (see the `.id(prefs.language)` re-root in MaknoonApp). But
// `String(localized:)` and `NSLocalizedString` resolve against the PROCESS bundle,
// which is bootstrapped from `AppleLanguages` at launch and does NOT change until
// the app restarts. Enum / model label getters that return a `String` (rendered via
// `Text(someString)`) therefore go stale after a language switch.
//
// `Loc.t` fixes that: it resolves the key against the user's chosen-language `.lproj`
// bundle (the String Catalog compiles to `<lang>.lproj/Localizable.strings`), so the
// returned String is in the selected language immediately. The `.id` re-root re-runs
// the getters, so the new value propagates without a restart. Falls back to the
// process bundle for "Use phone setting" (empty code) or a missing `.lproj`.

import Foundation

enum Loc {
    /// The selected app-language code ("en" | "ar" | "zh-Hans"), or "" for
    /// "Use phone setting". Mirrors DisplayPreferences' persisted key.
    private static let languageDefaultsKey = "display.language"

    static func t(_ key: String) -> String {
        let lang = UserDefaults.standard.string(forKey: languageDefaultsKey) ?? ""
        if !lang.isEmpty,
           let path = Bundle.main.path(forResource: lang, ofType: "lproj"),
           let bundle = Bundle(path: path) {
            return bundle.localizedString(forKey: key, value: key, table: nil)
        }
        return String(localized: String.LocalizationValue(key))
    }

    /// The language tag to resolve NON-catalog content against: the user's
    /// explicit app-language choice, or the phone's preferred language when the
    /// setting is "Use phone setting". Data fetched at runtime (the mini-app
    /// store listing) is not in any `.lproj`, so it cannot go through `t()` and
    /// needs the tag itself.
    static var activeLanguageTag: String {
        let lang = UserDefaults.standard.string(forKey: languageDefaultsKey) ?? ""
        if !lang.isEmpty { return lang }
        return Locale.preferredLanguages.first ?? "en"
    }

    /// The user's chosen locale, or the process locale for "Use phone setting".
    /// Foundation formatters default to `Locale.current`, which is bootstrapped
    /// from `AppleLanguages` at launch and therefore goes stale after an in-app
    /// language switch, exactly like the process bundle above.
    static var locale: Locale {
        let lang = UserDefaults.standard.string(forKey: languageDefaultsKey) ?? ""
        return lang.isEmpty ? .current : Locale(identifier: lang)
    }

    /// Localized "3 minutes ago" for a freshness timestamp. Foundation
    /// translates AND pluralizes this in every locale we ship, so a hand-rolled
    /// ladder ("\(n)m ago") is both untranslated and wrong in any language whose
    /// plural rules differ from English. The count here is a duration, not an
    /// amount, so locale-native digits are correct (see ADR-0074).
    static func relativeDate(_ date: Date,
                             to reference: Date = Date(),
                             style: RelativeDateTimeFormatter.UnitsStyle = .full) -> String {
        let f = RelativeDateTimeFormatter()
        f.locale = locale
        f.unitsStyle = style
        return f.localizedString(for: date, relativeTo: reference)
    }
}
