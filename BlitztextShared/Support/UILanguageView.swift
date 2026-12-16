import Combine
import SwiftUI

/// Tells the SwiftUI roots when the UI language changes, so every window switches at once
/// without a restart.
final class UILanguageModel: ObservableObject {
    static let shared = UILanguageModel()

    @Published private(set) var language: UILanguage = UIText.language
    private var observer: NSObjectProtocol?

    private init() {
        observer = NotificationCenter.default.addObserver(forName: UIText.didChange, object: nil, queue: .main) { [weak self] _ in
            self?.language = UIText.language
        }
    }
}

extension View {
    /// For every SwiftUI root (window, popover, panel): SwiftUI literals such as
    /// `Text("Einstellungen")` and dates shown by SwiftUI follow the UI language set in
    /// Blitztext, not the language of the system.
    func uiLanguage() -> some View {
        modifier(UILanguageRoot())
    }
}

private struct UILanguageRoot: ViewModifier {
    @ObservedObject private var model = UILanguageModel.shared

    func body(content: Content) -> some View {
        content.environment(\.locale, model.language.locale())
    }
}
