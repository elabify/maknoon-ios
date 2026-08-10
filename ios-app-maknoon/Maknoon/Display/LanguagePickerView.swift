// The language picker.
//
// A menu over 32 options is unusable, so this is a pushed, searchable screen.
//
// Two sections. Suggested holds the small set a user almost always wants: follow
// the phone, and the languages the phone itself already prefers. All languages
// is everything, ordered by ENGLISH name so the order does not rearrange itself
// when the UI language changes, which would be disorienting in the one screen
// where a user is trying to escape a language they cannot read.
//
// Each row leads with the self-name and follows with the English name. The
// self-name is rendered with `Text(verbatim:)` so it is never looked up in the
// catalog: a person hunting for 简体中文 must see 简体中文, not a translation of
// "Chinese (Simplified)" into a language they do not yet read.

import SwiftUI

struct LanguagePickerView: View {
    @Environment(DisplayPreferences.self) private var prefs
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    var body: some View {
        List {
            if !suggested.isEmpty && query.isEmpty {
                Section {
                    ForEach(suggested) { row($0) }
                } header: {
                    Text("Suggested")
                }
            }
            Section {
                ForEach(matches) { row($0) }
            } header: {
                Text(query.isEmpty ? "All languages" : "Results")
            } footer: {
                Text("Newly added languages are machine-translated and being reviewed.")
                    .font(.caption)
            }
        }
        .searchable(text: $query, prompt: Text("Search languages"))
        .navigationTitle("Language")
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder
    private func row(_ lang: AppLanguage) -> some View {
        Button {
            prefs.language = lang
            dismiss()
        } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 1) {
                    switch lang.label {
                    case .localized(let key): Text(key)
                    case .verbatim(let name):
                        // Self-name: never a catalog lookup.
                        Text(verbatim: name)
                    }
                    if !lang.englishName.isEmpty,
                       lang.englishName != lang.selfNameForComparison {
                        Text(verbatim: lang.englishName)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 8)
                if prefs.language == lang {
                    Image(systemName: "checkmark")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.tint)
                        .accessibilityLabel("Selected")
                }
            }
        }
        .buttonStyle(.plain)
    }

    /// Follow-the-phone, the current selection, and whatever the phone itself
    /// prefers that we actually ship.
    private var suggested: [AppLanguage] {
        var out: [AppLanguage] = [.usePhoneSetting]
        var seen: Set<String> = [""]
        for tag in Locale.preferredLanguages {
            guard let code = Self.bestMatch(for: tag), seen.insert(code).inserted else { continue }
            out.append(AppLanguage(code: code))
        }
        if seen.insert(prefs.language.code).inserted, !prefs.language.code.isEmpty {
            out.append(prefs.language)
        }
        return out
    }

    private var matches: [AppLanguage] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        let all = AppLanguageCatalog.all.map { AppLanguage(code: $0.code) }
        guard !q.isEmpty else { return all }
        return all.filter { lang in
            lang.code.lowercased().contains(q)
                || lang.englishName.lowercased().contains(q)
                || lang.selfNameForComparison.lowercased().contains(q)
        }
    }

    /// Longest-prefix match of an OS language tag against the roster, so `ar-AE`
    /// suggests `ar` and `zh-Hant-TW` suggests `zh-Hant` rather than `zh-Hans`.
    private static func bestMatch(for tag: String) -> String? {
        let lower = tag.lowercased()
        return AppLanguageCatalog.all
            .map(\.code)
            .filter { lower == $0.lowercased() || lower.hasPrefix($0.lowercased() + "-") }
            .max(by: { $0.count < $1.count })
    }
}

extension AppLanguage {
    /// The self-name as a plain String, for search and de-duplication. Kept
    /// separate from `label` so nothing accidentally renders it through the
    /// localization machinery.
    var selfNameForComparison: String {
        AppLanguageCatalog.entry(for: code)?.selfName ?? ""
    }
}
