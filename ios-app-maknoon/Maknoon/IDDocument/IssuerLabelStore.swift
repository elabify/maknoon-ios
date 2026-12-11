// Per-host issuer display names, fetched from each issuer rather than guessed
// from its hostname.
//
// The picker used to map any *musnad*.elabify.com host to the single literal
// "Musnad by Elabify", so the registrar, the demo bank and the demo corporation
// were indistinguishable at the moment the holder chooses where to send a
// passport. Each issuer already publishes its own `humanLabel` on
// /v1/issuer/info, so we read it instead.
//
// A label is a convenience, NOT a trust signal: it is served by the very host
// it names, so any host can claim any name. Call sites therefore show the label
// WITH the host, and the host stays the thing the holder actually checks.

import SwiftUI

@MainActor
@Observable
final class IssuerLabelStore {
    static let shared = IssuerLabelStore()

    private(set) var labels: [String: String] = [:]
    private var inFlight: Set<String> = []
    private let defaultsKey = "maknoon.issuerLabels.v1"

    init() {
        if let saved = UserDefaults.standard.dictionary(forKey: defaultsKey) as? [String: String] {
            labels = saved
        }
    }

    /// Label for a known-issuer entry, or nil when it has not been read yet.
    func label(forEntry entry: String) -> String? { labels[entry] }

    /// Fetch any entries we have no label for. Cheap and idempotent: safe to
    /// call on every appear.
    func refresh(entries: [String], knownIssuers: KnownIssuersStore) {
        for entry in entries where labels[entry] == nil && !inFlight.contains(entry) {
            guard let base = knownIssuers.outboundBaseURL(forEntry: entry) else { continue }
            inFlight.insert(entry)
            Task { [weak self] in
                let fetched = await Self.fetchLabel(base: base)
                guard let self else { return }
                self.inFlight.remove(entry)
                guard let fetched, !fetched.isEmpty else { return }
                self.labels[entry] = fetched
                UserDefaults.standard.set(self.labels, forKey: self.defaultsKey)
            }
        }
    }

    private static func fetchLabel(base: URL) async -> String? {
        guard let url = URL(string: base.absoluteString + "/v1/issuer/info") else { return nil }
        var req = URLRequest(url: url, timeoutInterval: 8)
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              let dict = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let label = dict["humanLabel"] as? String
        else { return nil }
        return label.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
