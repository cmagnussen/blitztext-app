import Foundation

// Names of mode settings on screen. They live outside ModePrompts.swift, which holds text
// for the model and never goes through `L` (`PromptTextIsNotUITextTests`).

extension TextImprovementSettings.TextTone {
    var displayName: String {
        switch self {
        case .formal: return L("Formell")
        case .neutral: return L("Neutral")
        case .casual: return L("Locker")
        }
    }
}

extension EmojiTextSettings.EmojiDensity {
    var displayName: String {
        switch self {
        case .wenig: return L("Wenig")
        case .mittel: return L("Mittel")
        case .viel: return L("Viel")
        }
    }
}
