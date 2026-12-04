import Foundation

/// Model downloads from Hugging Face without the user's own Hugging Face token, as far as the
/// libraries allow.
///
/// The libraries behind them look for a token of their own and send it with every request:
/// FluidAudio (Parakeet, speaker detection) in the process environment, swift-transformers
/// (WhisperKit's downloads and tokenizers) in the environment and in the user's Hugging Face
/// folder (`~/.cache/huggingface/token`, `~/.huggingface/token`). The Mac app runs outside the
/// App Sandbox, so a token someone set up for other tools would tie model downloads to their
/// account.
///
/// So: the token variables go at launch (`prepare`); WhisperKit's model download gets an empty
/// token (`noToken`), never nil; and before WhisperKit loads a Whisper tokenizer, Blitztext
/// fetches a missing one without credentials (`ensureTokenizer`, `LocalTokenizerWhisperKit`).
/// Mirrors an administrator configured stay in use (`HF_ENDPOINT`, `REGISTRY_URL`,
/// `MODEL_REGISTRY_URL`).
///
/// What remains (docs/enterprise/datenfluesse.md, N1): swift-transformers reads the token file
/// when WhisperKit loads a tokenizer; WhisperKit's own tokenizer download, with that token,
/// is reached only when Blitztext's fetch failed or the files vanished in between; a strict
/// mirror may refuse the empty `Authorization: Bearer` of the model download.
enum HuggingFaceAccess {
    static let defaultEndpoint = "https://huggingface.co"

    /// Hugging Face, or the mirror in `HF_ENDPOINT` (an http or https address).
    static var endpoint: String {
        endpoint(environment: ProcessInfo.processInfo.environment)
    }

    static func endpoint(environment: [String: String]) -> String {
        guard let value = environment["HF_ENDPOINT"]?.trimmingCharacters(in: .whitespacesAndNewlines),
              let url = URL(string: value), let scheme = url.scheme?.lowercased(),
              ["http", "https"].contains(scheme), url.host != nil else { return defaultEndpoint }
        return value.hasSuffix("/") ? String(value.dropLast()) : value
    }

    /// For swift-transformers clients: empty, so they look for no token (nil would read the
    /// environment and `~/.cache/huggingface/token`). A download then sends an empty
    /// `Authorization: Bearer`, which Hugging Face and its file CDN answer like a request without
    /// one (checked on 2026-11-25); a strict mirror may refuse it.
    static let noToken = ""

    /// Variables the libraries read a token from. Mirror addresses are not among them.
    static let environmentVariables = [
        "HF_TOKEN", "HUGGING_FACE_HUB_TOKEN", "HUGGINGFACEHUB_API_TOKEN",
        "HF_TOKEN_PATH", "HF_HOME",
    ]

    /// Removes `environmentVariables` from this process. Runs once, at launch and again before
    /// every model download or load, so the order of launch steps cannot matter.
    static func prepare() {
        _ = preparedOnce
    }

    private static let preparedOnce: Void = isolate()

    /// - Parameter remove: Tests pass their own; the app removes from the process environment.
    static func isolate(remove: (String) -> Void = { _ = unsetenv($0) }) {
        environmentVariables.forEach(remove)
    }

    // MARK: Whisper tokenizers

    enum TokenizerError: LocalizedError {
        case unavailable

        var errorDescription: String? {
            switch self {
            case .unavailable:
                return String(localized: "Der Tokenizer f\u{00FC}r Whisper fehlt und lie\u{00DF} sich nicht laden. Bitte mit Internetverbindung erneut versuchen.")
            }
        }
    }

    /// The files fetched for a Whisper tokenizer.
    static let tokenizerFiles = ["config.json", "tokenizer.json", "tokenizer_config.json"]

    /// Whisper's sizes: 51864 tokens for the English-only models, 51865 for the multilingual
    /// ones up to large-v2 (large-v1 shares its tokenizer), 51866 from large-v3 on (also both
    /// turbo builds). Unknown combinations fall back to base, like WhisperKit.
    static func tokenizerRepository(vocabularySize: Int, width: Int) -> String {
        let sizes = [384: "tiny", 512: "base", 768: "small", 1024: "medium"]
        switch vocabularySize {
        case 51866:
            return "openai/whisper-large-v3"
        case 51864:
            return "openai/whisper-\(sizes[width] ?? "base").en"
        case 51865:
            return width == 1280 ? "openai/whisper-large-v2" : "openai/whisper-\(sizes[width] ?? "base")"
        default:
            return "openai/whisper-base"
        }
    }

    /// `<base>/models/<repository>`, where a swift-transformers client keeps a repository.
    static func tokenizerFolder(repository: String, in base: URL) -> URL {
        base.appendingPathComponent("models", isDirectory: true)
            .appendingPathComponent(repository, isDirectory: true)
    }

    /// WhisperKit's local search (`ModelUtilities.loadTokenizer` in WhisperKit 0.18): it takes
    /// the first of these folders with a `tokenizer.json` and, if that one does not load,
    /// downloads the tokenizer itself, with the user's token.
    static func tokenizerSearchPaths(repository: String, tokenizerFolder base: URL, modelFolder: URL) -> [URL] {
        [
            tokenizerFolder(repository: repository, in: base),
            base,
            modelFolder,
            tokenizerFolder(repository: repository, in: modelFolder),
        ]
    }

    /// Makes sure the folder WhisperKit will load from holds a tokenizer that loads, so it never
    /// downloads one itself: a usable one already there (also offline, wherever WhisperKit
    /// looks) is kept; otherwise the files are fetched without credentials into the first
    /// search path and checked again. Throws when there is still none: then Whisper does not
    /// load rather than load with the user's token.
    /// - Parameters:
    ///   - isUsable: Whether a folder's tokenizer loads with WhisperKit's parser.
    ///   - fetch: Fetches the files into the given folder.
    static func ensureTokenizer(
        repository: String,
        tokenizerFolder base: URL,
        modelFolder: URL,
        isUsable: (URL) async -> Bool,
        fetch: (URL) async throws -> Void
    ) async throws {
        let paths = tokenizerSearchPaths(repository: repository, tokenizerFolder: base, modelFolder: modelFolder)
        func firstFound() -> URL? {
            paths.first { FileManager.default.fileExists(atPath: $0.appendingPathComponent("tokenizer.json").path) }
        }
        if let found = firstFound(), await isUsable(found) { return }
        do {
            try await fetch(paths[0])
        } catch {
            throw TokenizerError.unavailable
        }
        guard let found = firstFound(), found == paths[0], await isUsable(found) else {
            throw TokenizerError.unavailable
        }
    }

    /// Downloads the tokenizer files into `folder` without any credentials (no `Authorization`
    /// header, no cookies), each checked to be JSON before it is written. One deadline for all
    /// files together: a trickling network must not hold the model load, and every dictation
    /// waiting for it, for longer.
    static func fetchTokenizer(
        repository: String,
        into folder: URL,
        session: URLSession? = nil,
        deadline: Duration = .seconds(120)
    ) async throws {
        let session = session ?? URLSession(configuration: .ephemeral)
        try await withThrowingTaskGroup(of: Void.self) { group in
            group.addTask {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                for name in tokenizerFiles {
                    let (data, response) = try await session.data(for: tokenizerRequest(repository: repository, file: name))
                    guard (response as? HTTPURLResponse)?.statusCode == 200,
                          (try? JSONSerialization.jsonObject(with: data)) != nil else {
                        throw URLError(.badServerResponse)
                    }
                    try data.write(to: folder.appendingPathComponent(name), options: .atomic)
                }
            }
            group.addTask {
                try await Task.sleep(for: deadline)
                throw URLError(.timedOut)
            }
            // The first to finish decides; the other is cancelled (a running request with it).
            defer { group.cancelAll() }
            try await group.next()
        }
    }

    static func tokenizerRequest(repository: String, file: String) -> URLRequest {
        var request = URLRequest(url: URL(string: "\(endpoint)/\(repository)/resolve/main/\(file)")!)
        request.httpShouldHandleCookies = false
        return request
    }
}
