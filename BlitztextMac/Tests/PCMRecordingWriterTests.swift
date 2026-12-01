import AVFoundation
import XCTest

/// A chosen microphone delivers its own format; the file must still be what the models and
/// `RecordingFile` read: 16 kHz mono 16-bit WAV.
final class PCMRecordingWriterTests: XCTestCase {
    private var url: URL!

    override func setUp() {
        url = FileManager.default.temporaryDirectory.appendingPathComponent("writer-test-\(UUID().uuidString).wav")
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: url)
    }

    /// One second of a sine tone in `format`, delivered in 10 ms buffers like a microphone.
    private func feed(_ writer: PCMRecordingWriter, format: AVAudioFormat, seconds: Double, amplitude: Float = 0.5) throws -> Float {
        let total = Int(format.sampleRate * seconds)
        let chunk = Int(format.sampleRate / 100)
        var level = PCMRecordingWriter.silence
        var position = 0
        while position < total {
            let frames = min(chunk, total - position)
            let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames)))
            buffer.frameLength = AVAudioFrameCount(frames)
            for channel in 0..<Int(format.channelCount) {
                for index in 0..<frames {
                    let value = amplitude * sin(2 * .pi * 440 * Float(position + index) / Float(format.sampleRate))
                    if let data = buffer.floatChannelData {
                        data[channel][index] = value
                    } else if let data = buffer.int16ChannelData {
                        data[channel][index] = Int16(value * 32_767)
                    }
                }
            }
            level = try writer.append(buffer)
            position += frames
        }
        return level
    }

    private func readBack() throws -> AVAudioFile {
        try AVAudioFile(forReading: url)
    }

    func testStereo48kHzBecomes16kHzMono() throws {
        let writer = try PCMRecordingWriter(url: url)
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2))
        _ = try feed(writer, format: format, seconds: 1)
        writer.finish()

        let file = try readBack()
        XCTAssertEqual(file.fileFormat.sampleRate, 16_000)
        XCTAssertEqual(file.fileFormat.channelCount, 1)
        XCTAssertEqual(file.fileFormat.settings[AVLinearPCMBitDepthKey] as? Int, 16)
        XCTAssertEqual(Double(file.length) / 16_000, 1, accuracy: 0.02)
        XCTAssertEqual(writer.duration, Double(file.length) / 16_000, accuracy: 0.001)
        XCTAssertEqual(RecordingFile.readableSeconds(of: url) ?? 0, 1, accuracy: 0.02)
    }

    /// Two channels with the same signal stay as loud as one.
    func testLevelMatchesTheSignal() throws {
        let writer = try PCMRecordingWriter(url: url)
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2))
        let level = try feed(writer, format: format, seconds: 0.5, amplitude: 0.5)
        writer.finish()
        // A sine at amplitude 0.5 has an RMS of 0.354: -9 dBFS.
        XCTAssertEqual(level, -9, accuracy: 1)
    }

    /// An interface with one microphone on input 1 and nothing on input 2 keeps the full
    /// level, as AVAudioRecorder recorded it: the first channel, not an average.
    func testSecondInputSilentKeepsFullLevel() throws {
        let writer = try PCMRecordingWriter(url: url)
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2))
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4_800))
        buffer.frameLength = 4_800
        for index in 0..<4_800 {
            buffer.floatChannelData![0][index] = 0.5 * sin(2 * .pi * 440 * Float(index) / 48_000)
            buffer.floatChannelData![1][index] = 0
        }
        let level = try writer.append(buffer)
        writer.finish()
        XCTAssertEqual(level, -9, accuracy: 1)
    }

    /// Interfaces with more than two inputs: a bare stream description gives no format,
    /// so every buffer was dropped and the dictation came out empty.
    func testFourChannelInterfaceIsRecorded() throws {
        var asbd = AudioStreamBasicDescription(
            mSampleRate: 48_000, mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked | kAudioFormatFlagIsNonInterleaved,
            mBytesPerPacket: 4, mFramesPerPacket: 1, mBytesPerFrame: 4, mChannelsPerFrame: 4,
            mBitsPerChannel: 32, mReserved: 0
        )
        XCTAssertNil(AVAudioFormat(streamDescription: &asbd))
        let format = try XCTUnwrap(PCMRecordingWriter.format(stream: asbd))
        XCTAssertEqual(format.channelCount, 4)

        let writer = try PCMRecordingWriter(url: url)
        _ = try feed(writer, format: format, seconds: 0.5)
        writer.finish()
        XCTAssertEqual(Double(try readBack().length) / 16_000, 0.5, accuracy: 0.02)
    }

    /// The duration counts what is in the file, so `RecordingFile` does not wait for audio
    /// the capture start never had. A device that delivered nothing reports the time the
    /// user spoke, so the dictation ends in the empty-recording message, not "Keine
    /// Aufnahme erkannt" with the recording deleted.
    func testReportedDuration() {
        XCTAssertEqual(PCMRecordingWriter.reportedDuration(fileSeconds: 4.8, elapsed: 5), 4.8)
        XCTAssertEqual(PCMRecordingWriter.reportedDuration(fileSeconds: 0, elapsed: 5), 5)
        XCTAssertEqual(PCMRecordingWriter.reportedDuration(fileSeconds: 0.05, elapsed: 0.02), 0.05)
    }

    /// The converter's last frames are in the file and in the duration.
    func testDurationMatchesTheFileAfterFinish() throws {
        let writer = try PCMRecordingWriter(url: url)
        _ = try feed(writer, format: try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1)), seconds: 0.3)
        writer.finish()
        XCTAssertEqual(writer.framesWritten, try readBack().length)
    }

    func testInt16At44_1kHz() throws {
        let writer = try PCMRecordingWriter(url: url)
        let format = try XCTUnwrap(AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 44_100, channels: 1, interleaved: false))
        _ = try feed(writer, format: format, seconds: 0.5)
        writer.finish()
        XCTAssertEqual(Double(try readBack().length) / 16_000, 0.5, accuracy: 0.02)
    }

    /// A Bluetooth headset that switches to its call profile mid-recording changes its rate.
    func testFormatChangeMidRecordingKeepsBothParts() throws {
        let writer = try PCMRecordingWriter(url: url)
        _ = try feed(writer, format: try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1)), seconds: 0.5)
        _ = try feed(writer, format: try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 24_000, channels: 1)), seconds: 0.5)
        writer.finish()
        XCTAssertEqual(Double(try readBack().length) / 16_000, 1, accuracy: 0.03)
    }

    func testSilenceHasNoLevel() throws {
        let writer = try PCMRecordingWriter(url: url)
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1))
        XCTAssertEqual(try feed(writer, format: format, seconds: 0.1, amplitude: 0), PCMRecordingWriter.silence)
        writer.finish()
    }
}
