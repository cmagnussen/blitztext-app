import Foundation
import FluidAudio
import OSLog

private let cohereLogger = Logger(subsystem: "app.blitztext.mac", category: "Recording")

/// Cohere Transcribe 2.0 Nano and 2.0 (Cohere Labs, Apache-2.0) via FluidAudio, as opt-in
/// models for dictation and audio files. Encoder and decoder run on the Neural Engine, so
/// only Apple Silicon gets them. Parakeet Ultra stays the default and keeps meetings (whether
/// Cohere's word timestamps from FluidAudio 0.18.7 are good enough for them is a later
/// decision).
///
/// Nano downloads the files of one pinned commit, each checked with size and SHA-256
/// (`CohereNanoFiles`, `CohereNanoDownload`), the same way as on the iPhone. Macs with the
/// earlier export from 1.20 (downloaded through FluidAudio into
/// `cohere-transcribe-2.0-nano/q8`) keep it until the new one is there (`upgrade`).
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
    /// `models/cohere` and an unfinished download, and an unfinished Nano download of 1.20.
    /// Nothing else in `models/cohere` is touched.
    static func removeWithdrawnDownloads() {
        nanoInstall.removeLeftovers()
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

    /// Nano: the pinned export in `models/cohere/nano/q8-<commit>`, downloading next to it;
    /// the earlier export of 1.20 where FluidAudio put it, and its unfinished download.
    static var nanoInstall: CohereNanoInstall {
        let earlier = parentDirectory.appendingPathComponent(CohereAsrConfig.Model.transcribe2Nano.repo.folderName, isDirectory: true)
        return CohereNanoInstall(
            parent: parentDirectory.appendingPathComponent("nano", isDirectory: true),
            // FluidAudio's folder is "cohere-transcribe-2.0-nano/q8"; the whole folder goes.
            previous: [.init(files: earlier, folder: earlier.deletingLastPathComponent())],
            leftovers: [
                parentDirectory.appendingPathComponent("download", isDirectory: true)
                    .appendingPathComponent(CohereSpeechModel.nano.rawValue, isDirectory: true),
            ]
        )
    }

    /// The folder in use, or where the pinned export goes before anything is downloaded.
    static func directory(for model: CohereSpeechModel) -> URL {
        switch model {
        case .nano: nanoInstall.installedDirectory ?? nanoInstall.currentDirectory
        }
    }

    static func isInstalled(_ model: CohereSpeechModel) -> Bool {
        switch model {
        case .nano: nanoInstall.installed != nil
        }
    }

    /// The earlier export is in use; `upgrade` replaces it.
    static func needsUpgrade(_ model: CohereSpeechModel) -> Bool {
        switch model {
        case .nano: nanoInstall.needsUpgrade
        }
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
            let install = Self.nanoInstall
            guard install.installed != .current else { return }
            try FileManager.default.createDirectory(at: install.parent, withIntermediateDirectories: true)
            // No token is sent; this also keeps FluidAudio's own downloads anonymous.
            HuggingFaceAccess.prepare()
            try await CohereNanoDownload.run(into: install, registry: ModelRegistry.baseURL, progress: progressHandler)
        }
        downloadTasks[model] = task
        defer { downloadTasks[model] = nil }
        try await task.value
        progressHandler(1)
    }

    func prepare(_ model: CohereSpeechModel) async throws {
        _ = try await loadedModels(model)
    }

    /// Replaces the earlier export with the pinned one (FluidAudio #1242: the earlier one
    /// decodes garbage on some Neural Engines). The weights are copied from the installed
    /// model, so only about 1.5 MB comes from the network. Dictation keeps the earlier files
    /// until the new ones are complete. When Nano is the chosen model (`loadNow`), the new
    /// files load before the earlier ones go; if they do not load, the earlier ones stay.
    func upgrade(_ model: CohereSpeechModel, loadNow: Bool) async throws {
        guard Self.needsUpgrade(model) else { return }
        try await download(model) { _ in }
        unload()
        if loadNow {
            try await prepare(model)
        }
        Self.nanoInstall.removePreviousIfReplaced()
    }

    /// Removes every Cohere download from this Mac (Settings > Modelle): the model in use, an
    /// earlier export, unfinished downloads, everything under `models/cohere`, as "Nano
    /// entfernen" on the iPhone. A download still running (also the background upgrade) is
    /// cancelled and ends first, and the model goes from memory.
    func removeDownloads() async throws {
        let running = Array(downloadTasks.values)
        running.forEach { $0.cancel() }
        for task in running {
            _ = try? await task.value
        }
        unload()
        try SpeechModelRemoval.remove([Self.parentDirectory])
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
