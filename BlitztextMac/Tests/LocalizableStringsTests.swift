import XCTest

final class LocalizableStringsTests: XCTestCase {
    private static let entryPattern = #"^"((?:[^"\\]|\\.)*)"\s*=\s*"((?:[^"\\]|\\.)*)";\s*$"#

    private func fileText() throws -> String {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .appendingPathComponent("../Resources/en.lproj/Localizable.strings")
            .standardizedFileURL
        return try String(contentsOf: url, encoding: .utf8)
    }

    private func entries() throws -> [(key: String, value: String)] {
        let text = try fileText()
        let regex = try NSRegularExpression(pattern: Self.entryPattern, options: .anchorsMatchLines)
        let range = NSRange(text.startIndex..., in: text)
        return regex.matches(in: text, range: range).map {
            (String(text[Range($0.range(at: 1), in: text)!]), String(text[Range($0.range(at: 2), in: text)!]))
        }
    }

    private func placeholders(_ text: String) -> [String] {
        let stripped = text.replacingOccurrences(of: "%%", with: "")
        let regex = try! NSRegularExpression(pattern: #"%(?:\d+\$)?[-+ 0#]*\d*(?:\.\d+)?(?:ll|l)?[@dfsuUxX]"#)
        return regex.matches(in: stripped, range: NSRange(stripped.startIndex..., in: stripped))
            .map { String(stripped[Range($0.range, in: stripped)!]) }
            .sorted()
    }

    func testEveryLineIsAnEntry() throws {
        let regex = try NSRegularExpression(pattern: Self.entryPattern)
        for line in try fileText().components(separatedBy: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("//") || trimmed.hasPrefix("/*") || trimmed.hasPrefix("*") { continue }
            XCTAssertNotNil(regex.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)), "Malformed line: \(line)")
        }
    }

    func testNoDuplicateKeys() throws {
        let keys = try entries().map(\.key)
        XCTAssertFalse(keys.isEmpty)
        XCTAssertEqual(keys.count, Set(keys).count, "Duplicate keys in en.lproj/Localizable.strings")
    }

    func testPlaceholdersMatchKey() throws {
        for entry in try entries() {
            XCTAssertEqual(placeholders(entry.key), placeholders(entry.value), "Placeholders differ for key: \(entry.key)")
        }
    }

    func testNoEmptyValues() throws {
        for entry in try entries() {
            XCTAssertFalse(entry.value.trimmingCharacters(in: .whitespaces).isEmpty, "Empty English text for key: \(entry.key)")
        }
    }
}
