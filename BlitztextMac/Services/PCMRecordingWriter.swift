import AVFoundation

/// Writes a dictation the way the speech models read it: 16 kHz mono 16-bit WAV, the same
/// file `AVAudioRecorder` writes for the macOS default input. Takes the audio in whatever
/// format the microphone delivers (sample rate, channels, sample type) and converts it (one
/// channel: the first); a
/// device that changes its format mid-recording gets a new converter.
/// Not thread-safe: one queue appends and finishes.
final class PCMRecordingWriter {
    static let sampleRate: Double = 16_000

    static let outputFormat = AVAudioFormat(
        commonFormat: .pcmFormatInt16, sampleRate: sampleRate, channels: 1, interleaved: true
    )!

    private var file: AVAudioFile?
    private var converter: AVAudioConverter?
    private(set) var framesWritten: AVAudioFramePosition = 0

    /// Seconds of audio in the file.
    var duration: TimeInterval { Double(framesWritten) / Self.sampleRate }

    init(url: URL) throws {
        file = try AVAudioFile(
            forWriting: url,
            settings: Self.outputFormat.settings,
            commonFormat: .pcmFormatInt16,
            interleaved: true
        )
    }

    /// Converts and writes one buffer. Returns its level in dBFS (-160 for silence), the
    /// value `AVAudioRecorder.averagePower` gives for the default input.
    @discardableResult
    func append(_ buffer: AVAudioPCMBuffer) throws -> Float {
        guard file != nil, buffer.frameLength > 0 else { return Self.silence }
        if converter?.inputFormat != buffer.format {
            // A new format: whatever the previous converter still holds goes out first.
            if converter != nil { try drain(endOfStream: true) }
            guard let next = AVAudioConverter(from: buffer.format, to: Self.outputFormat) else {
                throw Failure.unsupportedFormat(buffer.format.description)
            }
            // Several channels become one by taking the first, at full level, as AVAudioRecorder
            // does for the default input: an interface with one microphone on input 1 would be
            // 6 dB quieter if its empty second input were averaged in.
            if buffer.format.channelCount > 1 { next.channelMap = [0] }
            converter = next
        }
        return try convert(buffer)
    }

    /// Writes what the sample rate converter still holds and closes the file.
    func finish() {
        try? drain(endOfStream: true)
        converter = nil
        file = nil   // AVAudioFile closes the file and finalizes the WAV header on release.
    }

    enum Failure: LocalizedError {
        case unsupportedFormat(String)
        case conversion(String)

        var errorDescription: String? {
            switch self {
            case .unsupportedFormat(let format): String(localized: "Mikrofon-Format wird nicht unterst\u{00FC}tzt: \(format)")
            case .conversion(let reason): String(localized: "Aufnahme lie\u{00DF} sich nicht umwandeln: \(reason)")
            }
        }
    }

    static let silence: Float = -160

    /// A capture buffer's format from its stream description alone. More than two channels
    /// need a channel layout (`AVAudioFormat` is nil without one): discrete, in order.
    static func format(stream: AudioStreamBasicDescription) -> AVAudioFormat? {
        var asbd = stream
        if asbd.mChannelsPerFrame <= 2 { return AVAudioFormat(streamDescription: &asbd) }
        guard let layout = AVAudioChannelLayout(layoutTag: kAudioChannelLayoutTag_DiscreteInOrder | asbd.mChannelsPerFrame) else {
            return nil
        }
        return AVAudioFormat(streamDescription: &asbd, channelLayout: layout)
    }

    /// The seconds a direct recording reports (`DeviceAudioCapture`), like `AVAudioRecorder.currentTime`: what is in
    /// the file. If (almost) nothing arrived, the time the user spoke instead, so a long
    /// dictation from a silent device ends in `RecordingFile`'s empty-recording message with
    /// its feedback hint, not in "Keine Aufnahme erkannt" and a deleted recording.
    static func reportedDuration(fileSeconds: TimeInterval, elapsed: TimeInterval) -> TimeInterval {
        fileSeconds >= 0.1 ? fileSeconds : max(fileSeconds, elapsed)
    }


    // MARK: - Conversion

    private func convert(_ buffer: AVAudioPCMBuffer) throws -> Float {
        guard let converter else { return Self.silence }
        let ratio = Self.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount((Double(buffer.frameLength) * ratio).rounded(.up)) + 64
        var supplied = false
        var level = Self.silence
        // The converter may hand out its output in more than one piece.
        while true {
            guard let output = AVAudioPCMBuffer(pcmFormat: Self.outputFormat, frameCapacity: capacity) else { break }
            var error: NSError?
            let status = converter.convert(to: output, error: &error) { _, inputStatus in
                if supplied {
                    inputStatus.pointee = .noDataNow
                    return nil
                }
                supplied = true
                inputStatus.pointee = .haveData
                return buffer
            }
            if status == .error { throw Failure.conversion(error?.localizedDescription ?? "unbekannt") }
            if output.frameLength > 0 {
                try write(output)
                level = max(level, Self.power(of: output))
            }
            if status != .haveData { break }
        }
        return level
    }

    private func drain(endOfStream: Bool) throws {
        guard let converter else { return }
        while true {
            guard let output = AVAudioPCMBuffer(pcmFormat: Self.outputFormat, frameCapacity: 1_024) else { return }
            var error: NSError?
            let status = converter.convert(to: output, error: &error) { _, inputStatus in
                inputStatus.pointee = endOfStream ? .endOfStream : .noDataNow
                return nil
            }
            if status == .error { throw Failure.conversion(error?.localizedDescription ?? "unbekannt") }
            if output.frameLength > 0 { try write(output) }
            if status != .haveData || output.frameLength == 0 { return }
        }
    }

    private func write(_ buffer: AVAudioPCMBuffer) throws {
        guard let file else { return }
        try file.write(from: buffer)
        framesWritten += AVAudioFramePosition(buffer.frameLength)
    }

    /// RMS level of a 16-bit mono buffer in dBFS.
    static func power(of buffer: AVAudioPCMBuffer) -> Float {
        guard let samples = buffer.int16ChannelData?[0], buffer.frameLength > 0 else { return silence }
        var sum: Double = 0
        for index in 0..<Int(buffer.frameLength) {
            let value = Double(samples[index]) / 32_768
            sum += value * value
        }
        let rms = (sum / Double(buffer.frameLength)).squareRoot()
        return rms > 0 ? max(silence, Float(20 * log10(rms))) : silence
    }
}
