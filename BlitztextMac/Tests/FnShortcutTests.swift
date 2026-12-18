import AppKit
import XCTest

/// fn + Shift + Ctrl starts Blitztext Lokal, which is not in the menu (public issue #89).
@MainActor
final class FnShortcutTests: XCTestCase {
    private func service(_ settings: AppSettings) -> (HotkeyService, () -> [WorkflowType]) {
        let service = HotkeyService()
        addTeardownBlock { @MainActor in service.stop() }
        service.updateCustomHotkeys(settings.resolvedCustomHotkeys)
        service.updateSwitchedOffFnShortcuts(settings.switchedOffFnShortcuts)
        var started: [WorkflowType] = []
        service.onHotkeyEvent = { event in
            if case .down(let type) = event { started.append(type) }
        }
        return (service, { started })
    }

    /// F16 to F20 with all four modifiers: free on any Mac, so registering never fails.
    private static func unusualCombo(_ index: Int) -> KeyCombo {
        let keyCodes: [UInt32] = [106, 64, 79, 80, 90]
        let modifiers: NSEvent.ModifierFlags = [.control, .option, .command, .shift]
        return KeyCombo(keyCode: keyCodes[index], modifierFlags: modifiers.rawValue, keyLabel: "F\(16 + index)")
    }

    private func press(_ flags: NSEvent.ModifierFlags, on service: HotkeyService) {
        service.handleModifierFlags(flags)
        service.handleModifierFlags([])
    }

    func testLocalFnShortcutStaysOnForExistingSettings() throws {
        XCTAssertTrue(AppSettings().usesLocalFnShortcut)
        // settings.json of a version before the switch.
        let old = Data(#"{"hotkeyMode":"hold","customHotkeys":{}}"#.utf8)
        let decoded = try JSONDecoder().decode(AppSettings.self, from: old)
        XCTAssertTrue(decoded.usesLocalFnShortcut)
        XCTAssertEqual(decoded.switchedOffFnShortcuts, [])

        let (service, started) = service(decoded)
        press([.function, .shift, .control], on: service)
        XCTAssertEqual(started(), [.localTapTalk])
    }

    func testSwitchedOffLocalFnShortcutStartsNothing() throws {
        var settings = AppSettings()
        settings.usesLocalFnShortcut = false
        let decoded = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(settings))
        XCTAssertFalse(decoded.usesLocalFnShortcut)
        XCTAssertEqual(decoded.switchedOffFnShortcuts, [.localTapTalk])

        let (service, started) = service(decoded)
        XCTAssertFalse(service.listensToFnCombo(of: .localTapTalk))
        press([.function, .shift, .control], on: service)
        // Not Blitztext either: the keys are fn + Shift + Ctrl, not fn + Shift.
        XCTAssertEqual(started(), [])

        // The other fn shortcuts keep working.
        press([.function, .shift], on: service)
        press([.function, .control], on: service)
        XCTAssertEqual(started(), [.tapTalk, .textImprover])
    }

    func testReplacingAllFourMenuShortcutsLeavesTheLocalOneUntilSwitchedOff() {
        var settings = AppSettings()
        for (index, type) in WorkflowType.builtInMenuCases.enumerated() {
            settings.customHotkeys[type.rawValue] = Self.unusualCombo(index)
        }
        let (replaced, startedReplaced) = service(settings)
        XCTAssertEqual(replaced.failedCustomHotkeys, [], "the test combos must register")
        press([.function, .shift], on: replaced)
        press([.function, .shift, .control], on: replaced)
        // As reported: the four are replaced, the hidden fifth still starts. Now it is
        // shown in Settings with its switch.
        XCTAssertEqual(startedReplaced(), [.localTapTalk])

        settings.usesLocalFnShortcut = false
        let (off, startedOff) = service(settings)
        press([.function, .shift, .control], on: off)
        XCTAssertEqual(startedOff(), [])
    }

    func testOwnShortcutReplacesTheLocalFnShortcut() {
        var settings = AppSettings()
        settings.customHotkeys[WorkflowType.localTapTalk.rawValue] = Self.unusualCombo(4)
        let (service, started) = service(settings)
        XCTAssertFalse(service.listensToFnCombo(of: .localTapTalk))
        press([.function, .shift, .control], on: service)
        XCTAssertEqual(started(), [])
    }
}
