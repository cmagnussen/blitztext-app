import XCTest

final class LocalizableStringsTests: XCTestCase {
    private func entries() throws -> [(key: String, value: String)] {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .appendingPathComponent("../Resources/en.lproj/Localizable.strings")
            .standardizedFileURL
        let text = try String(contentsOf: url, encoding: .utf8)
        let regex = try NSRegularExpression(pattern: #"^"((?:[^"\\]|\\.)*)"\s*=\s*"((?:[^"\\]|\\.)*)";\s*$"#, options: .anchorsMatchLines)
        let range = NSRange(text.startIndex..., in: text)
        return regex.matches(in: text, range: range).map {
            (String(text[Range($0.range(at: 1), in: text)!]), String(text[Range($0.range(at: 2), in: text)!]))
        }
    }

    private func placeholders(_ text: String) -> [String] {
        let regex = try! NSRegularExpression(pattern: "%(?:@|lld|d|f)")
        return regex.matches(in: text, range: NSRange(text.startIndex..., in: text))
            .map { String(text[Range($0.range, in: text)!]) }
            .sorted()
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
