import AVFoundation
import CoreMedia
import OSLog

private let captureLogger = Logger(subsystem: "app.blitztext.mac", category: "DeviceCapture")

/// Records a dictation straight from one microphone, addressed by its CoreAudio UID (which
/// `AVCaptureDevice.uniqueID` is on the Mac), into the WAV the pipeline expects
/// (`PCMRecordingWriter`). Unlike `AVAudioRecorder` it needs no change of the macOS default
/// input, so apps that follow the default, such as a call, keep their microphone.
///
/// Unplugged mid-recording: the samples stop, what was recorded until then stays in the file
/// and is transcribed when the dictation ends.
final class DeviceAudioCapture: NSObject, AVCaptureAudioDataOutputSampleBufferDelegate {
    enum Failure: LocalizedError {
        case deviceMissing
        case cannotUseDevice

        var errorDescription: String? {
            switch self {
            case .deviceMissing: String(localized: "Das gew\u{00E4}hlte Mikrofon ist nicht verbunden.")
            case .cannotUseDevice: String(localized: "Das gew\u{00E4}hlte Mikrofon l\u{00E4}sst sich nicht nutzen.")
            }
        }
    }

    private let session = AVCaptureSession()
    private let output = AVCaptureAudioDataOutput()
    private let queue = DispatchQueue(label: "app.blitztext.mac.device-capture", qos: .userInitiated)
    private let device: AVCaptureDevice
    /// Only touched on `queue`.
    private var writer: PCMRecordingWriter?
    private var observers: [NSObjectProtocol] = []

    private let lock = NSLock()
    private var latestPower = PCMRecordingWriter.silence
    private var lost = false

    init(deviceUID: String, writingTo url: URL) throws {
        guard let device = AVCaptureDevice(uniqueID: deviceUID), device.hasMediaType(.audio) else {
            throw Failure.deviceMissing
        }
        self.device = device
        let input = try AVCaptureDeviceInput(device: device)
        writer = try PCMRecordingWriter(url: url)
        super.init()

        session.beginConfiguration()
        guard session.canAddInput(input) else {
            session.commitConfiguration()
            throw Failure.cannotUseDevice
        }
        session.addInput(input)
        output.setSampleBufferDelegate(self, queue: queue)
        guard session.canAddOutput(output) else {
            session.commitConfiguration()
            throw Failure.cannotUseDevice
        }
        session.addOutput(output)
        session.commitConfiguration()

        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: AVCaptureDevice.wasDisconnectedNotification, object: device, queue: nil) { [weak self] _ in
            self?.markLost("disconnected")
        })
        observers.append(center.addObserver(forName: AVCaptureSession.runtimeErrorNotification, object: session, queue: nil) { [weak self] note in
            let error = note.userInfo?[AVCaptureSessionErrorKey] as? Error
            self?.markLost("runtime error \(error?.localizedDescription ?? "unknown")")
        })
    }

    deinit {
        observers.forEach(NotificationCenter.default.removeObserver)
    }

    /// Starts the microphone; false when it did not run.
    func start() -> Bool {
        session.startRunning()
        captureLogger.info("Recording from chosen microphone, running: \(self.session.isRunning)")
        return session.isRunning
    }

    /// Stops the microphone and closes the file. Returns the seconds in the file.
    func stop() -> TimeInterval {
        session.stopRunning()
        output.setSampleBufferDelegate(nil, queue: nil)
        // Buffers already on the queue are written before the file is closed.
        return queue.sync {
            writer?.finish()
            let seconds = writer?.duration ?? 0
            writer = nil
            if seconds < 0.1 {
                captureLogger.error("Chosen microphone delivered no audio (lost: \(self.deviceWasLost))")
            }
            return seconds
        }
    }

    /// Level of the latest buffer in dBFS, like `AVAudioRecorder.averagePower`.
    var averagePower: Float {
        lock.withLock { lost ? PCMRecordingWriter.silence : latestPower }
    }

    /// The device went away during the recording.
    var deviceWasLost: Bool { lock.withLock { lost } }

    private func markLost(_ reason: String) {
        captureLogger.error("Chosen microphone stopped delivering: \(reason, privacy: .public)")
        lock.withLock { lost = true }
    }

    // MARK: - AVCaptureAudioDataOutputSampleBufferDelegate

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let writer, let buffer = Self.pcmBuffer(from: sampleBuffer) else { return }
        do {
            let power = try writer.append(buffer)
            lock.withLock { latestPower = power }
        } catch {
            captureLogger.error("Writing the recording failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// The PCM samples of one capture buffer, in the device's own format.
    static func pcmBuffer(from sampleBuffer: CMSampleBuffer) -> AVAudioPCMBuffer? {
        guard let description = CMSampleBufferGetFormatDescription(sampleBuffer),
              let stream = CMAudioFormatDescriptionGetStreamBasicDescription(description),
              stream.pointee.mFormatID == kAudioFormatLinearPCM,
              let format = format(of: description, stream: stream.pointee) else { return nil }
        let frames = AVAudioFrameCount(CMSampleBufferGetNumSamples(sampleBuffer))
        guard frames > 0, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames) else { return nil }
        buffer.frameLength = frames
        let status = CMSampleBufferCopyPCMDataIntoAudioBufferList(
            sampleBuffer, at: 0, frameCount: Int32(frames), into: buffer.mutableAudioBufferList
        )
        return status == noErr ? buffer : nil
    }

    /// The format of a capture buffer. Interfaces with more than two inputs need a channel
    /// layout, which a bare stream description lacks (`AVAudioFormat` is nil without one);
    /// without a layout in the description, the channels count as discrete, in order.
    static func format(of description: CMAudioFormatDescription, stream: AudioStreamBasicDescription) -> AVAudioFormat? {
        var layoutSize = 0
        let hasLayout = CMAudioFormatDescriptionGetChannelLayout(description, sizeOut: &layoutSize) != nil
        guard stream.mChannelsPerFrame <= 2 || hasLayout else { return PCMRecordingWriter.format(stream: stream) }
        let format = AVAudioFormat(cmAudioFormatDescription: description)
        return format.channelCount > 0 ? format : PCMRecordingWriter.format(stream: stream)
    }
}
