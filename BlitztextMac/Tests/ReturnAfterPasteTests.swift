import ApplicationServices
import Carbon.HIToolbox
import XCTest

final class ReturnAfterPasteTests: XCTestCase {
    private typealias Snapshot = FocusedFieldReader.InsertionSnapshot
    private typealias Field = FocusedFieldReader.InsertionField
    private let before = Snapshot(value: "Hello world!", selection: NSRange(location: 6, length: 5))
    private let after = Snapshot(value: "Hello Mac!", selection: NSRange(location: 9, length: 0))

    @MainActor
    func testPostsOneReturnToTheVerifiedTarget() {
        XCTAssertEqual(postedTargets(after: after), [42])
        XCTAssertEqual(postedTargets(after: after, delivery: .writtenAsPlainText), [42])
    }

    @MainActor
    func testPostsOneUnmodifiedReturnKeyPair() {
        var events: [CGEventType] = []
        ReturnAfterPaste.postReturn(to: 42) { event, pid in
            XCTAssertEqual(pid, 42)
            XCTAssertEqual(event.flags, [])
            XCTAssertEqual(event.getIntegerValueField(.keyboardEventKeycode), Int64(kVK_Return))
            events.append(event.type)
        }
        XCTAssertEqual(events, [.keyDown, .keyUp])
    }

    /// Terminal and Chrome report a focus change for the field that just got the paste.
    /// Treating that as leaving the field skipped every Return (field test 2026-12-04).
    func testFocusNotificationForThePastedFieldKeepsWaiting() {
        let field = AXUIElementCreateApplication(4242)
        let sameField = AXUIElementCreateApplication(4242)
        let otherField = AXUIElementCreateApplication(4343)
        let focusChanged = kAXFocusedUIElementChangedNotification as String
        XCTAssertFalse(ReturnAfterPaste.focusNotificationEndsWait(focusChanged, element: sameField, expected: field))
        XCTAssertTrue(ReturnAfterPaste.focusNotificationEndsWait(focusChanged, element: otherField, expected: field))
        XCTAssertTrue(ReturnAfterPaste.focusNotificationEndsWait(
            kAXFocusedWindowChangedNotification as String, element: sameField, expected: field
        ))
    }

    func testExpectedCursorUsesAccessibilityUTF16Offsets() {
        let before = Snapshot(value: "🙂 world!", selection: NSRange(location: 3, length: 5))
        let expected = Snapshot(value: "🙂 🌊!", selection: NSRange(location: 5, length: 0))
        XCTAssertEqual(before.inserting("🌊"), expected)
    }

    @MainActor
    func testSkipsIneligibleOrUnverifiedPastes() {
        XCTAssertEqual(postedTargets(after: after, enabled: false), [])
        XCTAssertEqual(postedTargets(after: after, delivery: nil), [])
        XCTAssertEqual(postedTargets(after: nil), [])
        XCTAssertEqual(postedTargets(after: before), [])
        XCTAssertEqual(postedTargets(after: after, text: " \n"), [])
        XCTAssertEqual(
            postedTargets(after: Snapshot(value: before.value, selection: NSRange(location: 11, length: 0)), text: "world"), []
        )
        XCTAssertEqual(postedTargets(after: after, sameField: false), [])
        XCTAssertEqual(postedTargets(after: after, frontmost: 43), [])
        XCTAssertEqual(postedTargets(after: after, frontmost: nil), [])
        XCTAssertEqual(postedTargets(after: after, ownPID: 42), [])
    }

    @MainActor
    func testTextFieldCanUseClipboardReadWhenAccessibilityTextIsUnavailable() {
        let unreadable = Field(value: nil, selection: nil, role: kAXTextFieldRole)
        let webArea = Field(value: nil, selection: nil, role: "AXWebArea")
        XCTAssertEqual(postedTargets(from: unreadable, to: unreadable), [42])
        XCTAssertEqual(postedTargets(from: webArea, to: webArea), [])
        XCTAssertEqual(postedTargets(from: unreadable, to: unreadable, delivery: .writtenAsPlainText), [])
        XCTAssertEqual(postedTargets(from: unreadable, to: unreadable, sameField: false), [])
        XCTAssertEqual(postedTargets(from: unreadable, to: unreadable, frontmost: 43), [])
        XCTAssertEqual(postedTargets(from: unreadable, to: unreadable, text: " "), [])
    }

    @MainActor
    func testTextFieldCanVerifyAValueWithoutTheUpdatedCursor() {
        let original = Field(value: before.value, selection: before.selection, role: kAXTextAreaRole)
        let changed = Field(value: after.value, selection: nil, role: kAXTextAreaRole)
        let unchanged = Field(value: before.value, selection: nil, role: kAXTextAreaRole)
        XCTAssertEqual(postedTargets(from: original, to: changed), [42])
        XCTAssertEqual(postedTargets(from: original, to: unchanged), [])
        XCTAssertEqual(postedTargets(from: unchanged, to: unchanged), [])
    }

    /// Ghostty exposes the whole screen as one text area with the caret at 0, so the
    /// screen text never shows the expected edit (field test 2026-12-10).
    @MainActor
    func testTerminalScreenTextIsLeftToTheClipboardRead() {
        let screenBefore = Field(value: "~ $ ", selection: NSRange(location: 0, length: 0), role: kAXTextAreaRole)
        let screenAfter = Field(value: "~ $ Mac", selection: NSRange(location: 0, length: 0), role: kAXTextAreaRole)
        XCTAssertEqual(postedTargets(from: screenBefore, to: screenAfter), [])
        XCTAssertEqual(postedTargets(from: screenBefore.roleOnly, to: screenAfter.roleOnly), [42])
        XCTAssertEqual(postedTargets(from: screenBefore.roleOnly, to: screenAfter.roleOnly, delivery: .writtenAsPlainText), [])
        XCTAssertEqual(postedTargets(from: screenBefore.roleOnly, to: screenAfter.roleOnly, sameField: false), [])
        XCTAssertTrue(FocusedFieldReader.isTerminal("com.mitchellh.ghostty"))
        XCTAssertTrue(FocusedFieldReader.isTerminal("com.apple.Terminal"))
        XCTAssertFalse(FocusedFieldReader.isTerminal("com.google.Chrome"))
        XCTAssertFalse(FocusedFieldReader.isTerminal(nil))
    }

    @MainActor
    func testCancelledTaskSkipsReturn() async {
        let task = Task { @MainActor in
            self.postedTargets(after: self.after)
        }
        task.cancel()
        let targets = await task.value
        XCTAssertEqual(targets, [])
    }

    @MainActor
    private func postedTargets(
        after: Snapshot?,
        text: String = "Mac",
        sameField: Bool = true,
        enabled: Bool = true,
        delivery: ClipboardPasteService.Delivery? = .read,
        frontmost: pid_t? = 42,
        ownPID: pid_t = 1
    ) -> [pid_t] {
        postedTargets(
            from: field(before), to: after.map(field), delivery: delivery,
            sameField: sameField, enabled: enabled, frontmost: frontmost, ownPID: ownPID, text: text
        )
    }

    private func field(_ snapshot: Snapshot) -> Field {
        Field(value: snapshot.value, selection: snapshot.selection, role: kAXTextFieldRole)
    }

    @MainActor
    private func postedTargets(
        from before: Field,
        to after: Field?,
        delivery: ClipboardPasteService.Delivery? = .read,
        sameField: Bool = true,
        enabled: Bool = true,
        frontmost: pid_t? = 42,
        ownPID: pid_t = 1,
        text: String = "Mac"
    ) -> [pid_t] {
        var targets: [pid_t] = []
        ReturnAfterPaste.postIfInserted(
            text, before: before, after: after, sameField: sameField,
            isEnabled: enabled, delivery: delivery,
            target: 42, frontmost: frontmost, ownPID: ownPID
        ) { targets.append($0) }
        return targets
    }
}
