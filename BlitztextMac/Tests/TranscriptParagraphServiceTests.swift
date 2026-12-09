import XCTest

/// Ported from the checks in cmagnussen/blitztext-app PR #21.
final class TranscriptParagraphServiceTests: XCTestCase {
    func testSharedCases() throws {
        try assertTextFixtures("TranscriptParagraphService")
    }

    private let sentences = [
        "Heute schreiben wir einen Brief.",
        "Dieser Brief enthält wichtige Informationen.",
        "Wir schicken ihn morgen weiter.",
        "Die Antwort erwarten wir nächste Woche.",
        "Danach planen wir die nächsten Schritte.",
    ]

    private var input: String { sentences.joined(separator: " ") }

    private func format(_ text: String) -> String {
        TranscriptParagraphService.format(text, language: "de")
    }

    func testPreservesWordsAndPunctuation() {
        let large = Array(repeating: input, count: 100).joined(separator: " ")
        XCTAssertEqual(format(large).filter { !$0.isWhitespace }, large.filter { !$0.isWhitespace })
    }
}
