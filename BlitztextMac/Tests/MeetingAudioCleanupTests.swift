import CryptoKit
import XCTest

/// Meeting audio that no meeting needs any more goes at launch, on the Mac and now also on the
/// iPhone (`MeetingStore.staleAudio`): recordings without a record, the audio of evaluated
/// meetings and recordings that waited longer than 30 days for an evaluation.
@MainActor
final class MeetingAudioCleanupTests: XCTestCase {
    private var folder: URL!
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let day: TimeInterval = 24 * 60 * 60

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("blitztext-test-meetings-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    private func record(_ status: MeetingRecord.Status, daysAgo: Double, relativeTo date: Date? = nil) -> MeetingRecord {
        MeetingRecord(
            id: UUID(), createdAt: (date ?? now).addingTimeInterval(-daysAgo * day),
            title: "Meeting", duration: 60, status: status
        )
    }

    @discardableResult
    private func recording(_ name: String) throws -> URL {
        let url = folder.appendingPathComponent(name)
        try Data("audio".utf8).write(to: url)
        return url
    }

    private func names(_ urls: [URL]) -> Set<String> {
        Set(urls.map(\.lastPathComponent))
    }

    func testOnlyRecordingsNoMeetingNeedsAreStale() throws {
        let waiting = record(.pending, daysAgo: 2)
        let tooOld = record(.pending, daysAgo: 31)
        let evaluated = record(.done, daysAgo: 1)
        try recording("\(waiting.id.uuidString).wav")
        try recording("\(waiting.id.uuidString)-system.caf")
        try recording("\(tooOld.id.uuidString).wav")
        try recording("\(tooOld.id.uuidString)-system.caf")
        try recording("\(evaluated.id.uuidString).wav")
        try recording("\(UUID().uuidString).wav")
        try recording("notes.json")

        let stale = MeetingStore.staleAudio(in: folder, meetings: [waiting, tooOld, evaluated], now: now)

        XCTAssertEqual(names(stale).count, 4)
        XCTAssertFalse(names(stale).contains("\(waiting.id.uuidString).wav"))
        XCTAssertFalse(names(stale).contains("\(waiting.id.uuidString)-system.caf"))
        XCTAssertTrue(names(stale).contains("\(tooOld.id.uuidString).wav"))
        XCTAssertTrue(names(stale).contains("\(tooOld.id.uuidString)-system.caf"))
        XCTAssertTrue(names(stale).contains("\(evaluated.id.uuidString).wav"))
        XCTAssertFalse(names(stale).contains("notes.json"))
    }

    func testAMeetingWaitingJustUnderThirtyDaysKeepsItsAudio() throws {
        let waiting = record(.pending, daysAgo: 29.9)
        try recording("\(waiting.id.uuidString).wav")
        XCTAssertEqual(MeetingStore.staleAudio(in: folder, meetings: [waiting], now: now), [])
    }

    /// Meetings kept aside as unreadable may own recordings without a known meeting: those stay
    /// as long as the aside file is there, on the iPhone and (hidden) on the Mac.
    func testRecordingsWithoutAMeetingStayWhileMeetingsLieAside() throws {
        let tooOld = record(.pending, daysAgo: 31)
        try recording("\(tooOld.id.uuidString).wav")
        let orphan = try recording("\(UUID().uuidString).wav")
        for aside in ["meetings.json.unreadable-1793610660", ".meetings-pending.unreadable-1793610660"] {
            let asideURL = try recording(aside)
            let stale = MeetingStore.staleAudio(in: folder, meetings: [tooOld], now: now)
            XCTAssertEqual(names(stale), ["\(tooOld.id.uuidString).wav"], aside)
            XCTAssertFalse(names(stale).contains(orphan.lastPathComponent), aside)
            try FileManager.default.removeItem(at: asideURL)
        }
        XCTAssertTrue(names(MeetingStore.staleAudio(in: folder, meetings: [tooOld], now: now)).contains(orphan.lastPathComponent))
    }

    func testAMissingFolderHasNothingStale() {
        let missing = folder.appendingPathComponent("missing", isDirectory: true)
        XCTAssertEqual(MeetingStore.staleAudio(in: missing, meetings: [], now: now), [])
    }

    // MARK: Store at launch (Mac branch, own folder and fake keys)

    private func files(sealWith key: SymmetricKey, openWith openKey: SymmetricKey, keyIsUnavailable: Bool = false) -> SealedStoreFiles {
        SealedStoreFiles(
            mainURL: folder.appendingPathComponent(".meetings"),
            pendingURL: folder.appendingPathComponent(".meetings-pending"),
            seal: { try XCTUnwrap(AES.GCM.seal($0, using: key).combined) },
            sealPending: { try XCTUnwrap(AES.GCM.seal($0, using: key).combined) },
            open: { data in
                guard let box = try? AES.GCM.SealedBox(combined: data) else { return nil }
                return try? AES.GCM.open(box, using: openKey)
            },
            keyIsUnavailable: { keyIsUnavailable },
            migrateLegacy: { _ in }
        )
    }

    func testLaunchDeletesStaleAudioAndKeepsWhatAMeetingNeeds() throws {
        let key = SymmetricKey(size: .bits256)
        let files = files(sealWith: key, openWith: key)
        let waiting = record(.pending, daysAgo: 1, relativeTo: Date())
        let tooOld = record(.pending, daysAgo: 40, relativeTo: Date())
        try files.writeMain([waiting, tooOld])
        let kept = try recording("\(waiting.id.uuidString).wav")
        let expired = try recording("\(tooOld.id.uuidString).wav")
        let orphan = try recording("\(UUID().uuidString).wav")

        _ = MeetingStore(files: files)

        XCTAssertTrue(FileManager.default.fileExists(atPath: kept.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: expired.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: orphan.path))
    }

    /// Meetings this build cannot read are kept aside; their recordings must not look orphaned,
    /// neither at that launch nor at the next one.
    func testRecordingsStayWhenTheMeetingsCannotBeRead() throws {
        let otherKey = SymmetricKey(size: .bits256)
        try files(sealWith: otherKey, openWith: otherKey).writeMain([record(.pending, daysAgo: 1, relativeTo: Date())])
        let audio = try recording("\(UUID().uuidString).wav")
        let ownKey = SymmetricKey(size: .bits256)

        let store = MeetingStore(files: files(sealWith: ownKey, openWith: ownKey))
        XCTAssertEqual(store.meetings, [])
        XCTAssertTrue(FileManager.default.fileExists(atPath: audio.path))

        _ = MeetingStore(files: files(sealWith: ownKey, openWith: ownKey))
        XCTAssertTrue(FileManager.default.fileExists(atPath: audio.path))
    }
}
