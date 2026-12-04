import Foundation

/// The language of the app's own texts. `system` follows macOS.
enum AppLanguage: String, CaseIterable, Identifiable {
    case system
    case german = "de"
    case english = "en"

    var id: String { rawValue }

    private static let storageKey = "BlitztextAppLanguage"

    static func stored(in defaults: UserDefaults = .standard) -> AppLanguage {
        defaults.string(forKey: storageKey).flatMap(AppLanguage.init(rawValue:)) ?? .system
    }

    /// Saves the choice and sets `AppleLanguages`, which the next launch reads to pick the bundle language.
    func store(in defaults: UserDefaults = .standard) {
        defaults.set(rawValue, forKey: Self.storageKey)
        if self == .system {
            defaults.removeObject(forKey: "AppleLanguages")
        } else {
            defaults.set([rawValue], forKey: "AppleLanguages")
        }
    }

    /// New installs dictate in the app language: English for English, German otherwise.
    static func defaultDictationLanguage(preferredLocalizations: [String]) -> String {
        preferredLocalizations.first?.hasPrefix("en") == true ? "en" : "de"
    }

    /// True when the language the app would use after a restart differs from the one it started with.
    static func needsRestart(selected: AppLanguage, launchLocalization: String?, systemPreferred: [String]) -> Bool {
        func resolve(_ codes: [String]) -> String {
            codes.lazy.map { $0.lowercased() }.compactMap { $0.hasPrefix("en") ? "en" : $0.hasPrefix("de") ? "de" : nil }.first ?? "de"
        }
        let after = selected == .system ? resolve(systemPreferred) : selected.rawValue
        return after != resolve(launchLocalization.map { [$0] } ?? [])
    }
}
