import XCTest

/// Whisper Small left in 1.20. Every test works in a folder of its own, never in
/// Application Support.
final class WhisperSmallRetirementTests: XCTestCase {
    private let parakeet = "parakeet-tdt-0.6b-v3"
    private let turbo = "openai_whisper-large-v3-v20240930_turbo_632MB"
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("WhisperSmallRetirementTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    private func makeModel(_ name: String) throws -> URL {
        let model = folder.appendingPathComponent(name, isDirectory: true)
        let weights = model.appendingPathComponent("AudioEncoder.mlmodelc", isDirectory: true)
        try FileManager.default.createDirectory(at: weights, withIntermediateDirectories: true)
        try Data("weights".utf8).write(to: weights.appendingPathComponent("weight.bin"))
        return model
    }

    private func exists(_ url: URL) -> Bool {
        FileManager.default.fileExists(atPath: url.path)
    }

    private func run(_ state: inout WhisperSmallRetirement.State) {
        WhisperSmallRetirement.apply(to: &state, replacement: parakeet, modelsDirectory: folder)
    }

    func testSmallSelectedAndInstalledMovesToParakeetWithNotice() throws {
        let small = try makeModel(WhisperSmallRetirement.modelName)
        let turboFolder = try makeModel(turbo)
        let parakeetFolder = try makeModel(parakeet)
        var state = WhisperSmallRetirement.State(selectedModelName: WhisperSmallRetirement.modelName, isDone: false, showsNotice: false)

        run(&state)

        XCTAssertEqual(state, .init(selectedModelName: parakeet, isDone: true, showsNotice: true))
        XCTAssertFalse(exists(small))
        XCTAssertTrue(exists(turboFolder), "Turbo stays")
        XCTAssertTrue(exists(parakeetFolder), "Parakeet stays")
        XCTAssertTrue(exists(folder), "only the Whisper Small folder goes")
    }

    func testSmallSelectedButNeverDownloadedMovesWithoutNotice() {
        var state = WhisperSmallRetirement.State(selectedModelName: WhisperSmallRetirement.modelName, isDone: false, showsNotice: false)

        run(&state)

        XCTAssertEqual(state, .init(selectedModelName: parakeet, isDone: true, showsNotice: false))
    }

    func testTurboSelectionStaysAndAnUnusedSmallFolderGoes() throws {
        let small = try makeModel(WhisperSmallRetirement.modelName)
        let turboFolder = try makeModel(turbo)
        var state = WhisperSmallRetirement.State(selectedModelName: turbo, isDone: false, showsNotice: false)

        run(&state)

        XCTAssertEqual(state, .init(selectedModelName: turbo, isDone: true, showsNotice: false))
        XCTAssertFalse(exists(small))
        XCTAssertTrue(exists(turboFolder))
    }

    func testParakeetSelectionStays() throws {
        let parakeetFolder = try makeModel(parakeet)
        var state = WhisperSmallRetirement.State(selectedModelName: parakeet, isDone: false, showsNotice: false)

        run(&state)

        XCTAssertEqual(state, .init(selectedModelName: parakeet, isDone: true, showsNotice: false))
        XCTAssertTrue(exists(parakeetFolder))
    }

    func testRunsOnlyOnce() throws {
        var state = WhisperSmallRetirement.State(selectedModelName: WhisperSmallRetirement.modelName, isDone: false, showsNotice: false)
        _ = try makeModel(WhisperSmallRetirement.modelName)
        run(&state)
        state.showsNotice = false

        // An older version could select and download Whisper Small again after a downgrade;
        // the migration does not come back.
        let small = try makeModel(WhisperSmallRetirement.modelName)
        state.selectedModelName = WhisperSmallRetirement.modelName
        run(&state)

        XCTAssertEqual(state, .init(selectedModelName: WhisperSmallRetirement.modelName, isDone: true, showsNotice: false))
        XCTAssertTrue(exists(small))
    }

    func testSelectionWithSurroundingSpacesCounts() {
        var state = WhisperSmallRetirement.State(selectedModelName: " \(WhisperSmallRetirement.modelName)\n", isDone: false, showsNotice: false)

        run(&state)

        XCTAssertEqual(state.selectedModelName, parakeet)
    }
}
