import Foundation
import FluidAudio
import OSLog

private let cohereLogger = Logger(subsystem: "app.blitztext.mac", category: "Recording")

/// Cohere Transcribe 2.0 Nano and 2.0 (Cohere Labs, Apache-2.0) via FluidAudio, as opt-in
/// models for dictation and audio files. Encoder and decoder run on the Neural Engine, so
/// only Apple Silicon gets them. Parakeet Ultra stays the default and keeps meetings: Cohere
/// has no word timestamps in FluidAudio yet, and meetings place every word with a person by
/// its time.
actor CohereTranscriber {
    static let shared = CohereTranscriber()

    /// Apple Silicon only: on Intel the models would run on the processor, far too slowly.
    static var isSupported: Bool {
        #if arch(arm64)
        return true
        #else
        return false
        #endif
    }

    static var offeredModels: [CohereSpeechModel] {
        isSupported ? CohereSpeechModel.allCases : []
    }

    /// Model names of preview builds that are no longer offered (Cohere Transcribe 2, the 2B
    /// model, in 1.20 previews only). A Mac that chose one goes back to Parakeet.
    static let withdrawnModelNames = ["cohere-transcribe-2.0"]

    /// Removes the 2B download of a preview build (about 4.3 GB): its folder under
    /// `models/cohere` and an unfinished download. Nothing else in `models/cohere` is touched.
    static func removeWithdrawnDownloads() {
        let fileManager = FileManager.default
        let folders = [
            parentDirectory.appendingPathComponent(CohereAsrConfig.Model.transcribe2.repo.folderName, isDirectory: true),
            parentDirectory.appendingPathComponent("download", isDirectory: true)
                .appendingPathComponent("cohere-transcribe-2.0", isDirectory: true),
        ]
        for folder in folders where fileManager.fileExists(atPath: folder.path) {
            do {
                try fileManager.removeItem(at: folder)
            } catch {
                cohereLogger.error("Cohere: withdrawn model not removed: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    static func model(named modelName: String) -> CohereSpeechModel? {
        CohereSpeechModel(rawValue: modelName)
    }

    /// One folder per model; FluidAudio names the inner folders after the repo and precision.
    static var parentDirectory: URL {
        AppSupportPaths.localModelsDirectoryURL.appendingPathComponent("cohere", isDirectory: true)
    }

    static func directory(for model: CohereSpeechModel) -> URL {
        parentDirectory.appendingPathComponent(model.repo.folderName, isDirectory: true)
    }

    /// Where a download lands first. An interrupted download resumes in here; only a complete
    /// one moves into place, so a half folder is never loaded.
    private static func stagingParent(for model: CohereSpeechModel) -> URL {
        parentDirectory.appendingPathComponent("download", isDirectory: true)
            .appendingPathComponent(model.rawValue, isDirectory: true)
    }

    static func isInstalled(_ model: CohereSpeechModel) -> Bool {
        CohereSpeechModel.isComplete(directory(for: model))
    }

    private let pipeline = CoherePipeline()
    private var loaded: (model: CohereSpeechModel, models: CoherePipeline.LoadedModels)?
    /// The load in flight, so a second dictation during a slow first load (Core ML compiles
    /// the encoder for the Neural Engine) waits for it instead of loading again.
    private var loadTask: Task<CoherePipeline.LoadedModels, Error>?
    private var loadTaskModel: CohereSpeechModel?
    private var downloadTasks: [CohereSpeechModel: Task<Void, Error>] = [:]

    func isReady(_ model: CohereSpeechModel) -> Bool {
        loaded?.model == model
    }

    func download(_ model: CohereSpeechModel, progressHandler: @escaping @Sendable (Double) -> Void) async throws {
        if let running = downloadTasks[model] {
            return try await running.value
        }
        let task = Task<Void, Error> {
            guard !Self.isInstalled(model) else { return }
            let stagingParent = Self.stagingParent(for: model)
            let staged = stagingParent.appendingPathComponent(model.repo.folderName, isDirectory: true)
            try FileManager.default.createDirectory(at: stagingParent, withIntermediateDirectories: true)
            // FluidAudio takes a token only from the environment, which this empties.
            HuggingFaceAccess.prepare()
            try await ModelHub.download(model.repo, to: stagingParent) { progress in
                // A plain download reports up to 0.5; the second half is the compile step of
                // a load, which comes later.
                let fraction = progress.fractionCompleted * 2
                progressHandler(fraction.isFinite ? min(max(fraction, 0), 1) : 0)
            }
            guard CohereSpeechModel.isComplete(staged) else {
                throw LocalTranscriptionError.downloadedModelInvalid(model.rawValue)
            }
            let target = Self.directory(for: model)
            let fileManager = FileManager.default
            try fileManager.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            if fileManager.fileExists(atPath: target.path) {
                try fileManager.removeItem(at: target)
            }
            try fileManager.moveItem(at: staged, to: target)
            try? fileManager.removeItem(at: stagingParent)
        }
        downloadTasks[model] = task
        defer { downloadTasks[model] = nil }
        try await task.value
        progressHandler(1)
    }

    func prepare(_ model: CohereSpeechModel) async throws {
        _ = try await loadedModels(model)
    }

    /// Frees the loaded model when another model is chosen.
    /// A load still in flight finishes for whoever waits on it but is not kept.
    func unload() {
        loaded = nil
        loadTask = nil
        loadTaskModel = nil
    }

    func transcribe(audioURL: URL, language: String, model: CohereSpeechModel) async throws -> String {
        let models = try await loadedModels(model)
        try Task.checkCancellation()
        let output = try await CohereDictation.transcribe(fileAt: audioURL, models: models, pipeline: pipeline, language: language)
        if output.cappedWindows > 0 {
            cohereLogger.notice("Cohere: \(output.cappedWindows) window(s) ran out of decode room")
        }
        return output.text
    }

    private func loadedModels(_ model: CohereSpeechModel) async throws -> CoherePipeline.LoadedModels {
        if let loaded, loaded.model == model {
            return loaded.models
        }
        if let loadTask, loadTaskModel == model {
            return try await loadTask.value
        }
        let directory = Self.directory(for: model)
        guard Self.isInstalled(model) else {
            throw LocalTranscriptionError.modelMissing(directory)
        }
        // Only one Cohere model in memory: the other one goes before this one loads.
        loaded = nil
        let task = Task<CoherePipeline.LoadedModels, Error> {
            try await CohereDictation.load(from: directory, model: model)
        }
        loadTask = task
        loadTaskModel = model
        defer {
            if loadTask == task {
                loadTask = nil
                loadTaskModel = nil
            }
        }
        let models = try await task.value
        // Kept only if nothing replaced or dropped this load meanwhile (another model, unload).
        if loadTask == task {
            loaded = (model, models)
        }
        return models
    }
}
