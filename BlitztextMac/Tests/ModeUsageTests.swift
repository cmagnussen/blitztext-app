import XCTest

final class ModeUsageTests: XCTestCase {
    private let builtIn = WorkflowType.builtInMenuCases
    private func own(_ count: Int) -> [WorkflowType] {
        (0..<count).map { .custom("mode-\($0)") }
    }

    func testFourOrFewerModesShowAllWithoutMoreRow() {
        let split = ModeUsage(counts: ["mode-0": 3]).split(builtIn)
        XCTAssertEqual(split.main, builtIn)
        XCTAssertTrue(split.more.isEmpty)
        XCTAssertEqual(ModeUsage().split(Array(builtIn.prefix(3))).main, Array(builtIn.prefix(3)))
    }

    func testOneModeMoreThanFitsShowsInsteadOfMoreRow() {
        let modes = builtIn + own(1)
        let split = ModeUsage().split(modes)
        XCTAssertEqual(split.main, modes)
        XCTAssertTrue(split.more.isEmpty)
    }

    func testNewInstallShowsTheFirstFour() {
        let modes = builtIn + own(8)
        let split = ModeUsage().split(modes)
        XCTAssertEqual(split.main, builtIn)
        XCTAssertEqual(split.more, own(8))
    }

    func testMostUsedComeOnTheMainPageInTheirOrder() {
        let modes = builtIn + own(4)
        let usage = ModeUsage(counts: ["mode-3": 9, "tapTalk": 5, "mode-1": 5, "emojiText": 1])
        let split = usage.split(modes)
        // The rows keep the order of the settings, not the order of the counts.
        XCTAssertEqual(split.main, [.tapTalk, .emojiText, .custom("mode-1"), .custom("mode-3")])
        XCTAssertEqual(split.more, [.textImprover, .dampfAblassen, .custom("mode-0"), .custom("mode-2")])
    }

    func testTiesKeepTheCurrentOrder() {
        let modes = builtIn + own(3)
        let usage = ModeUsage(counts: ["mode-2": 2, "mode-1": 2, "mode-0": 2])
        let split = usage.split(modes)
        XCTAssertEqual(split.main, [.tapTalk] + own(3))
    }

    func testRecordCountsAndDropsDeletedModes() {
        var usage = ModeUsage(counts: ["gone": 7])
        usage.record(.custom("mode-0"), existing: builtIn + own(1))
        usage.record(.custom("mode-0"), existing: builtIn + own(1))
        usage.record(.localTapTalk, existing: builtIn + own(1))
        XCTAssertEqual(usage.counts, ["mode-0": 2, "tapTalk": 1])
        // A mode that is not in the list is not counted.
        usage.record(.custom("unknown"), existing: builtIn)
        XCTAssertEqual(usage.counts, ["tapTalk": 1])
    }

    func testCountsSurviveSaveAndLoad() throws {
        let suite = "ModeUsageTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertEqual(ModeUsage.load(from: defaults), ModeUsage())
        let usage = ModeUsage(counts: ["tapTalk": 3, "mode-0": 1])
        usage.save(to: defaults)
        XCTAssertEqual(ModeUsage.load(from: defaults), usage)
    }
}
