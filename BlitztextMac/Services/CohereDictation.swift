import Foundation
import FluidAudio

/// Cohere Transcribe 2.0 (Apache-2.0) through FluidAudio's `CoherePipeline`, the part that does
/// not depend on the app: which checkpoint, which language, how long audio is cut. An internal
/// benchmark compiles this file unchanged, so the numbers it reports come from the same calls
/// the app makes.
enum CohereSpeechModel: String, CaseIterable, Sendable {
    /// 450M parameters, INT8 encoder and FP16 decoder, about 530 MB. The 2B model was
    /// measured too (`docs/benchmarks/speech-models/README.md`) but is not offered: on a hand
    /// test it felt clearly slower than Parakeet for a small gain.
    case nano = "cohere-transcribe-2.0-nano"

    var checkpoint: CohereAsrConfig.Model {
        switch self {
        case .nano: return .transcribe2Nano
        }
    }

    var repo: Repo { checkpoint.repo }

    var displayName: String {
        switch self {
        case .nano: return "Cohere Transcribe 2 Nano"
        }
    }

    var modelPageURL: URL {
        switch self {
        case .nano: return URL(string: "https://huggingface.co/CohereLabs/cohere-transcribe-2.0-nano")!
        }
    }

    /// Shown under the bars, as Markdown. Apache 2.0 asks for no credit in the app; the line
    /// says where the model comes from. That meetings keep Parakeet says the settings page.
    var attribution: String {
        "\(displayName) von Cohere Labs, [Apache 2.0](https://www.apache.org/licenses/LICENSE-2.0), via FluidAudio."
    }

    /// The files `CoherePipeline.loadModels` reads; all 2.0 repos ship the same names.
    static let requiredFiles = [
        ModelNames.CohereTranscribe.encoderCompiledFile,
        ModelNames.CohereTranscribe.decoderCacheExternalV3CompiledFile,
        ModelNames.CohereTranscribe.vocab,
    ]

    /// Every file is there and complete (no half downloaded weights).
    static func isComplete(_ directory: URL) -> Bool {
        requiredFiles.allSatisfy { FileManager.default.fileExists(atPath: directory.appendingPathComponent($0).path) }
            && CompiledModelCheck.isComplete(directory)
    }
}

enum CohereDictation {
    /// Fillers and repetitions dropped, as the model does it upstream. Blitztext's own filler
    /// removal still runs afterwards, as for every model.
    static let transcriptMode: CohereAsrConfig.TranscriptMode = .clean

    /// Audio over one 35 s window is cut at pauses into pieces of at most 20 s. A 35 s window
    /// of dense speech can fill the decoder's 256-slot cache, and the rest of the window is
    /// then dropped without an error; FluidAudio documents this cut as the way around it.
    /// Audio up to 35 s is always one window.
    static let chunking: CoherePipeline.ChunkingMode = .pauseAligned(maxSeconds: 20)

    /// The app's language setting for Cohere (`CohereLanguage`): nil lets the model detect it.
    static func language(for setting: String) -> CohereAsrConfig.Language? {
        CohereLanguage.code(for: setting).flatMap(CohereAsrConfig.Language.init(rawValue:))
    }

    /// Encoder and decoder on the Neural Engine (FluidAudio's default): on the GPU the
    /// encoder costs gigabytes more memory.
    static func load(from directory: URL, model: CohereSpeechModel) async throws -> CoherePipeline.LoadedModels {
        try await CoherePipeline.loadModels(
            encoderDir: directory, decoderDir: directory, vocabDir: directory, model: model.checkpoint)
    }

    struct Output: Sendable {
        let text: String
        /// Windows that ran out of decode room; their end may be missing.
        let cappedWindows: Int
    }

    /// Reads any audio file FluidAudio can convert (the app hands it 16 kHz WAV) and returns
    /// the transcript. Honours task cancellation between decode steps. `chunking` is only
    /// changed by the bench, to compare cuts.
    static func transcribe(
        fileAt url: URL, models: CoherePipeline.LoadedModels, pipeline: CoherePipeline, language: String,
        chunking: CoherePipeline.ChunkingMode = chunking
    ) async throws -> Output {
        let samples = try AudioConverter().resampleAudioFile(url)
        try Task.checkCancellation()
        guard !samples.isEmpty else { return Output(text: "", cappedWindows: 0) }
        let result = try await pipeline.transcribeLong(
            audio: samples, models: models, language: Self.language(for: language),
            transcriptMode: transcriptMode, chunking: chunking)
        return Output(text: result.text.trimmingCharacters(in: .whitespacesAndNewlines), cappedWindows: result.cappedWindows)
    }
}
