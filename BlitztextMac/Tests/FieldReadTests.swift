import ApplicationServices
import XCTest

/// The read of the text around the cursor, with values measured in a Markdown editor
/// (CodeMirror in Electron) on macOS 27.2.1.
final class FieldReadTests: XCTestCase {
    /// AXValue of the note "Erste Zeile mit Satz.\nZweite Zeile endet hier.\n\n- Punkt eins\n- ":
    /// one line break per line, U+200B for an empty line, list markers as their own lines.
    private let editorValue = "Erste Zeile mit Satz.\nZweite Zeile endet hier.\n\u{200B}\n-\n\u{200B} \nPunkt eins\n\u{200B}\n-\n\u{200B} \n"

    func testMarkdownEditorCursorOnANewLineIsUnreadable() {
        // Cursor at the start of the empty third line. The editor counts it without the line
        // breaks (21 + 24 characters) and returns the text before it without them.
        let cursor = CFRange(location: 45, length: 0)
        let reported = "Erste Zeile mit Satz.Zweite Zeile endet hier."

        // Taken from the value alone, the text before the cursor ends in the line above.
        let misread = FocusedFieldReader.around(editorValue, cursor, reportedBefore: nil)
        XCTAssertEqual(misread?.textBefore.suffix(4), "hier")
        XCTAssertEqual(InsertionFitter.fit("Dies ist ein Satz.", before: misread!.textBefore, after: misread!.textAfter).first, " ")

        XCTAssertNil(FocusedFieldReader.around(editorValue, cursor, reportedBefore: reported))
    }

    func testMarkdownEditorFirstLineStaysReadable() {
        // On the first line both counts agree, so "Satz.Satz." still gets its space.
        let cursor = CFRange(location: 21, length: 0)
        let field = FocusedFieldReader.around(editorValue, cursor, reportedBefore: "Erste Zeile mit Satz.")
        XCTAssertEqual(field?.textBefore, "Erste Zeile mit Satz.")
        XCTAssertEqual(InsertionFitter.fit("Dies ist ein Satz.", before: field!.textBefore, after: field!.textAfter), " Dies ist ein Satz.")
    }

    func testFieldThatCountsLineBreaksIsReadable() {
        // A native text view counts the cursor in the same text as its value.
        let value = "Erste Zeile.\nZweite"
        let field = FocusedFieldReader.around(value, CFRange(location: 13, length: 0), reportedBefore: "Erste Zeile.\n")
        XCTAssertEqual(field, FocusedField(textBefore: "Erste Zeile.\n", selectedText: "", textAfter: "Zweite"))
        XCTAssertEqual(InsertionFitter.fit("dies ist ein Satz.", before: field!.textBefore, after: ""), "Dies ist ein Satz.")
    }

    func testOnlyTheLastCharactersBeforeTheCursorAreCompared() {
        let line = String(repeating: "a", count: 100) + " Satz."
        let cursor = CFRange(location: (line as NSString).length, length: 0)
        let tail = String(line.suffix(FocusedFieldReader.offsetCheckLength))
        XCTAssertNotNil(FocusedFieldReader.around(line, cursor, reportedBefore: tail))
        XCTAssertNil(FocusedFieldReader.around(line, cursor, reportedBefore: "x" + tail.dropFirst()))
    }

    func testAppWithoutAnAnswerKeepsTheValue() {
        let field = FocusedFieldReader.around("Satz.", CFRange(location: 5, length: 0), reportedBefore: nil)
        XCTAssertEqual(field?.textBefore, "Satz.")
    }

    func testCursorOutsideTheValueIsUnreadable() {
        XCTAssertNil(FocusedFieldReader.around("Satz.", CFRange(location: 9, length: 0), reportedBefore: nil))
    }
}
