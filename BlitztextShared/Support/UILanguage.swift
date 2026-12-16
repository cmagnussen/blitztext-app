import Foundation
import Observation
import os

/// The language of Blitztext's own texts: menus, settings, messages, the onboarding. It never
/// changes what Blitztext writes from speech: the dictation language, the speech models, the
/// prompts, the dictionary and the user's own modes stay as they are (`PromptLanguage` picks
/// the language of the instructions per dictation).
///
/// German is the source language of every text. Each app offers the languages it has
/// translations for (`UIText.offered`); the others are never picked.
enum UILanguage: String, CaseIterable, Codable, Identifiable, Sendable {
    case german = "de"
    case english = "en"

    var id: String { rawValue }

    /// In its own language, so either can be read whatever is set: "Deutsch", "English".
    var nativeName: String {
        switch self {
        case .german: return "Deutsch"
        case .english: return "English"
        }
    }

    /// For texts and for dates and numbers on screen. German stays "de_DE", as the app
    /// formatted dates before; English keeps the region of the device, so a Mac in Germany
    /// keeps its 24-hour clock.
    func locale(region: Locale.Region? = Locale.autoupdatingCurrent.region) -> Locale {
        switch self {
        case .german:
            return Locale(identifier: "de_DE")
        case .english:
            guard let region else { return Locale(identifier: "en") }
            return Locale(identifier: "en_\(region.identifier)")
        }
    }

    /// The language Apple would pick from the preferred languages: the first one Blitztext
    /// offers. Swiss German ("gsw") counts as German. None of them: German.
    static func resolve(preferredLanguages: [String], offered: [UILanguage]) -> UILanguage {
        for identifier in preferredLanguages {
            if let language = UILanguage(identifier: identifier), offered.contains(language) {
                return language
            }
        }
        return .german
    }

    /// "de", "de-CH", "gsw", "en-GB" and the like; nil for other languages.
    init?(identifier: String) {
        let code = Locale(identifier: identifier).language.languageCode?.identifier
            ?? identifier.split(whereSeparator: { $0 == "-" || $0 == "_" }).first.map(String.init)
        switch code {
        case "de", "gsw": self = .german
        case "en": self = .english
        default: return nil
        }
    }
}

/// The UI language of this process. Set at launch and by the language picker, read by `L`
/// and by the SwiftUI roots (`.uiLanguage()` on the Mac and in the iOS app).
enum UIText {
    private static let state = OSAllocatedUnfairLock(initialState: UILanguage.german)

    /// The languages this app has translations for, set by each app at launch. German alone
    /// until a target ships its English texts.
    nonisolated(unsafe) static var offered: [UILanguage] = [.german]

    /// Posted on the main thread when `language` changes.
    static let didChange = Notification.Name("BlitztextUILanguageDidChange")

    static var language: UILanguage {
        get {
            // Read on the main thread, e.g. by `L` in a view's body: SwiftUI then redraws
            // that view when the language changes, like it does for a literal.
            if Thread.isMainThread { _ = UILanguageSignal.shared.language }
            return state.withLock { $0 }
        }
        set {
            let changed = state.withLock { old in
                defer { old = newValue }
                return old != newValue
            }
            guard changed else { return }
            let announce = {
                UILanguageSignal.shared.language = state.withLock { $0 }
                NotificationCenter.default.post(name: didChange, object: nil)
            }
            if Thread.isMainThread { announce() } else { DispatchQueue.main.async(execute: announce) }
        }
    }

    /// For text lookups and for dates and numbers shown in the UI.
    static var locale: Locale { language.locale() }
}

/// The UI language as an observable value, only touched on the main thread. Views do not
/// use it directly: every read of `UIText.language` there goes through it.
@Observable
final class UILanguageSignal {
    static let shared = UILanguageSignal()
    fileprivate(set) var language: UILanguage = .german
    private init() {}
}

/// A text of Blitztext's own UI in the language set in Blitztext, for everything that is not
/// a SwiftUI literal (those follow the `locale` of the environment): computed titles, error
/// messages, alerts, menus, the keyboard. The German text is the key.
///
/// Never for text that goes to a language model or is matched against a transcript.
func L(_ value: String.LocalizationValue) -> String {
    String(localized: LocalizedStringResource(value, locale: UIText.locale, bundle: .main))
}

/// The same text in a given UI language, e.g. to recognise a title Blitztext wrote earlier
/// in the other language.
func L(_ value: String.LocalizationValue, in language: UILanguage) -> String {
    String(localized: LocalizedStringResource(value, locale: language.locale(), bundle: .main))
}

/// The stored choice and the launch rules: an install from before the language setting keeps
/// German, a new one follows the device, and a choice made in system settings for Blitztext
/// alone (iOS Settings > Blitztext, macOS Language & Region > Applications) is taken over.
struct UILanguagePreference {
    static let key = "uiLanguage"
    /// The `AppleLanguages` value Blitztext wrote for itself, to tell it from a change the
    /// user made in system settings.
    static let mirroredKey = "uiLanguageMirrored"
    static let appLanguagesKey = "AppleLanguages"

    /// Where the choice lives: the App Group on iOS (the keyboard reads it), the app's own
    /// defaults on the Mac.
    let shared: UserDefaults
    /// The app's own defaults, where the system keeps the language chosen for this app.
    let app: UserDefaults
    let bundleIdentifier: String

    var stored: UILanguage? {
        shared.string(forKey: Self.key).flatMap(UILanguage.init(rawValue:))
    }

    /// The first `AppleLanguages` entry set for this app alone, not the system-wide list.
    var appLanguage: String? {
        (app.persistentDomain(forName: bundleIdentifier)?[Self.appLanguagesKey] as? [String])?.first
    }

    /// What one launch does, without side effects so it can be tested.
    struct Decision: Equatable {
        var language: UILanguage
        /// Saved as the choice.
        var store: UILanguage?
        /// Written as this app's `AppleLanguages`, so system texts (permission prompts,
        /// update dialog) and the system's per-app setting follow at the next launch.
        var mirror: UILanguage?
    }

    /// - Parameters:
    ///   - isExistingInstall: The onboarding was finished before; nil when the settings cannot
    ///     be read yet (iPhone not unlocked since a restart): then nothing is stored.
    ///   - preferredLanguages: `Locale.preferredLanguages`, which includes a language chosen
    ///     for Blitztext alone.
    static func decide(
        stored: UILanguage?,
        mirrored: String?,
        appLanguage: String?,
        isExistingInstall: Bool?,
        offered: [UILanguage],
        preferredLanguages: [String]
    ) -> Decision {
        let offersChoice = offered.count > 1
        var choice = stored.flatMap { offered.contains($0) ? $0 : nil }
        var store: UILanguage?

        // Changed in system settings since Blitztext last wrote it: that wins.
        if offersChoice, let mirrored, appLanguage != mirrored {
            let adopted = appLanguage.flatMap(UILanguage.init(identifier:)).flatMap { offered.contains($0) ? $0 : nil }
                ?? resolve(preferredLanguages, offered)
            choice = adopted
            store = adopted
        }

        if choice == nil, isExistingInstall == true {
            // Installed before the setting existed: stays German.
            choice = .german
            store = .german
        }

        let language = choice ?? resolve(preferredLanguages, offered)
        var mirror: UILanguage?
        if offersChoice, let choice, appLanguage.flatMap(UILanguage.init(identifier:)) != choice || mirrored != choice.rawValue {
            mirror = choice
        }
        return Decision(language: language, store: store, mirror: mirror)
    }

    private static func resolve(_ preferredLanguages: [String], _ offered: [UILanguage]) -> UILanguage {
        UILanguage.resolve(preferredLanguages: preferredLanguages, offered: offered)
    }

    /// Runs the launch rules and sets `UIText.language`.
    @discardableResult
    func applyAtLaunch(isExistingInstall: Bool?, preferredLanguages: [String] = Locale.preferredLanguages) -> UILanguage {
        let decision = Self.decide(
            stored: stored,
            mirrored: shared.string(forKey: Self.mirroredKey),
            appLanguage: appLanguage,
            isExistingInstall: isExistingInstall,
            offered: UIText.offered,
            preferredLanguages: preferredLanguages
        )
        if let store = decision.store { shared.set(store.rawValue, forKey: Self.key) }
        if let mirror = decision.mirror { write(mirror: mirror) }
        UIText.language = decision.language
        return decision.language
    }

    /// The onboarding was finished or put off: the language it showed becomes the choice,
    /// so a later launch no longer follows the device.
    func confirm() {
        guard stored == nil else { return }
        select(UIText.language)
    }

    /// The user picked a language.
    func select(_ language: UILanguage) {
        shared.set(language.rawValue, forKey: Self.key)
        if UIText.offered.count > 1 { write(mirror: language) }
        UIText.language = language
    }

    private func write(mirror language: UILanguage) {
        app.set([language.rawValue], forKey: Self.appLanguagesKey)
        shared.set(language.rawValue, forKey: Self.mirroredKey)
    }
}
