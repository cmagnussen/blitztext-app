import CryptoKit
import XCTest

/// Kept dictations are sealed (public issue #54). Every test works in a folder of its own,
/// never in Application Support.
final class UnfinishedRecordingsTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("blitztext-test-unfinished-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    /// Stand-in for the file key: reversible, and the plain bytes never appear.
    private static func seal(_ data: Data) -> Data { Data("SEALED".utf8) + Data(data.reversed()) }
    private static func open(_ data: Data) -> Data? {
        guard data.starts(with: Data("SEALED".utf8)) else { return nil }
        return Data(data.dropFirst(6).reversed())
    }

    private func recording(_ text: String = "RIFF voice of the user") throws -> URL {
        let url = folder.appendingPathComponent("recording-\(UUID().uuidString).wav")
        try Data(text.utf8).write(to: url)
        return url
    }

    func testKeptCopyIsSealedPrivateAndOutOfBackups() throws {
        let recording = try recording()
        let kept = try XCTUnwrap(UnfinishedRecordings.writeSealed(
            contentsOf: recording, seconds: 12.34, seal: Self.seal, in: folder.appendingPathComponent("Unfinished")
        ))
        let stored = try Data(contentsOf: kept)
        XCTAssertNil(stored.range(of: Data("voice of the user".utf8)))
        XCTAssertEqual(Self.open(stored), try Data(contentsOf: recording))
        XCTAssertEqual(kept.pathExtension, UnfinishedRecordings.sealedExtension)
        let permissions = try FileManager.default.attributesOfItem(atPath: kept.path)[.posixPermissions] as? NSNumber
        XCTAssertEqual(permissions?.intValue, 0o600)
        XCTAssertEqual(try kept.deletingLastPathComponent().resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup, true)
        // The recording itself is the model's; the copy does not touch it.
        XCTAssertTrue(FileManager.default.fileExists(atPath: recording.path))
    }

    /// A kept recording is sealed with the file key or not kept at all: never with a key
    /// derived from the machine, which any process on this Mac can compute. (The Keychain
    /// question itself is not run here; tests never touch the real Keychain.)
    func testWithoutTheFileKeyNothingIsSealed() throws {
        let audio = Data("RIFF voice of the user".utf8)
        XCTAssertThrowsError(try KeychainService.seal(audio, withKnownKey: nil)) { error in
            guard case KeychainError.keyUnavailable = error else { return XCTFail("unexpected \(error)") }
        }
        let target = folder.appendingPathComponent("Unfinished")
        let kept = UnfinishedRecordings.writeSealed(
            contentsOf: try recording(), seconds: 2, seal: { try KeychainService.seal($0, withKnownKey: nil) }, in: target
        )
        XCTAssertNil(kept)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: target.path), [])
    }

    func testTheFileKeySealsAndOpens() throws {
        let audio = Data("RIFF voice of the user".utf8)
        let key = SymmetricKey(size: .bits256)
        let sealed = try KeychainService.seal(audio, withKnownKey: key)
        XCTAssertNil(sealed.range(of: Data("voice".utf8)))
        XCTAssertEqual(try AES.GCM.open(AES.GCM.SealedBox(combined: sealed), using: key), audio)
    }

    /// Copies an earlier build sealed with the machine key move to the file key in place: same
    /// name (a copy being transcribed again is still the one deleted afterwards), same age,
    /// private, no temporary file left.
    func testMachineKeyCopiesAreResealedInPlaceWithTheirAge() throws {
        let recorded = Date(timeIntervalSince1970: 1_793_610_660)
        let old = try XCTUnwrap(UnfinishedRecordings.writeSealed(
            contentsOf: try recording(), seconds: 42.5, seal: Self.seal, recordedAt: recorded, in: folder
        ))
        let fileKeyCopy = try XCTUnwrap(UnfinishedRecordings.writeSealed(
            contentsOf: try recording(), seconds: 3, seal: { Data("FILEKEY".utf8) + $0 }, in: folder
        ))
        let untouched = try Data(contentsOf: fileKeyCopy)

        UnfinishedRecordings.resealMachineKeyCopies(in: folder) { sealed in
            // Stand-in: only data the machine key opens is resealed.
            Self.open(sealed).map { Data("FILEKEY".utf8) + $0 }
        }

        let names = try FileManager.default.contentsOfDirectory(atPath: folder.path)
            .filter { !$0.hasSuffix(".wav") }.sorted()
        XCTAssertEqual(names, [old.lastPathComponent, fileKeyCopy.lastPathComponent].sorted())
        XCTAssertTrue(try Data(contentsOf: old).starts(with: Data("FILEKEY".utf8)))
        XCTAssertEqual(try Data(contentsOf: fileKeyCopy), untouched)
        let created = try old.resourceValues(forKeys: [.creationDateKey]).creationDate
        XCTAssertEqual(created?.timeIntervalSince1970 ?? 0, recorded.timeIntervalSince1970, accuracy: 1)
        let permissions = try FileManager.default.attributesOfItem(atPath: old.path)[.posixPermissions] as? NSNumber
        XCTAssertEqual(permissions?.intValue, 0o600)
    }

    /// Plain recordings from 1.16.2 to 1.17 that could not be sealed (no file key) still go
    /// after 24 hours, like sealed ones; younger ones stay.
    @MainActor
    func testExpiredPlainAndSealedRecordingsGo() throws {
        let now = Date(timeIntervalSince1970: 1_793_610_660)
        func file(_ name: String, hoursAgo: Double) throws -> URL {
            let url = folder.appendingPathComponent(name)
            try Data("RIFF voice".utf8).write(to: url)
            try FileManager.default.setAttributes([.creationDate: now.addingTimeInterval(-hoursAgo * 3600)], ofItemAtPath: url.path)
            return url
        }
        let oldPlain = try file("recording-old.wav", hoursAgo: 25)
        let oldSealed = try file("dictation-old-10.sealed", hoursAgo: 24.5)
        let freshPlain = try file("recording-fresh.wav", hoursAgo: 2)
        let freshSealed = try file("dictation-fresh-10.sealed", hoursAgo: 23)

        UnfinishedRecordings.removeExpired(now: now, in: folder)

        XCTAssertFalse(FileManager.default.fileExists(atPath: oldPlain.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: oldSealed.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: freshPlain.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: freshSealed.path))
    }

    func testWithoutAFileKeyOldCopiesStayAsTheyAre() throws {
        let old = try XCTUnwrap(UnfinishedRecordings.writeSealed(contentsOf: try recording(), seconds: 1, seal: Self.seal, in: folder))
        let before = try Data(contentsOf: old)
        UnfinishedRecordings.resealMachineKeyCopies(in: folder) { _ in nil }
        XCTAssertEqual(try Data(contentsOf: old), before)
    }

    func testLengthTravelsInTheName() {
        let url = folder.appendingPathComponent(UnfinishedRecordings.fileName(seconds: 134.26))
        XCTAssertEqual(UnfinishedRecordings.seconds(fromName: url), 134.3)
        XCTAssertNil(UnfinishedRecordings.seconds(fromName: folder.appendingPathComponent("snapshot.sealed")))
    }

    func testFailedSealLeavesNothing() throws {
        struct Locked: Error {}
        let target = folder.appendingPathComponent("Unfinished")
        XCTAssertNil(UnfinishedRecordings.writeSealed(contentsOf: try recording(), seconds: 1, seal: { _ in throw Locked() }, in: target))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: target.path), [])
    }

    func testOpenedCopyIsPlainAndPrivate() throws {
        let recording = try recording()
        let kept = try XCTUnwrap(UnfinishedRecordings.writeSealed(contentsOf: recording, seconds: 3, seal: Self.seal, in: folder))
        let item = UnfinishedRecordings.Item(url: kept, recordedAt: Date(), seconds: 3)
        let copy = try XCTUnwrap(UnfinishedRecordings.openedCopy(of: item, open: Self.open, openAsking: { _ in XCTFail("asked the Keychain"); return nil }))
        defer { try? FileManager.default.removeItem(at: copy) }
        XCTAssertEqual(try Data(contentsOf: copy), try Data(contentsOf: recording))
        // The launch cleanup knows the prefix, so a crash leaves no plain copy for long.
        XCTAssertTrue(copy.lastPathComponent.hasPrefix("blitztext-import-"))
        let permissions = try FileManager.default.attributesOfItem(atPath: copy.path)[.posixPermissions] as? NSNumber
        XCTAssertEqual(permissions?.intValue, 0o600)
    }

    func testOpenedCopyNeedsTheKey() throws {
        let kept = try XCTUnwrap(UnfinishedRecordings.writeSealed(contentsOf: try recording(), seconds: 3, seal: Self.seal, in: folder))
        let item = UnfinishedRecordings.Item(url: kept, recordedAt: Date(), seconds: 3)
        XCTAssertNil(UnfinishedRecordings.openedCopy(of: item, open: { _ in nil }, openAsking: { _ in nil }))
    }

    /// Sealed with the file key in an earlier session: only then the Keychain is asked.
    func testOpenedCopyAsksOnlyWhenTheSessionKeysFail() throws {
        let kept = try XCTUnwrap(UnfinishedRecordings.writeSealed(contentsOf: try recording(), seconds: 3, seal: Self.seal, in: folder))
        let item = UnfinishedRecordings.Item(url: kept, recordedAt: Date(), seconds: 3)
        var asked = 0
        let copy = try XCTUnwrap(UnfinishedRecordings.openedCopy(of: item, open: { _ in nil }, openAsking: { asked += 1; return Self.open($0) }))
        defer { try? FileManager.default.removeItem(at: copy) }
        XCTAssertEqual(asked, 1)
    }

    func testSealedFileKeepsTheAgeOfAPlainOne() throws {
        let recorded = Date(timeIntervalSince1970: 1_793_610_660)
        let kept = try XCTUnwrap(UnfinishedRecordings.writeSealed(
            contentsOf: try recording(), seconds: 3, seal: Self.seal, recordedAt: recorded, in: folder
        ))
        let created = try kept.resourceValues(forKeys: [.creationDateKey]).creationDate
        XCTAssertEqual(created?.timeIntervalSince1970 ?? 0, recorded.timeIntervalSince1970, accuracy: 1)
    }
}
