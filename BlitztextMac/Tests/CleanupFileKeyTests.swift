import CryptoKit
import XCTest

/// "Blitztext von diesem Mac entfernen" with local data also deletes the Keychain's file key,
/// but only once every file sealed with it is gone. Fakes only: never the real Keychain or
/// Application Support.
final class CleanupFileKeyTests: XCTestCase {
    private let folder = URL(fileURLWithPath: "/tmp/blitztext-test-cleanup/Blitztext", isDirectory: true)

    private func report(removed: [URL], failed: [URL] = []) -> BlitztextCleanupService.CleanupReport {
        BlitztextCleanupService.CleanupReport(
            removedURLs: removed,
            failedItems: failed.map { BlitztextCleanupService.CleanupItemFailure(url: $0, errorDescription: "busy") },
            knownInstallBundleURLs: []
        )
    }

    func testTheKeyGoesWithTheFiles() {
        var deletes = 0
        let result = BlitztextCleanupService.removingFileKey(after: report(removed: [folder]), sealedFiles: folder) {
            deletes += 1
            return true
        }
        XCTAssertEqual(deletes, 1)
        XCTAssertTrue(result.didSucceedFully)
    }

    /// With the folder still there, its files would never open again without the key.
    func testTheKeyStaysWhileFilesAreLeft() {
        var deletes = 0
        let result = BlitztextCleanupService.removingFileKey(after: report(removed: [], failed: [folder]), sealedFiles: folder) {
            deletes += 1
            return true
        }
        XCTAssertEqual(deletes, 0)
        XCTAssertEqual(result.failedItems.count, 1)
    }

    /// A folder that could not be removed (no permission, a file system error) is no proof that
    /// the sealed files are gone: it is reported and the key stays.
    func testAFailedRemovalKeepsTheKey() {
        let report = BlitztextCleanupService.cleanup(paths: [folder], unregisterLaunchAtLogin: false) { _ in
            throw CocoaError(.fileReadNoPermission)
        }
        XCTAssertEqual(report.removedURLs, [])
        XCTAssertEqual(report.failedItems.map(\.url), [folder])
        var deletes = 0
        _ = BlitztextCleanupService.removingFileKey(after: report, sealedFiles: folder) { deletes += 1; return true }
        XCTAssertEqual(deletes, 0)
    }

    /// Only a confirmed "no such file" counts as already gone, also from the real file system.
    func testOnlyNoSuchFileCountsAsGone() {
        let missing = FileManager.default.temporaryDirectory.appendingPathComponent("blitztext-test-missing-\(UUID().uuidString)")
        let real = BlitztextCleanupService.cleanup(paths: [missing], unregisterLaunchAtLogin: false)
        XCTAssertEqual(real.removedURLs, [missing])
        XCTAssertTrue(real.didSucceedFully)

        let posix = BlitztextCleanupService.cleanup(paths: [folder], unregisterLaunchAtLogin: false) { _ in
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(ENOENT))
        }
        XCTAssertEqual(posix.removedURLs, [folder])
        XCTAssertFalse(BlitztextCleanupService.isNoSuchFile(NSError(domain: NSPOSIXErrorDomain, code: Int(EACCES))))
        XCTAssertFalse(BlitztextCleanupService.isNoSuchFile(CocoaError(.fileReadUnknown)))
    }

    /// After the stores are closed for the cleanup, nothing writes history or meetings back.
    @MainActor
    func testClosedStoresWriteNothingBack() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("blitztext-test-closed-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let key = SymmetricKey(size: .bits256)
        func files(_ name: String) -> SealedStoreFiles {
            SealedStoreFiles(
                mainURL: directory.appendingPathComponent(".\(name)"),
                pendingURL: directory.appendingPathComponent(".\(name)-pending"),
                seal: { try XCTUnwrap(AES.GCM.seal($0, using: key).combined) },
                sealPending: { try XCTUnwrap(AES.GCM.seal($0, using: key).combined) },
                open: { data in (try? AES.GCM.SealedBox(combined: data)).flatMap { try? AES.GCM.open($0, using: key) } },
                keyIsUnavailable: { false },
                migrateLegacy: { _ in }
            )
        }
        let history = TranscriptHistoryStore(retention: .day, files: files("history"))
        let meetings = MeetingStore(files: files("meetings"))
        history.closeForCleanup()
        meetings.closeForCleanup()

        history.add("Nach der Bereinigung", workflow: .tapTalk)
        history.prune()
        XCTAssertFalse(meetings.upsert(MeetingRecord(id: UUID(), createdAt: Date(), title: "Beim Beenden", duration: 60, status: .pending)))

        XCTAssertEqual(history.entries, [])
        XCTAssertEqual(meetings.meetings, [])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path), [])
    }

    /// Sealed data behind a symbolic link: neither the folder, nor the link, nor the key goes,
    /// also when the cleanup runs again, and the message names the real target. Once the data
    /// at the target is gone, the next cleanup removes everything including the key.
    func testRepeatedCleanupKeepsTheKeyWhileLinkedDataExists() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("blitztext-test-link-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: base) }
        let external = base.appendingPathComponent("Volume/Blitztext", isDirectory: true)
        let data = base.appendingPathComponent("Application Support/Blitztext", isDirectory: true)
        try FileManager.default.createDirectory(at: external.appendingPathComponent("Meetings"), withIntermediateDirectories: true)
        try Data("sealed".utf8).write(to: external.appendingPathComponent("Meetings/.meetings"))
        try FileManager.default.createDirectory(at: data.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: data, withDestinationURL: external)
        let caches = base.appendingPathComponent("Caches/Blitztext", isDirectory: true)
        try FileManager.default.createDirectory(at: caches, withIntermediateDirectories: true)

        var deletes = 0
        func cleanUp() -> BlitztextCleanupService.CleanupReport {
            BlitztextCleanupService.removeLocalData(
                paths: [data, caches], dataFolder: data, unregisterLaunchAtLogin: false
            ) { deletes += 1; return true }
        }

        for run in 1...2 {
            let result = cleanUp()
            XCTAssertEqual(deletes, 0, "run \(run)")
            XCTAssertNotNil(BlitztextCleanupService.sealedDataLink(in: data), "run \(run): the link stays")
            XCTAssertTrue(FileManager.default.fileExists(atPath: external.appendingPathComponent("Meetings/.meetings").path))
            XCTAssertFalse(FileManager.default.fileExists(atPath: caches.path), "run \(run): other paths still go")
            let message = try XCTUnwrap(result.failedItems.first?.errorDescription)
            XCTAssertTrue(message.contains("Volume/Blitztext"), message)
        }

        // The data at the target deleted by hand: the link leads nowhere, everything goes.
        try FileManager.default.removeItem(at: external)
        let result = cleanUp()
        XCTAssertEqual(deletes, 1)
        XCTAssertTrue(result.didSucceedFully)
        XCTAssertNil(try? FileManager.default.destinationOfSymbolicLink(atPath: data.path))
    }

    /// A link inside the data folder counts too, the models do not (nothing sealed there).
    func testOnlyLinksToSealedDataCount() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("blitztext-test-link-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: base) }
        let elsewhere = base.appendingPathComponent("external", isDirectory: true)
        let data = base.appendingPathComponent("Blitztext", isDirectory: true)
        try FileManager.default.createDirectory(at: elsewhere, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: data, withIntermediateDirectories: true)

        let meetings = data.appendingPathComponent("Meetings")
        try FileManager.default.createSymbolicLink(at: meetings, withDestinationURL: elsewhere)
        XCTAssertEqual(BlitztextCleanupService.sealedDataLink(in: data)?.link.lastPathComponent, "Meetings")

        try FileManager.default.removeItem(at: meetings)
        try FileManager.default.createSymbolicLink(at: data.appendingPathComponent("models"), withDestinationURL: elsewhere)
        XCTAssertNil(BlitztextCleanupService.sealedDataLink(in: data))
    }

    func testAKeyThatCannotBeDeletedIsReported() {
        let result = BlitztextCleanupService.removingFileKey(after: report(removed: [folder]), sealedFiles: folder) { false }
        XCTAssertFalse(result.didSucceedFully)
        XCTAssertEqual(result.failedItems.map(\.name), ["Schl\u{00FC}sselbund"])
    }
}
