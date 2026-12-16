import XCTest

/// A chosen microphone is recorded directly; the macOS default input never changes. A
/// microphone plugged in after the choice that macOS makes its input takes over.
final class MicrophoneSelectionTests: XCTestCase {
    private let change = MicrophoneSelection.Switch(previousUID: "BuiltInMicrophoneDevice", chosenUID: "USB-Headset")

    private let builtIn = "BuiltInMicrophoneDevice"
    private let usbMic = "AppleUSBAudioEngine:Vendor:USB Mic:1:2"

    private func source(chosen: String, connected: Bool = true, default defaultUID: String?, inputsAtChoice: [String]?) -> MicrophoneSelection.Source {
        MicrophoneSelection.source(preferredUID: chosen, chosenIsConnected: connected, defaultUID: defaultUID, inputsAtChoice: inputsAtChoice)
    }

    /// The dictation records from the chosen microphone while it is connected, otherwise
    /// from the macOS default, and with nothing chosen always from the default.
    func testDictationRecordsFromTheChosenMicrophoneWhileConnected() {
        XCTAssertEqual(source(chosen: "USB-Headset", default: builtIn, inputsAtChoice: [builtIn, "USB-Headset"]), .chosen("USB-Headset"))
        XCTAssertEqual(source(chosen: "USB-Headset", connected: false, default: builtIn, inputsAtChoice: [builtIn, "USB-Headset"]), .macOSDefault)
        XCTAssertEqual(source(chosen: "", default: usbMic, inputsAtChoice: nil), .macOSDefault)
    }

    /// The report: the built-in microphone was chosen, then a USB microphone was plugged in
    /// and macOS made it its input. The dictation follows macOS.
    func testMicrophonePluggedInAfterTheChoiceTakesOver() {
        XCTAssertEqual(source(chosen: builtIn, default: usbMic, inputsAtChoice: [builtIn]), .macOSDefault)
    }

    /// Once it is unplugged, macOS falls back to an input that was there at the choice and
    /// the choice applies again.
    func testChoiceAppliesAgainOnceTheNewMicrophoneIsGone() {
        XCTAssertEqual(source(chosen: builtIn, default: builtIn, inputsAtChoice: [builtIn]), .chosen(builtIn))
    }

    /// Dictation with one microphone, calls with another (public issue #55): a default the
    /// user picks among inputs that were already connected leaves the choice alone.
    func testDefaultSwitchedAmongKnownInputsKeepsTheChoice() {
        XCTAssertEqual(source(chosen: "Desk-Mic", default: "Headset", inputsAtChoice: ["Desk-Mic", "Headset"]), .chosen("Desk-Mic"))
    }

    /// The chosen microphone unplugged and plugged in again: macOS may keep the built-in one
    /// as its input, which was there at the choice, so the chosen one records.
    func testReconnectedChosenMicrophoneRecordsEvenIfMacOSKeepsTheBuiltIn() {
        XCTAssertEqual(source(chosen: usbMic, default: builtIn, inputsAtChoice: [builtIn, usbMic]), .chosen(usbMic))
        XCTAssertEqual(source(chosen: usbMic, default: usbMic, inputsAtChoice: [builtIn]), .chosen(usbMic))
    }

    /// No list of inputs (chosen in an earlier build, before the launch notes one) or no
    /// default input: the choice stays.
    func testUnknownHistoryKeepsTheChoice() {
        XCTAssertEqual(source(chosen: builtIn, default: usbMic, inputsAtChoice: nil), .chosen(builtIn))
        XCTAssertEqual(source(chosen: builtIn, default: nil, inputsAtChoice: [builtIn]), .chosen(builtIn))
    }

    // The same USB microphone without a serial number on two ports (seen on a Mac with a hub).
    private let rodeAtChoice = "AppleUSBAudioEngine:RODE Microphones:RODE NT-USB:134000:2"
    private let rodeOtherPort = "AppleUSBAudioEngine:RODE Microphones:RODE NT-USB:1134000:2"
    private let rodeModel = "RODE NT-USB:19F7:0003"

    func testPortIndependentKeyDropsTheUSBLocation() {
        XCTAssertEqual(MicrophoneSelection.portIndependentKey(rodeAtChoice), MicrophoneSelection.portIndependentKey(rodeOtherPort))
        XCTAssertNotEqual(MicrophoneSelection.portIndependentKey(rodeOtherPort),
                          MicrophoneSelection.portIndependentKey("AppleUSBAudioEngine:RODE Microphones:RODE NT-USB:1134000:1"))
        XCTAssertEqual(MicrophoneSelection.portIndependentKey(builtIn), builtIn)
    }

    /// The report: chosen on one port, plugged into another, the settings said "Nicht
    /// verbunden" and the chosen microphone was never used.
    func testChosenMicrophoneIsFoundOnAnotherPort() {
        let devices = [
            MicrophoneSelection.Device(id: builtIn, name: "MacBook Pro-Mikrofon", model: "Digital Mic"),
            MicrophoneSelection.Device(id: rodeOtherPort, name: "RODE NT-USB", model: rodeModel),
        ]
        XCTAssertEqual(MicrophoneSelection.match(preferredUID: rodeAtChoice, preferredModel: rodeModel, among: devices)?.id, rodeOtherPort)
        // Chosen before the model was stored.
        XCTAssertEqual(MicrophoneSelection.match(preferredUID: rodeAtChoice, preferredModel: nil, among: devices)?.id, rodeOtherPort)
        XCTAssertEqual(MicrophoneSelection.match(preferredUID: builtIn, preferredModel: nil, among: devices)?.id, builtIn)
    }

    /// Not connected, or two identical microphones: no guess.
    func testNoMatchWithoutTheMicrophoneOrWithTwoAlike() {
        let builtInOnly = [MicrophoneSelection.Device(id: builtIn, name: "MacBook Pro-Mikrofon", model: "Digital Mic")]
        XCTAssertNil(MicrophoneSelection.match(preferredUID: rodeAtChoice, preferredModel: rodeModel, among: builtInOnly))
        let twoAlike = [
            MicrophoneSelection.Device(id: rodeOtherPort, name: "RODE NT-USB", model: rodeModel),
            MicrophoneSelection.Device(id: "AppleUSBAudioEngine:RODE Microphones:RODE NT-USB:2134000:2", name: "RODE NT-USB", model: rodeModel),
        ]
        XCTAssertNil(MicrophoneSelection.match(preferredUID: rodeAtChoice, preferredModel: rodeModel, among: twoAlike))
        XCTAssertNil(MicrophoneSelection.match(preferredUID: "", preferredModel: nil, among: twoAlike))
    }

    /// A microphone that was there at the choice is no newcomer on another port.
    func testMicrophoneOnAnotherPortIsNotNew() {
        XCTAssertEqual(source(chosen: builtIn, default: rodeOtherPort, inputsAtChoice: [builtIn, rodeAtChoice]), .chosen(builtIn))
        XCTAssertEqual(source(chosen: rodeOtherPort, default: rodeOtherPort, inputsAtChoice: [builtIn]), .chosen(rodeOtherPort))
    }

    /// The settings name the chosen microphone while it is missing.
    func testDisplayNameWhileNotConnected() {
        XCTAssertEqual(MicrophoneSelection.displayName(preferredUID: rodeAtChoice, storedName: "RODE NT-USB"), "RODE NT-USB")
        XCTAssertEqual(MicrophoneSelection.displayName(preferredUID: rodeAtChoice, storedName: nil), "RODE NT-USB")
        XCTAssertEqual(MicrophoneSelection.displayName(preferredUID: "4783E27A", storedName: nil), "Gew\u{00E4}hltes Mikrofon")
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

    /// The note an earlier build left in the defaults still decodes, so the first launch of
    /// this build can undo a switch a crash left behind.
    func testSwitchNoteOfEarlierBuildsDecodes() throws {
        let stored = Data(#"{"previousUID":"BuiltInMicrophoneDevice","chosenUID":"USB-Headset"}"#.utf8)
        XCTAssertEqual(try JSONDecoder().decode(MicrophoneSelection.Switch.self, from: stored), change)
    }
}
