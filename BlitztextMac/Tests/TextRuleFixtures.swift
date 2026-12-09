import XCTest

private struct FixtureGroup: Decodable {
    struct Example: Decodable {
        let input: String
        let expected: String
    }

    enum Rule: String, Decodable {
        case pipeline, numbers, time, email, swiss, terms, stutters, language, paragraphs, fit, appendSpace, fitAndAppend
    }

    let rule: Rule
    let group: String
    let cases: [Example]
    let language: String?
    let terms: [String]?
    let dictionary: [String]?
    let correctTerms: Bool?
    let removeFillers: Bool?
    let replacements: [TermReplacement]?
    let before: String?
    let after: String?
    let selection: String?
    let swiss: Bool?

    func apply(_ input: String) -> String {
        let processor = TranscriptPostProcessor(
            customTerms: terms ?? [], replacements: replacements ?? [],
            correctCustomTerms: correctTerms ?? true, removeFillerWords: removeFillers ?? true,
            language: language ?? "de",
            isDictionaryWord: { dictionary?.contains($0.lowercased()) ?? false },
            swissSpelling: swiss ?? false
        )
        switch rule {
        case .pipeline: return processor.process(input)
        case .numbers: return SpokenNumbers.format(input, language: processor.language)
        case .time: return SpokenTime.format(input, language: processor.language)
        case .email: return SpokenEmailAddress.format(input)
        case .swiss: return SwissSpelling.apply(input)
        case .terms: return TranscriptPostProcessor.applyCustomTerms(
            to: input, customTerms: processor.customTerms, threshold: processor.correctionThreshold
        )
        case .stutters: return TranscriptPostProcessor.collapseStutters(input)
        case .language: return TranscriptPostProcessor.resolvedLanguage(processor.language, for: input)
        case .fit: return InsertionFitter.fit(input, before: before ?? "", after: after ?? "")
        case .appendSpace, .fitAndAppend:
            let field = before.map { FocusedField(textBefore: $0, selectedText: selection ?? "", textAfter: after ?? "") }
            let fitted = rule == .fitAndAppend ? InsertionFitter.fit(input, before: before ?? "", after: after ?? "") : input
            return InsertionFitter.appendingSpaceAtFieldEnd(fitted, field: field)
        case .paragraphs: return TranscriptParagraphService.format(input, language: processor.language)
        }
    }
}

func loadTextFixture<T: Decodable>(_ type: T.Type, _ name: String) throws -> T {
    let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()
    let url = root.appendingPathComponent("shared/text-rules/fixtures/\(name).json")
    return try JSONDecoder().decode(type, from: Data(contentsOf: url))
}

func assertTextFixtures(_ name: String, file: StaticString = #filePath, line: UInt = #line) throws {
    let groups = try loadTextFixture([FixtureGroup].self, name)
    XCTAssertFalse(groups.isEmpty, name, file: file, line: line)
    for group in groups {
        XCTAssertFalse(group.cases.isEmpty, group.group, file: file, line: line)
        for example in group.cases {
            XCTAssertEqual(group.apply(example.input), example.expected, "\(group.group): \(example.input)", file: file, line: line)
        }
    }
}
