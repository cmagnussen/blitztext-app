import XCTest

/// Where Nano lies and how the earlier export gives way to the pinned one (both apps share
/// `CohereNanoInstall`). Sparse files of the right size stand in for the model files, so no
/// test writes 530 MB.
final class CohereNanoInstallTests: XCTestCase {
    private var root: URL!
    private var install: CohereNanoInstall!
    private var earlier: URL!
    private var earlierFolder: URL!
    private var leftover: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("nano-install-\(UUID().uuidString)", isDirectory: true)
        // The Mac layout: the earlier export in FluidAudio's folder, the pinned one under `nano`.
        earlierFolder = root.appendingPathComponent("cohere-transcribe-2.0-nano", isDirectory: true)
        earlier = earlierFolder.appendingPathComponent("q8", isDirectory: true)
        leftover = root.appendingPathComponent("download/cohere-transcribe-2.0-nano", isDirectory: true)
        install = CohereNanoInstall(
            parent: root.appendingPathComponent("nano", isDirectory: true),
            previous: [.init(files: earlier, folder: earlierFolder)],
            leftovers: [leftover]
        )
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: root)
    }

    private func place(_ files: [CohereNanoFiles.File], in directory: URL) throws {
        for file in files {
            let url = directory.appendingPathComponent(file.path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            FileManager.default.createFile(atPath: url.path, contents: nil)
            let handle = try FileHandle(forWritingTo: url)
            try handle.truncate(atOffset: UInt64(file.size))
            try handle.close()
        }
    }

    func testPinnedExportIsTheFixedOne() {
        XCTAssertEqual(CohereNanoFiles.revision.count, 40, "a full commit hash, never a branch")
        XCTAssertNotEqual(CohereNanoFiles.revision, CohereNanoFiles.previousRevision)
        let paths = Set(CohereNanoFiles.files.map(\.path))
        // The `x * x` re-export FluidAudio 0.18.7 loads by default (#1242).
        XCTAssertTrue(paths.contains("cohere_encoder_v3.mlmodelc/weights/weight.bin"))
        XCTAssertTrue(paths.contains("cohere_decoder_cache_external_v4.mlmodelc/weights/weight.bin"))
        XCTAssertTrue(paths.contains("vocab.json"))
        // No word timestamp files: dictation does not use them.
        XCTAssertFalse(paths.contains { $0.contains("alignment") })
        XCTAssertEqual(Double(CohereNanoFiles.totalBytes) / 1_000_000, 530, accuracy: 5)
    }

    func testWeightsComeFromThePreviousExport() {
        // Both weight files and the vocabulary are the same bytes; the graphs are new.
        let reused = CohereNanoFiles.files.filter { CohereNanoFiles.previousFile(sameAs: $0) != nil }
        XCTAssertEqual(Set(reused.map(\.path)), [
            "cohere_encoder_v3.mlmodelc/weights/weight.bin",
            "cohere_decoder_cache_external_v4.mlmodelc/weights/weight.bin",
            "vocab.json",
        ])
        let fetched = CohereNanoFiles.totalBytes - reused.reduce(0) { $0 + $1.size }
        XCTAssertLessThan(fetched, 2_000_000, "an upgrade downloads only the graphs")
    }

    func testNothingInstalled() {
        XCTAssertNil(install.installed)
        XCTAssertNil(install.installedDirectory)
        XCTAssertFalse(install.needsUpgrade)
        XCTAssertNil(install.previousCopy(of: CohereNanoFiles.files.last!))
    }

    func testEarlierExportKeepsWorkingUntilReplaced() throws {
        try place(CohereNanoFiles.previousFiles, in: earlier)
        XCTAssertEqual(install.installed, .previous(earlier))
        XCTAssertEqual(install.installedDirectory, earlier)
        XCTAssertTrue(install.needsUpgrade)
        // Not replaced yet: nothing goes.
        XCTAssertFalse(install.removePreviousIfReplaced())
        XCTAssertTrue(FileManager.default.fileExists(atPath: earlier.path))
    }

    func testIncompleteEarlierExportDoesNotCount() throws {
        try place(Array(CohereNanoFiles.previousFiles.dropLast()), in: earlier)
        XCTAssertNil(install.installed)
    }

    func testWeightsAreCopiedFromTheEarlierExport() throws {
        try place(CohereNanoFiles.previousFiles, in: earlier)
        let encoder = try XCTUnwrap(CohereNanoFiles.files.first { $0.path == "cohere_encoder_v3.mlmodelc/weights/weight.bin" })
        XCTAssertEqual(install.previousCopy(of: encoder), earlier.appendingPathComponent("cohere_encoder.mlmodelc/weights/weight.bin"))
        // A new graph has no twin in the earlier export.
        let graph = try XCTUnwrap(CohereNanoFiles.files.first { $0.path == "cohere_encoder_v3.mlmodelc/model.mil" })
        XCTAssertNil(install.previousCopy(of: graph))
    }

    func testCompleteDownloadReplacesTheEarlierExport() throws {
        try place(CohereNanoFiles.previousFiles, in: earlier)
        try FileManager.default.createDirectory(at: leftover, withIntermediateDirectories: true)
        try place(CohereNanoFiles.files, in: install.stagingDirectory)
        try install.installStaged()
        XCTAssertEqual(install.installed, .current)
        XCTAssertEqual(install.installedDirectory, install.currentDirectory)
        XCTAssertFalse(install.needsUpgrade)
        XCTAssertFalse(FileManager.default.fileExists(atPath: install.stagingDirectory.path))
        // Still there as a fallback until the caller removes it.
        XCTAssertEqual(install.previousDirectory, earlier)
        XCTAssertTrue(install.removePreviousIfReplaced())
        XCTAssertFalse(FileManager.default.fileExists(atPath: earlierFolder.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: leftover.path))
        XCTAssertNil(install.previousDirectory)
        XCTAssertEqual(install.installed, .current)
    }

    func testIncompleteDownloadIsNotInstalled() throws {
        try place(Array(CohereNanoFiles.files.dropLast()), in: install.stagingDirectory)
        XCTAssertThrowsError(try install.installStaged())
        XCTAssertNil(install.installed)
    }

    func testLeftoversGoWithoutTouchingTheModel() throws {
        try place(CohereNanoFiles.previousFiles, in: earlier)
        try FileManager.default.createDirectory(at: leftover, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: install.stagingDirectory, withIntermediateDirectories: true)
        install.removeLeftovers()
        XCTAssertFalse(FileManager.default.fileExists(atPath: leftover.path))
        XCTAssertEqual(install.installed, .previous(earlier))
        // An unfinished download of the pinned export goes on later.
        XCTAssertTrue(FileManager.default.fileExists(atPath: install.stagingDirectory.path))
    }

    func testKeyboardCopyMayHoldEitherExport() throws {
        let copy = root.appendingPathComponent("copy", isDirectory: true)
        XCTAssertFalse(CohereNanoInstall.isComplete(copy))
        try place(CohereNanoFiles.previousFiles, in: copy)
        XCTAssertTrue(CohereNanoInstall.isComplete(copy))
        let other = root.appendingPathComponent("other", isDirectory: true)
        try place(CohereNanoFiles.files, in: other)
        XCTAssertTrue(CohereNanoInstall.isComplete(other))
    }

    func testDownloadAddressIsPinned() throws {
        let file = try XCTUnwrap(CohereNanoFiles.files.first)
        let url = CohereNanoDownload.url(of: file, registry: "https://huggingface.co")
        XCTAssertEqual(
            url.absoluteString,
            "https://huggingface.co/FluidInference/cohere-transcribe-2.0-nano-coreml/resolve/"
                + CohereNanoFiles.revision + "/q8/cohere_decoder_cache_external_v4.mlmodelc/analytics/coremldata.bin"
        )
    }
}
