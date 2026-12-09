import Foundation

/// The app's language setting for Cohere Transcribe 2.0. Kept free of FluidAudio so the unit
/// tests compile it directly.
enum CohereLanguage {
    /// The 14 languages Cohere Transcribe 2.0 knows (FluidAudio `CohereAsrConfig.Language`).
    static let supported: Set<String> = ["en", "fr", "de", "es", "it", "pt", "nl", "pl", "el", "ar", "ja", "zh", "vi", "ko"]

    /// The code given to the model, or nil to let it detect the language: for the automatic
    /// setting, an empty one, or a language Cohere does not know. A regional code counts as
    /// its language ("de-CH" is German; Swiss spelling is applied afterwards, as for every
    /// model). On German FLEURS a given "de" beat detection, so a set language is passed on.
    static func code(for setting: String) -> String? {
        let code = setting.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !code.isEmpty, code != "auto" else { return nil }
        let base = code.split(whereSeparator: { $0 == "-" || $0 == "_" }).first.map(String.init) ?? code
        return supported.contains(base) ? base : nil
    }
}
