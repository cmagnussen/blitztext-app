import Foundation

/// The speech model Blitztext recommends for this Mac, shown with a star in the menu bar,
/// the settings and the setup assistant. One rule for all three places.
enum SpeechModelRecommendation {
    enum Choice: Equatable {
        case parakeet
        case cohereNano
    }

    /// Parakeet Ultra on every Mac (decision 2026-12-09 after a hand test: the text should be
    /// there right away, and Cohere is clearly slower for fewer errors). Intel Macs only run
    /// Parakeet anyway. Memory is a parameter so a later rule can depend on it.
    static func choice(appleSilicon: Bool, memoryGB: Int) -> Choice {
        guard appleSilicon else { return .parakeet }
        return .parakeet
    }
}
