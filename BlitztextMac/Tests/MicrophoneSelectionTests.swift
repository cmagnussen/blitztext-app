import CoreAudio
import XCTest

/// A chosen microphone is recorded directly; the macOS default input never changes.
final class MicrophoneSelectionTests: XCTestCase {
    private let change = MicrophoneSelection.Switch(previousUID: "BuiltInMicrophoneDevice", chosenUID: "USB-Headset")

    /// The dictation records from the chosen microphone while it is connected, otherwise
    /// from the macOS default (nil), and with nothing chosen always from the default.
    func testDictationRecordsFromTheChosenMicrophoneWhileConnected() {
        XCTAssertEqual(MicrophoneSelection.dictationDeviceUID(preferredUID: "USB-Headset", isConnected: true), "USB-Headset")
        XCTAssertNil(MicrophoneSelection.dictationDeviceUID(preferredUID: "USB-Headset", isConnected: false))
        XCTAssertNil(MicrophoneSelection.dictationDeviceUID(preferredUID: "", isConnected: true))
    }

    /// An earlier build's switch is undone only while the chosen microphone is still the input.
    func testRestoresWhileTheChosenMicrophoneIsStillTheInput() {
        XCTAssertTrue(MicrophoneSelection.shouldRestore(currentUID: "USB-Headset", after: change))
    }

    /// Changed in the System Settings meanwhile, or macOS fell back after unplugging: that wins.
    func testLeavesAnInputChosenMeanwhile() {
        XCTAssertFalse(MicrophoneSelection.shouldRestore(currentUID: "Webcam", after: change))
        XCTAssertFalse(MicrophoneSelection.shouldRestore(currentUID: nil, after: change))
    }

    /// The microphone check looks at what the next dictation records from: with a USB headset
    /// chosen, a quiet built-in microphone is no reason to warn, and "Lauter stellen" must not
    /// change it.
    func testCheckLooksAtTheChosenMicrophone() {
        let builtIn: AudioObjectID = 41
        let headset: AudioObjectID = 77
        XCTAssertEqual(MicrophoneSelection.dictationInput(preferredUID: "USB-Headset", chosen: headset, defaultInput: builtIn), headset)
    }

    /// Unplugged or nothing chosen: the dictation uses the macOS default.
    func testCheckFallsBackToTheMacOSDefault() {
        let builtIn: AudioObjectID = 41
        let headset: AudioObjectID = 77
        XCTAssertEqual(MicrophoneSelection.dictationInput(preferredUID: "USB-Headset", chosen: nil, defaultInput: builtIn), builtIn)
        XCTAssertEqual(MicrophoneSelection.dictationInput(preferredUID: "", chosen: headset, defaultInput: builtIn), builtIn)
        XCTAssertNil(MicrophoneSelection.dictationInput(preferredUID: "", chosen: nil, defaultInput: nil))
    }

    /// The note an earlier build left in the defaults still decodes, so the first launch of
    /// this build can undo a switch a crash left behind.
    func testSwitchNoteOfEarlierBuildsDecodes() throws {
        let stored = Data(#"{"previousUID":"BuiltInMicrophoneDevice","chosenUID":"USB-Headset"}"#.utf8)
        XCTAssertEqual(try JSONDecoder().decode(MicrophoneSelection.Switch.self, from: stored), change)
    }
}
