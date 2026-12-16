import CoreAudio
import Foundation

/// The microphone Blitztext dictates with. A chosen microphone is recorded directly
/// (`DeviceAudioCapture`, by its CoreAudio UID); the macOS default input never changes, so a
/// call that follows the default keeps its microphone. Meetings record from the macOS default.
/// Empty choice: whatever macOS uses when the recording starts. A microphone plugged in after
/// the choice that macOS makes its default input takes over from the choice (`source`).
enum MicrophoneSelection {
    struct Device: Identifiable, Hashable {
        /// CoreAudio device UID. For a USB device without a serial number it contains the
        /// USB location, so it changes when the device moves to another port or hub
        /// (`match` finds it again).
        let id: String
        let name: String
        /// CoreAudio model UID, the same on every port.
        var model: String? = nil
    }

    static let defaultsKey = "BlitztextPreferredMicrophoneUID"
    static let nameKey = "BlitztextPreferredMicrophoneName"
    static let modelKey = "BlitztextPreferredMicrophoneModelUID"

    /// UID of the chosen microphone, "" for the macOS default. Set it with `choose(_:)`.
    static var preferredUID: String {
        get { UserDefaults.standard.string(forKey: defaultsKey) ?? "" }
        set { UserDefaults.standard.set(newValue, forKey: defaultsKey) }
    }

    /// Name and model of the chosen microphone, for the settings while it is not connected
    /// and to find it again on another USB port. Nil when chosen in a build before 1.21.
    static var preferredName: String? {
        get { UserDefaults.standard.string(forKey: nameKey) }
        set { UserDefaults.standard.set(newValue, forKey: nameKey) }
    }

    static var preferredModel: String? {
        get { UserDefaults.standard.string(forKey: modelKey) }
        set { UserDefaults.standard.set(newValue, forKey: modelKey) }
    }

    static let inputsAtChoiceKey = "BlitztextMicrophoneInputsAtChoice"

    /// UIDs of the inputs that were connected when the microphone was chosen. A microphone
    /// connected later that macOS makes its default input is a newer decision than the choice
    /// (`source`). Nil: chosen in a build before 1.21, see `noteInputsIfUnknown`.
    static var inputsAtChoice: [String]? {
        get { UserDefaults.standard.stringArray(forKey: inputsAtChoiceKey) }
        set { UserDefaults.standard.set(newValue, forKey: inputsAtChoiceKey) }
    }

    /// The choice in the settings, with the inputs connected right now.
    static func choose(_ uid: String) {
        let devices = inputDevices()
        let device = devices.first { $0.id == uid }
        preferredUID = uid
        preferredName = device?.name
        preferredModel = device?.model
        inputsAtChoice = devices.map(\.id)
    }

    /// At launch: a choice made by an earlier build has no list of inputs yet. The inputs
    /// connected now stand in for it, so only microphones connected from now on take over.
    static func noteInputsIfUnknown() {
        guard !preferredUID.isEmpty else { return }
        if inputsAtChoice == nil {
            inputsAtChoice = inputDevices().map(\.id)
        }
        _ = chosenDevice()
    }

    /// All devices with at least one input channel, without Blitztext's own aggregate devices.
    static func inputDevices() -> [Device] {
        allDeviceIDs().compactMap { id in
            guard hasInput(id), let uid = string(id, kAudioDevicePropertyDeviceUID),
                  let name = string(id, kAudioObjectPropertyName) else { return nil }
            if uid.lowercased().contains("blitztext") { return nil }
            return Device(id: uid, name: name, model: string(id, kAudioDevicePropertyModelUID))
        }
        .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    // MARK: - Finding the chosen microphone

    /// A USB audio UID without the part that names the port: "AppleUSBAudioEngine:" plus
    /// maker, product, serial number or USB location, and stream. Without a serial number
    /// the location stands there, so the same microphone on another port or hub gets
    /// another UID (seen with a USB microphone: ":134000:2" and ":1134000:2"). Other UIDs
    /// stay as they are.
    static func portIndependentKey(_ uid: String) -> String {
        let parts = uid.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count >= 5, parts[0] == "AppleUSBAudioEngine" else { return uid }
        return (parts[0..<3] + [parts[parts.count - 1]]).joined(separator: ":")
    }

    /// The connected input that is the chosen microphone: the one with the stored UID, or
    /// else the only one with the same model (or, chosen before the model was stored, the
    /// same USB key). Two identical microphones without serial numbers: neither, rather
    /// than the wrong one.
    static func match(preferredUID: String, preferredModel: String?, among devices: [Device]) -> Device? {
        guard !preferredUID.isEmpty else { return nil }
        if let exact = devices.first(where: { $0.id == preferredUID }) { return exact }
        let key = portIndependentKey(preferredUID)
        let candidates = devices.filter { device in
            if let preferredModel, let model = device.model, !preferredModel.isEmpty {
                return model == preferredModel && portIndependentKey(device.id) == key
            }
            return key != preferredUID && portIndependentKey(device.id) == key
        }
        return candidates.count == 1 ? candidates[0] : nil
    }

    /// The chosen microphone if it is connected. Found on another port, its new UID becomes
    /// the stored one, so the settings and the next recording use it directly.
    static func chosenDevice() -> Device? {
        guard let device = match(preferredUID: preferredUID, preferredModel: preferredModel, among: inputDevices()) else {
            return nil
        }
        if device.id != preferredUID { preferredUID = device.id }
        if preferredName != device.name { preferredName = device.name }
        if preferredModel == nil, let model = device.model { preferredModel = model }
        return device
    }

    /// What the settings call the chosen microphone while it is not connected.
    static func displayName(preferredUID: String, storedName: String?) -> String {
        if let storedName, !storedName.isEmpty { return storedName }
        let parts = preferredUID.split(separator: ":", omittingEmptySubsequences: false)
        if parts.count >= 5, parts[0] == "AppleUSBAudioEngine", !parts[2].isEmpty { return String(parts[2]) }
        return L("Gew\u{00E4}hltes Mikrofon")
    }

    // MARK: - Where a dictation records from

    /// Where the next dictation records from.
    enum Source: Equatable {
        /// Straight from the chosen microphone (`DeviceAudioCapture`).
        case chosen(String)
        /// From the macOS default input (`AVAudioRecorder`, resolved when the recording starts).
        case macOSDefault
    }

    /// The chosen microphone while it is connected, with one exception: macOS made a
    /// microphone its default input that was not connected when the choice was made (plugged
    /// in later, such as a USB microphone). Plugging it in is the newer decision, so the
    /// dictation follows macOS until that microphone is gone again or the user chooses anew.
    /// A default the user switches to among inputs that were already there leaves the choice
    /// alone: the choice exists so that dictation and calls can use different microphones.
    /// A microphone counts as already there on any USB port (`portIndependentKey`).
    static func source(preferredUID: String, chosenIsConnected: Bool, defaultUID: String?, inputsAtChoice: [String]?) -> Source {
        guard !preferredUID.isEmpty, chosenIsConnected else { return .macOSDefault }
        guard let defaultUID, portIndependentKey(defaultUID) != portIndependentKey(preferredUID),
              let inputsAtChoice else { return .chosen(preferredUID) }
        let known = Set(inputsAtChoice.map(portIndependentKey))
        return known.contains(portIndependentKey(defaultUID)) ? .chosen(preferredUID) : .macOSDefault
    }

    /// Where the next dictation records from, read from CoreAudio now.
    static var currentSource: Source {
        let chosen = preferredUID.isEmpty ? nil : chosenDevice()
        return source(
            preferredUID: chosen?.id ?? preferredUID,
            chosenIsConnected: chosen != nil,
            defaultUID: defaultInputUID,
            inputsAtChoice: inputsAtChoice
        )
    }

    /// UID of the microphone the next dictation records from directly, nil for the macOS
    /// default: nothing chosen, the chosen one is not connected (the settings say so), or a
    /// microphone connected after the choice became the macOS default.
    static var dictationDeviceUID: String? {
        if case .chosen(let uid) = currentSource { return uid }
        return nil
    }

    /// The input the next dictation records from, for the microphone check.
    static var dictationInput: AudioObjectID? {
        switch currentSource {
        case .chosen(let uid): device(uid: uid) ?? defaultInput
        case .macOSDefault: defaultInput
        }
    }

    /// What the settings say under the picker.
    enum Status: Equatable {
        /// "macOS-Standard", or the chosen microphone records.
        case asChosen
        /// The chosen microphone is not connected; dictations use the macOS default.
        case chosenMissing(name: String, defaultName: String?)
        /// A microphone connected after the choice is the macOS default and records.
        case newerDefault(name: String)
    }

    static var status: Status {
        let uid = preferredUID
        guard !uid.isEmpty else { return .asChosen }
        let defaultName = defaultInput.flatMap { string($0, kAudioObjectPropertyName) }
        guard chosenDevice() != nil else {
            return .chosenMissing(name: displayName(preferredUID: uid, storedName: preferredName), defaultName: defaultName)
        }
        guard currentSource == .macOSDefault, let defaultName else { return .asChosen }
        return .newerDefault(name: defaultName)
    }

    private static var defaultInputUID: String? {
        defaultInput.flatMap { string($0, kAudioDevicePropertyDeviceUID) }
    }

    // MARK: - Builds up to 1.18 switched the macOS default input

    /// What an earlier build changed while a dictation recorded: it made the chosen
    /// microphone the macOS default and noted the switch here until it was undone. A crash
    /// in the middle of such a recording left the note behind.
    struct Switch: Codable, Equatable {
        /// The input before the recording.
        let previousUID: String
        /// The chosen microphone that became the input.
        let chosenUID: String
    }

    static let switchKey = "BlitztextMicrophoneSwitch"

    static var pendingSwitch: Switch? {
        get { UserDefaults.standard.data(forKey: switchKey).flatMap { try? JSONDecoder().decode(Switch.self, from: $0) } }
        set { UserDefaults.standard.set(newValue.flatMap { try? JSONEncoder().encode($0) }, forKey: switchKey) }
    }

    /// At launch, once: puts back the input an earlier build left switched after a crash.
    /// This build never switches, so the note is gone afterwards either way.
    static func undoSwitchLeftByEarlierBuild() {
        guard let change = pendingSwitch else { return }
        pendingSwitch = nil
        let currentUID = defaultInput.flatMap { string($0, kAudioDevicePropertyDeviceUID) }
        guard shouldRestore(currentUID: currentUID, after: change),
              let previous = device(uid: change.previousUID) else { return }
        _ = setDefaultInput(previous)
    }

    /// Only while the chosen microphone is still the input: a change made meanwhile (in the
    /// System Settings, or macOS after the device was unplugged) wins.
    static func shouldRestore(currentUID: String?, after change: Switch) -> Bool {
        currentUID == change.chosenUID
    }

    // MARK: - Changes

    /// Calls `handler` on the main queue whenever a device comes or goes or the macOS default
    /// input changes, until the returned observer is released. For the settings.
    final class Observer {
        private let block: AudioObjectPropertyListenerBlock
        private var addresses = [
            MicrophoneSelection.address(kAudioHardwarePropertyDevices),
            MicrophoneSelection.address(kAudioHardwarePropertyDefaultInputDevice),
        ]

        init(_ handler: @escaping () -> Void) {
            block = { _, _ in handler() }
            for index in addresses.indices {
                AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &addresses[index], .main, block)
            }
        }

        deinit {
            for index in addresses.indices {
                AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &addresses[index], .main, block)
            }
        }
    }

    // MARK: - CoreAudio

    fileprivate static func address(_ selector: AudioObjectPropertySelector,
                                _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    private static func allDeviceIDs() -> [AudioObjectID] {
        var addr = address(kAudioHardwarePropertyDevices)
        var size: UInt32 = 0
        let system = AudioObjectID(kAudioObjectSystemObject)
        guard AudioObjectGetPropertyDataSize(system, &addr, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &addr, 0, nil, &size, &ids) == noErr else { return [] }
        return ids
    }

    private static func device(uid: String) -> AudioObjectID? {
        allDeviceIDs().first { string($0, kAudioDevicePropertyDeviceUID) == uid }
    }

    private static func hasInput(_ device: AudioObjectID) -> Bool {
        var addr = address(kAudioDevicePropertyStreamConfiguration, kAudioDevicePropertyScopeInput)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(device, &addr, 0, nil, &size) == noErr, size > 0 else { return false }
        let raw = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { raw.deallocate() }
        guard AudioObjectGetPropertyData(device, &addr, 0, nil, &size, raw) == noErr else { return false }
        let list = UnsafeMutableAudioBufferListPointer(raw.assumingMemoryBound(to: AudioBufferList.self))
        return list.reduce(0) { $0 + Int($1.mNumberChannels) } > 0
    }

    private static func string(_ device: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String? {
        var addr = address(selector)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(device, &addr, 0, nil, &size, &value) == noErr,
              let value else { return nil }
        return value.takeRetainedValue() as String
    }

    private static var defaultInput: AudioObjectID? {
        var addr = address(kAudioHardwarePropertyDefaultInputDevice)
        var device = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        let status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &device)
        return status == noErr && device != kAudioObjectUnknown ? device : nil
    }

    private static func setDefaultInput(_ device: AudioObjectID) -> Bool {
        var addr = address(kAudioHardwarePropertyDefaultInputDevice)
        var value = device
        let status = AudioObjectSetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil,
                                                UInt32(MemoryLayout<AudioObjectID>.size), &value)
        return status == noErr
    }
}
