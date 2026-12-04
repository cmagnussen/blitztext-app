import AVFoundation
import Observation

@Observable
final class AudioRecorder: NSObject, AVAudioRecorderDelegate, DictationRecorder {
    var isRecording = false
    var recordingURL: URL?
    var errorMessage: String?
    var audioLevel: Float = 0
    var lastRecordingDuration: TimeInterval = 0

    /// Records from the macOS default input, when no microphone is chosen or it is missing.
    private var audioRecorder: AVAudioRecorder?
    /// Records straight from the chosen microphone; the macOS default input stays as it is.
    private var deviceCapture: DeviceAudioCapture?
    private var deviceCaptureStart = Date()
    private var levelTimer: Timer?

    /// One file per recording: deleting one after its transcription never hits the next.
    private var fileURL = AudioRecorder.newFileURL()

    /// Uncompressed: nothing has to be encoded while recording and decoded again right after,
    /// a step that left the models without audio on macOS 27.2 (public issue #40).
    private static func newFileURL() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("recording-\(UUID().uuidString).wav")
    }

    /// Deletes this recorder's audio, for recordings that are not transcribed.
    func discardRecording() {
        try? FileManager.default.removeItem(at: fileURL)
        recordingURL = nil
    }

    /// Recordings a crash or quit left behind, with their padded copies (`AudioPadding`), the
    /// stretches of live notes and the converted and streamed copies of meeting and audio file
    /// sound; nothing records or transcribes while the app starts.
    static func removeLeftoverRecordings() {
        let temp = FileManager.default.temporaryDirectory
        let files = (try? FileManager.default.contentsOfDirectory(at: temp, includingPropertiesForKeys: nil)) ?? []
        for file in files {
            let name = file.lastPathComponent
            let leftover = (name.hasPrefix("recording") && ["wav", "m4a"].contains(file.pathExtension))
                || (["blitztext-padded-", "blitztext-live-", "blitztext-import-"].contains { name.hasPrefix($0) } && file.pathExtension == "wav")
                || (name.hasPrefix("fluidaudio-streaming-") && file.pathExtension == "raw")
            if leftover { try? FileManager.default.removeItem(at: file) }
        }
    }

    func startRecording() {
        errorMessage = nil
        lastRecordingDuration = 0
        fileURL = Self.newFileURL()

        // Without access macOS records silence; say why instead of "Keine Aufnahme erkannt".
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .denied, .restricted:
            errorMessage = MicrophonePermission.deniedMessage
            return
        default:
            break
        }

        // 16 kHz mono, the rate the models work at: 32 KB per second, deleted after use.
        let settings: [String: Any] = [
            AVFormatIDKey: Int(kAudioFormatLinearPCM),
            AVSampleRateKey: 16000,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
        ]

        if let uid = MicrophoneSelection.dictationDeviceUID, startDeviceCapture(uid: uid) {
            return
        }

        do {
            audioRecorder = try AVAudioRecorder(url: fileURL, settings: settings)
            audioRecorder?.delegate = self
            audioRecorder?.isMeteringEnabled = true
            guard audioRecorder?.record() == true else {
                audioRecorder = nil
                errorMessage = String(localized: "Die Aufnahme lie\u{00DF} sich nicht starten. Darf Blitztext das Mikrofon nutzen?")
                return
            }
            isRecording = true
            recordingURL = nil
            startMetering()
        } catch {
            errorMessage = String(localized: "Aufnahme konnte nicht gestartet werden: \(error.localizedDescription)")
        }
    }

    /// Records from the chosen microphone. False when it cannot be opened (unplugged right
    /// now, busy): the dictation then records from the macOS default, as with no choice.
    private func startDeviceCapture(uid: String) -> Bool {
        do {
            let capture = try DeviceAudioCapture(deviceUID: uid, writingTo: fileURL)
            guard capture.start() else {
                _ = capture.stop()
                try? FileManager.default.removeItem(at: fileURL)
                return false
            }
            deviceCapture = capture
            deviceCaptureStart = Date()
            isRecording = true
            recordingURL = nil
            startMetering()
            return true
        } catch {
            try? FileManager.default.removeItem(at: fileURL)
            return false
        }
    }

    func stopRecording() {
        stopMetering()
        if let capture = deviceCapture {
            lastRecordingDuration = PCMRecordingWriter.reportedDuration(
                fileSeconds: capture.stop(), elapsed: Date().timeIntervalSince(deviceCaptureStart)
            )
            deviceCapture = nil
        } else {
            lastRecordingDuration = audioRecorder?.currentTime ?? 0
            audioRecorder?.stop()
        }
        isRecording = false
        recordingURL = fileURL
        audioLevel = 0
    }

    private func startMetering() {
        levelTimer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in
            guard let self else { return }
            let power: Float
            if let capture = self.deviceCapture {
                power = capture.averagePower
            } else {
                self.audioRecorder?.updateMeters()
                power = self.audioRecorder?.averagePower(forChannel: 0) ?? -160
            }
            let normalized = max(0, min(1, (power + 50) / 50))
            self.audioLevel = normalized
        }
    }

    private func stopMetering() {
        levelTimer?.invalidate()
        levelTimer = nil
    }

    // MARK: - AVAudioRecorderDelegate

    nonisolated func audioRecorderDidFinishRecording(_ recorder: AVAudioRecorder, successfully flag: Bool) {
        if !flag {
            Task { @MainActor in
                self.errorMessage = String(localized: "Aufnahme fehlgeschlagen")
            }
        }
    }
}
