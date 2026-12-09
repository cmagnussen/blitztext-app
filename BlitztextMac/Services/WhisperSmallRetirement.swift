import Foundation

/// Whisper Small left the Mac app in 1.20: Parakeet Ultra is more accurate and faster
/// (`LocalModelRating`). Once per Mac, a Whisper Small selection moves to Parakeet Ultra and
/// the downloaded Whisper Small folder goes. Large v3 Turbo and Parakeet stay untouched.
/// Pure, so the test bundle compiles it without the app.
enum WhisperSmallRetirement {
    /// The folder name WhisperKit downloaded Whisper Small into.
    static let modelName = "openai_whisper-small_216MB"

    struct State: Equatable {
        var selectedModelName: String
        /// The migration ran on this Mac; it never runs again.
        var isDone: Bool
        /// Whisper Small was in use: the menu says once that Parakeet Ultra replaced it.
        var showsNotice: Bool
    }

    /// Switches a Whisper Small selection to `replacement` and deletes only the Whisper Small
    /// folder in `modelsDirectory`. The notice is for people who dictated with Whisper Small:
    /// selected and downloaded. A selection that was never downloaded (the default up to 1.13)
    /// moves without a notice.
    static func apply(
        to state: inout State,
        replacement: String,
        modelsDirectory: URL,
        fileManager: FileManager = .default
    ) {
        guard !state.isDone else { return }
        state.isDone = true

        let folder = modelsDirectory.appendingPathComponent(modelName, isDirectory: true)
        let wasInstalled = fileManager.fileExists(atPath: folder.path)
        if wasInstalled {
            try? fileManager.removeItem(at: folder)
        }

        guard isWhisperSmall(state.selectedModelName) else { return }
        state.selectedModelName = replacement
        if wasInstalled {
            state.showsNotice = true
        }
    }

    static func isWhisperSmall(_ modelName: String) -> Bool {
        modelName.trimmingCharacters(in: .whitespacesAndNewlines) == Self.modelName
    }
}
