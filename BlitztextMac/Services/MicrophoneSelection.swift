import CoreAudio
import Foundation

/// The microphone Blitztext dictates with. A chosen microphone is recorded directly
/// (`DeviceAudioCapture`, by its CoreAudio UID); the macOS default input never changes, so a
/// call that follows the default keeps its microphone. Meetings record from the macOS default.
/// Empty choice: whatever macOS uses.
enum MicrophoneSelection {
    struct Device: Identifiable, Hashable {
        let id: String   // CoreAudio device UID, stable across reconnects
        let name: String
    }

    static let defaultsKey = "BlitztextPreferredMicrophoneUID"

    /// UID of the chosen microphone, "" for the macOS default.
    static var preferredUID: String {
        get { UserDefaults.standard.string(forKey: defaultsKey) ?? "" }
        set { UserDefaults.standard.set(newValue, forKey: defaultsKey) }
    }

    /// All devices with at least one input channel, without Blitztext's own aggregate devices.
    static func inputDevices() -> [Device] {
        allDeviceIDs().compactMap { id in
            guard hasInput(id), let uid = string(id, kAudioDevicePropertyDeviceUID),
                  let name = string(id, kAudioObjectPropertyName) else { return nil }
            if uid.lowercased().contains("blitztext") { return nil }
            return Device(id: uid, name: name)
        }
        .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// UID of the microphone the next dictation records from directly, nil for the macOS
    /// default: nothing chosen, or the chosen one is not connected (then the dictation falls
    /// back to the default, as the settings say with "Nicht verbunden").
    static var dictationDeviceUID: String? {
        let uid = preferredUID
        return dictationDeviceUID(preferredUID: uid, isConnected: !uid.isEmpty && device(uid: uid).map(hasInput) == true)
    }

    static func dictationDeviceUID(preferredUID: String, isConnected: Bool) -> String? {
        preferredUID.isEmpty || !isConnected ? nil : preferredUID
    }

    /// The input the next dictation records from, for the microphone check: the chosen
    /// microphone while it is connected, otherwise the macOS default.
    static var dictationInput: AudioObjectID? {
        let uid = preferredUID
        return dictationInput(
            preferredUID: uid,
            chosen: uid.isEmpty ? nil : device(uid: uid).flatMap { hasInput($0) ? $0 : nil },
            defaultInput: defaultInput
        )
    }

    /// The chosen microphone (`chosen`, nil while unplugged) unless none is chosen, otherwise
    /// the macOS default.
    static func dictationInput(preferredUID: String, chosen: AudioObjectID?, defaultInput: AudioObjectID?) -> AudioObjectID? {
        guard !preferredUID.isEmpty, let chosen else { return defaultInput }
        return chosen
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

    // MARK: - CoreAudio

    private static func address(_ selector: AudioObjectPropertySelector,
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
