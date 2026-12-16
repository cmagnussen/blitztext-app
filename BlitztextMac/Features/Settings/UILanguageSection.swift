import SwiftUI

/// The language of Blitztext's own texts, in Settings > Allgemein. Each choice carries its
/// own name ("Deutsch", "English"), so it can be found in either language.
struct UILanguageSection: View {
    var body: some View {
        SettingsSection(title: L("Sprache")) {
            SegmentedToggle(
                options: UIText.offered,
                selection: UILanguageChoice.binding,
                label: \.nativeName
            )

            Text("F\u{00FC}r Men\u{00FC}s, Einstellungen und Meldungen. Was du diktierst, bleibt in deiner Sprache.")
                .font(.ui(12))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// The same choice as a small menu, for the header of the setup assistant. `picked` gets the
/// language before and after.
struct UILanguageMenu: View {
    var picked: ((UILanguage, UILanguage) -> Void)?

    var body: some View {
        Menu {
            ForEach(UIText.offered) { language in
                Button {
                    let old = UIText.language
                    UILanguageChoice.binding.wrappedValue = language
                    picked?(old, language)
                } label: {
                    if language == UIText.language {
                        Label(language.nativeName, systemImage: "checkmark")
                    } else {
                        Text(verbatim: language.nativeName)
                    }
                }
            }
        } label: {
            Label(UIText.language.nativeName, systemImage: "globe")
                .font(.ui(12))
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .foregroundStyle(.secondary)
        .help(L("Sprache"))
    }
}

enum UILanguageChoice {
    /// Reads `UIText.language` (views redraw when it changes) and stores a pick for good.
    static var binding: Binding<UILanguage> {
        Binding(
            get: { UIText.language },
            set: { language in
                guard !AppState.isToolRun else {
                    UIText.language = language
                    return
                }
                AppState.uiLanguagePreference.select(language)
            }
        )
    }
}
