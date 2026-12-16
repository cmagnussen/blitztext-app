import XCTest

/// Removing a downloaded speech model in Settings > Modelle: Parakeet stays, nothing goes while
/// a model downloads or transcribes or Parakeet is missing, and a removed selected model hands
/// dictation to Parakeet.
final class SpeechModelRemovalTests: XCTestCase {
    private let parakeet = "parakeet-tdt-0.6b-v3"
    private let whisper = "openai_whisper-large-v3-v20240930_626MB"
    private let whisperFast = "openai_whisper-large-v3-v20240930_turbo_632MB"
    private let nano = "cohere-transcribe-2.0-nano"

    private let idle = SpeechModelRemoval.Situation(parakeetInstalled: true, isDownloading: false, isTranscribing: false, isRemoving: false)

    private func block(_ model: String, _ change: (inout SpeechModelRemoval.Situation) -> Void = { _ in }) -> SpeechModelRemoval.Block? {
        var situation = idle
        change(&situation)
        return SpeechModelRemoval.block(removing: model, parakeetModelName: parakeet, in: situation)
    }

    func testWhisperAndNanoCanGoParakeetStays() {
        XCTAssertNil(block(whisper))
        XCTAssertNil(block(whisperFast))
        XCTAssertNil(block(nano))
        XCTAssertEqual(block(parakeet), .isDefault)
        XCTAssertEqual(block(parakeet) { $0.parakeetInstalled = false }, .isDefault)
    }

    func testNothingGoesWithoutParakeet() {
        // Parakeet missing: the model to remove may be the only one left to dictate with.
        XCTAssertEqual(block(whisper) { $0.parakeetInstalled = false }, .needsParakeet)
        XCTAssertEqual(block(nano) { $0.parakeetInstalled = false }, .needsParakeet)
    }

    func testNothingGoesWhileADownloadOrTranscriptionRuns() {
        XCTAssertEqual(block(whisper) { $0.isDownloading = true }, .downloading)
        XCTAssertEqual(block(nano) { $0.isTranscribing = true }, .transcribing)
        XCTAssertEqual(block(nano) { $0.isRemoving = true }, .removing)
        XCTAssertEqual(block(whisper) { $0.isDownloading = true; $0.parakeetInstalled = false }, .downloading)
    }

    func testRemovingTheSelectedModelSwitchesToParakeet() {
        XCTAssertEqual(SpeechModelRemoval.selection(afterRemoving: nano, selected: nano, parakeetModelName: parakeet), parakeet)
        XCTAssertEqual(SpeechModelRemoval.selection(afterRemoving: whisper, selected: whisper, parakeetModelName: parakeet), parakeet)
        // Another model in use stays in use.
        XCTAssertEqual(SpeechModelRemoval.selection(afterRemoving: nano, selected: whisper, parakeetModelName: parakeet), whisper)
        XCTAssertEqual(SpeechModelRemoval.selection(afterRemoving: whisper, selected: parakeet, parakeetModelName: parakeet), parakeet)
    }

    func testConfirmationSaysWhatHappens() {
        XCTAssertEqual(
            SpeechModelRemoval.confirmation(displayName: "Cohere Transcribe 2 Nano", bytes: 530_000_000, isSelected: true, parakeet: "Parakeet Ultra"),
            "Gibt 530 MB auf diesem Mac frei. Diktate nutzen danach Parakeet Ultra. Du kannst Cohere Transcribe 2 Nano später wieder laden."
        )
        XCTAssertEqual(
            SpeechModelRemoval.confirmation(displayName: "Whisper Large v3 Turbo", bytes: nil, isSelected: false, parakeet: "Parakeet Ultra"),
            "Du kannst Whisper Large v3 Turbo später wieder laden."
        )
        XCTAssertEqual(SpeechModelRemoval.Block.needsParakeet.message(parakeet: "Parakeet Ultra"),
                       "Erst Parakeet Ultra laden, dann lassen sich andere Modelle entfernen.")
    }

    func testFormatsSizesLikeTheFinder() {
        XCTAssertEqual(SpeechModelRemoval.formattedSize(626_000_000), "626 MB")
        XCTAssertEqual(SpeechModelRemoval.formattedSize(4_260_000_000), "4,3 GB")
        XCTAssertEqual(SpeechModelRemoval.formattedSize(999_600_000), "1,0 GB")
        XCTAssertEqual(SpeechModelRemoval.formattedSize(1_000), "1 MB")
    }

    // MARK: - Files

    private func temporaryFolder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("SpeechModelRemovalTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    private func write(_ bytes: Int, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 7, count: bytes).write(to: url)
    }

    func testMeasuresAndRemovesOnlyTheModelFolders() throws {
        let models = try temporaryFolder()
        let whisperFolder = models.appendingPathComponent("whisperkit/\(whisper)", isDirectory: true)
        let cohere = models.appendingPathComponent("cohere", isDirectory: true)
        let parakeetFolder = models.appendingPathComponent("parakeet", isDirectory: true)
        try write(100_000, to: whisperFolder.appendingPathComponent("AudioEncoder.mlmodelc/weights/weight.bin"))
        try write(50_000, to: cohere.appendingPathComponent("nano/q8-98f452ae/encoder.bin"))
        try write(20_000, to: cohere.appendingPathComponent("cohere-transcribe-2.0-nano/q8/encoder.bin"))
        try write(10_000, to: parakeetFolder.appendingPathComponent("model.bin"))

        let cohereBytes = try XCTUnwrap(SpeechModelRemoval.size(of: [cohere]))
        XCTAssertGreaterThanOrEqual(cohereBytes, 70_000)
        XCTAssertNil(SpeechModelRemoval.size(of: [models.appendingPathComponent("missing")]))

        try SpeechModelRemoval.remove([cohere])
        XCTAssertFalse(FileManager.default.fileExists(atPath: cohere.path))
        try SpeechModelRemoval.remove([whisperFolder])
        XCTAssertFalse(FileManager.default.fileExists(atPath: whisperFolder.path))
        // Parakeet and the folders around the models stay.
        XCTAssertTrue(FileManager.default.fileExists(atPath: parakeetFolder.appendingPathComponent("model.bin").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: models.appendingPathComponent("whisperkit").path))
        // Removing again: nothing there counts as removed.
        XCTAssertNoThrow(try SpeechModelRemoval.remove([cohere, whisperFolder]))
    }

    func testReportsAFolderThatStays() throws {
        let models = try temporaryFolder()
        let locked = models.appendingPathComponent("locked", isDirectory: true)
        try write(10, to: locked.appendingPathComponent("inner/file.bin"))
        // A folder without write permission keeps its content.
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: locked.appendingPathComponent("inner").path)
        addTeardownBlock {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked.appendingPathComponent("inner").path)
        }
        XCTAssertThrowsError(try SpeechModelRemoval.remove([locked])) { error in
            XCTAssertEqual(error as? SpeechModelRemoval.Failure, .leftBehind)
        }
    }
}
