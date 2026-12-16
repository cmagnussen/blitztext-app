import XCTest

/// Text for language models and text matched against transcripts must never follow the UI
/// language: switching Blitztext to English must not change what a mode writes. These files
/// hold only such text, so none of them may look anything up in a String Catalog.
final class PromptTextIsNotUITextTests: XCTestCase {
    private static let promptFiles = [
        "BlitztextShared/AI/ModePrompts.swift",
        "BlitztextShared/AI/PromptLanguage.swift",
        "BlitztextShared/AI/InventedDeadlineFilter.swift",
        "BlitztextShared/Meeting/MeetingSummarizer.swift",
        "BlitztextShared/Transcription/HallucinationFilter.swift",
        "BlitztextShared/Transcription/WhisperOutput.swift",
        "BlitztextShared/Transcription/SpokenNumbers.swift",
        "BlitztextShared/Transcription/SpokenTime.swift",
        "BlitztextShared/Transcription/SpokenEmailAddress.swift",
        "BlitztextShared/Transcription/CohereOutput.swift",
        "BlitztextMac/Services/TranscriptPostProcessor.swift",
    ]

    /// `L(` on its own (not `URL(`), and Foundation's lookups.
    private static let lookup = try! NSRegularExpression(
        pattern: #"(?<![A-Za-z0-9_])L\(|String\(localized:|NSLocalizedString\(|LocalizedStringResource\("#
    )

    func testPromptFilesUseNoCatalogLookups() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // Tests
            .deletingLastPathComponent() // BlitztextMac
            .deletingLastPathComponent() // repository
        for file in Self.promptFiles {
            let source = try String(contentsOf: root.appendingPathComponent(file), encoding: .utf8)
            let found = Self.lookup.firstMatch(in: source, range: NSRange(source.startIndex..., in: source))
            XCTAssertNil(found, "\(file) looks up UI text; prompt text must not follow the UI language")
        }
    }

    func testSwissRulesForTheModelStayGerman() {
        let language = UIText.language
        defer { UIText.language = language }
        UIText.language = .english
        XCTAssertTrue(SwissSpelling.modelInstruction.hasPrefix("Schweizer Rechtschreibung"))
    }
}
