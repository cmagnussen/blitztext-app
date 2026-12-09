import XCTest

final class PressReturnSettingsTests: XCTestCase {
    private struct OldSettings: Decodable {
        var app: AppSettings
    }

    func testEveryModeDefaultsToOff() {
        let settings = AppSettings()
        for type in WorkflowType.builtIn + [.custom("custom-example")] {
            XCTAssertFalse(settings.pressesReturn(for: type))
        }
    }

    func testOldSettingsWithAnExistingModeDecodeAsOff() throws {
        let json = """
        {"app":{"hotkeyMode":"toggle","customModes":[
          {"id":"custom-example","name":"Example","icon":"wand.and.stars","prompt":""}
        ]}}
        """
        let old = try JSONDecoder().decode(OldSettings.self, from: Data(json.utf8)).app
        XCTAssertEqual(old.hotkeyMode, .toggle)
        XCTAssertNotNil(old.customMode(id: "custom-example"))
        for type in WorkflowType.builtIn + [.custom("custom-example")] {
            XCTAssertFalse(old.pressesReturn(for: type))
        }
    }

    func testOptInRoundTripsByModeAndIsRemovedWhenTheModeIsDeleted() throws {
        let mode = WorkflowType.custom("custom-example")
        var settings = AppSettings()
        settings.customModes = [CustomMode(id: mode.rawValue, name: "Example", icon: "wand.and.stars", prompt: "")]
        settings.setPressesReturn(true, for: mode)
        settings.setPressesReturn(true, for: .textImprover)
        settings.setPressesReturn(true, for: .emojiText)
        settings.setPressesReturn(false, for: .emojiText)
        var decoded = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(settings))
        XCTAssertTrue(decoded.pressesReturn(for: mode))
        XCTAssertTrue(decoded.pressesReturn(for: .textImprover))
        XCTAssertFalse(decoded.pressesReturn(for: .tapTalk))
        XCTAssertFalse(decoded.pressesReturn(for: .emojiText))

        decoded.deleteCustomMode(id: mode.rawValue)
        XCTAssertFalse(decoded.pressesReturn(for: mode))
        XCTAssertTrue(decoded.pressesReturn(for: .textImprover))
    }
}

// The hostless settings tests compile AppSettings without the model runtimes.
enum TextRewriter {
    enum Engine: String, Codable {
        case automatic
    }
}

enum LocalTranscriptionService {
    static let initialModelName = "test-model"
}
