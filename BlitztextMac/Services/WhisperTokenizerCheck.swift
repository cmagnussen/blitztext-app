import Foundation
import Hub
import Tokenizers
import WhisperKit

/// WhisperKit that first tries to have its tokenizer on disk, fetched without sign-in.
/// WhisperKit 0.18 picks the tokenizer in `loadTokenizerIfNeeded` from the loaded models
/// (decoder `logitsSize`, encoder `embedSize`) and downloads it, with the user's Hugging Face
/// token if there is one, when the first local one it finds does not load. This override runs
/// at that point with those two values: when the first tokenizer WhisperKit will find is
/// missing or does not load, Blitztext fetches it without any credentials first
/// (`WhisperTokenizerCheck`). Then WhisperKit loads as always. Best effort: if the fetch fails
/// (offline, a mirror without the files), WhisperKit behaves exactly as without this class,
/// so nothing that worked before stops working; only then can its own download still send a
/// token (docs/enterprise/datenfluesse.md, N1).
final class LocalTokenizerWhisperKit: WhisperKit {
    override func loadTokenizerIfNeeded() async throws {
        if tokenizer == nil,
           let vocabulary = textDecoder.logitsSize, let width = audioEncoder.embedSize,
           let modelFolder, let tokenizerFolder {
            try? await WhisperTokenizerCheck.ensure(
                repository: HuggingFaceAccess.tokenizerRepository(vocabularySize: vocabulary, width: width),
                modelFolder: modelFolder,
                tokenizerFolder: tokenizerFolder
            )
        }
        try await super.loadTokenizerIfNeeded()
    }
}

/// Puts a Whisper tokenizer on disk that WhisperKit loads without going online
/// (`HuggingFaceAccess.ensureTokenizer`). The check uses the parser WhisperKit uses for a local
/// tokenizer, with a client that has an empty token and is offline, so it reads no token file
/// and makes no request.
enum WhisperTokenizerCheck {
    static func ensure(repository: String, modelFolder: URL, tokenizerFolder: URL) async throws {
        HuggingFaceAccess.prepare()
        try await HuggingFaceAccess.ensureTokenizer(
            repository: repository,
            tokenizerFolder: tokenizerFolder,
            modelFolder: modelFolder,
            isUsable: isUsable,
            fetch: { try await HuggingFaceAccess.fetchTokenizer(repository: repository, into: $0) }
        )
    }

    /// Whether the tokenizer in `folder` loads the way WhisperKit loads a local one
    /// (`LanguageModelConfigurationFromHub(modelFolder:)`, then `PreTrainedTokenizer`).
    static func isUsable(_ folder: URL) async -> Bool {
        let hub = HubApi(
            downloadBase: folder,
            hfToken: HuggingFaceAccess.noToken,
            endpoint: HuggingFaceAccess.endpoint,
            useOfflineMode: true
        )
        let configuration = LanguageModelConfigurationFromHub(modelFolder: folder, hubApi: hub)
        guard let tokenizerConfig = try? await configuration.tokenizerConfig,
              let tokenizerData = try? await configuration.tokenizerData else { return false }
        return (try? PreTrainedTokenizer(tokenizerConfig: tokenizerConfig, tokenizerData: tokenizerData)) != nil
    }
}
