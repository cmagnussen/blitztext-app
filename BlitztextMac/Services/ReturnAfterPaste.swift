import AppKit
import ApplicationServices
import Carbon.HIToolbox
import OSLog

let returnLogger = Logger(subsystem: "app.blitztext.mac", category: "ReturnAfterPaste")

/// Checks the same focused element before and after the paste. For text fields with
/// incomplete Accessibility text data, also accepts an observed read of the promised paste.
@MainActor
final class ReturnAfterPaste {
    private var task: Task<Void, Never>?
    private var activationObserver: NSObjectProtocol?
    private var focusObserver: AXObserver?
    private var expectedFocus: AXUIElement?
    private let onPendingChange: () -> Void
    private let keyMonitorIsActive: () -> Bool

    init(keyMonitorIsActive: @escaping () -> Bool = { false }, onPendingChange: @escaping () -> Void) {
        self.keyMonitorIsActive = keyMonitorIsActive
        self.onPendingChange = onPendingChange
    }

    var isPending: Bool { task != nil }

    func cancel() {
        let wasPending = isPending
        task?.cancel()
        task = nil
        if let activationObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(activationObserver)
            self.activationObserver = nil
        }
        if let focusObserver {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(focusObserver), .commonModes)
            self.focusObserver = nil
        }
        expectedFocus = nil
        if wasPending { onPendingChange() }
    }

    func paste(
        _ text: String,
        to pid: pid_t,
        bundleID: String?,
        isEnabled: @escaping () -> Bool,
        delivery: @escaping () -> ClipboardPasteService.Delivery?,
        sendPaste: () -> Bool
    ) {
        let ownPID = NSRunningApplication.current.processIdentifier
        let workspace = NSWorkspace.shared
        guard pid != ownPID, workspace.frontmostApplication?.processIdentifier == pid else {
            returnLogger.notice("Return skipped: target was not the frontmost external app")
            _ = sendPaste()
            return
        }
        guard let before = FocusedFieldReader.insertionField(pid: pid, bundleID: bundleID),
              before.field.snapshot != nil || before.field.isTextField else {
            returnLogger.notice("Return skipped: no eligible focused Accessibility field before paste")
            _ = sendPaste()
            return
        }

        activationObserver = workspace.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] notification in
            let activated = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            if activated?.processIdentifier != pid {
                returnLogger.notice("Return skipped: another app became frontmost after paste")
                MainActor.assumeIsolated { self?.cancel() }
            }
        }
        observeFocus(in: pid, expecting: before.element)

        guard sendPaste(), activationObserver != nil else {
            returnLogger.notice("Return skipped: paste shortcut failed or its target changed")
            cancel()
            return
        }

        task = Task { [weak self] in
            // Use the clipboard's minimum hold: even after a read, the target may
            // still be handling the paste.
            try? await Task.sleep(for: .seconds(ClipboardRestoreTimings.standard.minimumHold))
            guard !Task.isCancelled, let self else { return }
            defer { self.cancel() }
            guard workspace.frontmostApplication?.processIdentifier == pid,
                  let after = FocusedFieldReader.insertionField(pid: pid, bundleID: nil),
                  FocusedFieldReader.isStillFocused(before.element, in: pid) else {
                returnLogger.notice("Return skipped: no matching focused Accessibility field after paste")
                return
            }
            // A terminal's screen text cannot confirm the edit; its read of the
            // clipboard can (`confirmedInsertion`).
            let isTerminal = FocusedFieldReader.isTerminal(bundleID)
            Self.postIfInserted(
                text,
                before: isTerminal ? before.field.roleOnly : before.field,
                after: isTerminal ? after.field.roleOnly : after.field,
                sameField: CFEqual(before.element, after.element),
                isEnabled: isEnabled(), delivery: delivery(),
                target: pid, frontmost: workspace.frontmostApplication?.processIdentifier,
                ownPID: ownPID
            ) { target in
                // The text check above takes a moment; the field must still have focus now.
                guard workspace.frontmostApplication?.processIdentifier == target,
                      FocusedFieldReader.isStillFocused(before.element, in: target) else {
                    returnLogger.notice("Return skipped: focus moved during the final check")
                    return
                }
                // Blitztext watches keys only with passive NSEvent monitors, which cannot
                // swallow this event; the state is logged to rule that out in field reports.
                let monitor = self.keyMonitorIsActive()
                Self.postReturn(to: target) { event, pid in
                    returnLogger.notice(
                        "Posting Return \(event.type == .keyDown ? "down" : "up", privacy: .public) via postToPid, flags 0x\(String(event.flags.rawValue, radix: 16), privacy: .public), key monitor active: \(monitor, privacy: .public)"
                    )
                    event.postToPid(pid)
                }
            }
        }
        onPendingChange()
    }

    private func observeFocus(in pid: pid_t, expecting expected: AXUIElement) {
        var observer: AXObserver?
        guard AXObserverCreate(pid, { _, element, notification, context in
            guard let context else { return }
            MainActor.assumeIsolated {
                let waiter = Unmanaged<ReturnAfterPaste>.fromOpaque(context).takeUnretainedValue()
                guard let expected = waiter.expectedFocus else { return }
                let name = notification as String
                guard ReturnAfterPaste.focusNotificationEndsWait(name, element: element, expected: expected) else {
                    returnLogger.notice("Focus notification \(name, privacy: .public) for the pasted field itself; still waiting")
                    return
                }
                returnLogger.notice("Return skipped: Accessibility reported \(name, privacy: .public) away from the pasted field")
                waiter.cancel()
            }
        }, &observer) == .success, let observer else {
            returnLogger.notice("Could not observe focus changes; relying on the final focus check")
            return
        }

        let app = AXUIElementCreateApplication(pid)
        let context = Unmanaged.passUnretained(self).toOpaque()
        expectedFocus = expected
        // Some apps do not implement both notifications. The final focus check also
        // protects those apps and catches a change while reading the field.
        for notification in [kAXFocusedUIElementChangedNotification, kAXFocusedWindowChangedNotification] {
            let result = AXObserverAddNotification(observer, app, notification as CFString, context)
            if result != .success {
                returnLogger.notice("Could not observe \(notification, privacy: .public): AX error \(result.rawValue, privacy: .public)")
            }
        }
        focusObserver = observer
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
    }

    /// Terminal and Chrome post `AXFocusedUIElementChanged` for the field that just received
    /// a paste, without any focus change (measured 2026-12-04: two notifications 20 and
    /// 120 ms after Cmd+V, both for the same element). Only a notification about another
    /// element, or a window change, means the user or the app moved on.
    nonisolated static func focusNotificationEndsWait(
        _ notification: String, element: AXUIElement, expected: AXUIElement
    ) -> Bool {
        notification != kAXFocusedUIElementChangedNotification || !CFEqual(element, expected)
    }

    static func postIfInserted(
        _ text: String,
        before: FocusedFieldReader.InsertionField,
        after: FocusedFieldReader.InsertionField?,
        sameField: Bool,
        isEnabled: Bool,
        delivery: ClipboardPasteService.Delivery?,
        target: pid_t,
        frontmost: pid_t?,
        ownPID: pid_t,
        postReturn: (pid_t) -> Void
    ) {
        guard !Task.isCancelled, isEnabled else {
            returnLogger.notice("Return skipped: dictation cancelled or setting turned off")
            return
        }
        guard target != ownPID, frontmost == target, sameField, let after else {
            returnLogger.notice("Return skipped: target app or field changed")
            return
        }
        guard let delivery else {
            returnLogger.notice("Return skipped: no pasteboard delivery observed")
            return
        }
        let isTextField = before.isTextField && after.isTextField
        let confirmation = confirmedInsertion(text, before: before, after: after, isTextField: isTextField, delivery: delivery)
        guard let confirmation else {
            returnLogger.notice("Return skipped: field edit could not be verified")
            return
        }
        returnLogger.notice("Posting Return, confirmation: \(confirmation.rawValue, privacy: .public)")
        postReturn(target)
    }

    private enum Confirmation: String {
        case textEdit
        case textFieldPasteRead
    }

    private static func confirmedInsertion(
        _ text: String,
        before: FocusedFieldReader.InsertionField,
        after: FocusedFieldReader.InsertionField,
        isTextField: Bool,
        delivery: ClipboardPasteService.Delivery
    ) -> Confirmation? {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        if let original = before.snapshot {
            guard let expected = original.inserting(text) else { return nil }
            if after.snapshot == expected || (isTextField && after.value == expected.value) {
                return .textEdit
            }
            // A readable value that disagrees with the expected edit is stronger
            // evidence than a clipboard read, which could come from another process.
            guard after.value == nil else { return nil }
        }
        guard isTextField, delivery == .read else { return nil }
        if let original = before.value, let actual = after.value {
            guard original != actual, actual.contains(text) else { return nil }
        }
        return .textFieldPasteRead
    }

    static func postReturn(to pid: pid_t, postEvent: (CGEvent, pid_t) -> Void) {
        let key = CGKeyCode(kVK_Return)
        guard let down = CGEvent(keyboardEventSource: nil, virtualKey: key, keyDown: true),
              let up = CGEvent(keyboardEventSource: nil, virtualKey: key, keyDown: false) else {
            returnLogger.error("Could not create the Return key events")
            return
        }
        down.flags = []
        up.flags = []
        postEvent(down, pid)
        postEvent(up, pid)
    }
}
