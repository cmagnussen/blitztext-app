import AVFoundation
import XCTest

final class HallucinationFilterTests: XCTestCase {
    func testRecognitionTextCases() throws {
        struct Example: Decodable {
            let rule: String
            let input: String
            let voicedSeconds: Double?
            let flag: Bool?
            let expected: String?
        }
        let cases = try loadTextFixture([Example].self, "recognition/cleanup")
        XCTAssertFalse(cases.isEmpty)
        for row in cases {
            switch row.rule {
            case "isCredit":
                XCTAssertEqual(HallucinationFilter.isCredit(row.input), try XCTUnwrap(row.flag), row.input)
            case "isInvented":
                let run = try XCTUnwrap(row.voicedSeconds)
                XCTAssertEqual(HallucinationFilter.isInvented(row.input, longestVoicedRun: run), try XCTUnwrap(row.flag), row.input)
            case "whisperText":
                let run = try XCTUnwrap(row.voicedSeconds)
                XCTAssertEqual(HallucinationFilter.whisperText(row.input, longestVoicedRun: run), row.expected, row.input)
            case "removingTrailingCredits":
                XCTAssertEqual(HallucinationFilter.removingTrailingCredits(row.input), try XCTUnwrap(row.expected), row.input)
            default: XCTFail(row.rule)
            }
        }
    }

    func testMeasuresVoicedAudio() {
        let silence = [Float](repeating: 0, count: 16_000)
        let roomNoise = (0..<16_000).map { _ in Float.random(in: -0.003...0.003) }
        let speech = (0..<16_000).map { Float(sin(Double($0) / 8)) * 0.2 }
        XCTAssertEqual(HallucinationFilter.longestVoicedRun(silence), 0)
        XCTAssertEqual(HallucinationFilter.longestVoicedRun(roomNoise), 0)
        XCTAssertGreaterThan(HallucinationFilter.longestVoicedRun(speech), 0.9)
        XCTAssertTrue(HallucinationFilter.hasNoSpeech(longestVoicedRun: HallucinationFilter.longestVoicedRun(roomNoise)))
    }

    func testShortAnswerIsOneRunAndClicksAreNot() {
        // "Ja." said quickly: 0.2 s of speech, one continuous run.
        let speech = Self.tone(seconds: 0.2, total: 1)
        XCTAssertEqual(HallucinationFilter.longestVoicedRun(speech), 0.21, accuracy: 0.031)
        XCTAssertFalse(HallucinationFilter.hasNoSpeech(longestVoicedRun: HallucinationFilter.longestVoicedRun(speech)))

        // Three keyboard clicks: loud, but only one or two frames each, far below a word.
        var clicks = [Float](repeating: 0, count: 16_000)
        for click in [2_000, 6_000, 10_000] {
            for index in click..<(click + 160) { clicks[index] = 0.6 }
        }
        XCTAssertLessThan(HallucinationFilter.longestVoicedRun(clicks), 0.12)
        XCTAssertTrue(HallucinationFilter.hasNoSpeech(longestVoicedRun: HallucinationFilter.longestVoicedRun(clicks)))
    }

    func testPiecesOfAnyLengthMeasureTheSame() {
        var samples = [Float](repeating: 0, count: 8_000) + Self.tone(seconds: 0.4, total: 0.4)
        samples += [Float](repeating: 0, count: 4_800) + Self.tone(seconds: 0.25, total: 1)
        var meter = HallucinationFilter.VoicedRunMeter(sampleRate: 16_000)
        var start = 0
        while start < samples.count {
            let end = min(start + 1_000, samples.count)
            meter.add(samples[start..<end])
            start = end
        }
        XCTAssertEqual(meter.longestRun, HallucinationFilter.longestVoicedRun(samples))
        XCTAssertEqual(meter.longestRun, 0.42, accuracy: 0.031)
    }

    func testReadsTheRunFromAFile() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }

        let silent = folder.appendingPathComponent("silent.wav")
        try Self.writeWAV((0..<32_000).map { _ in Float.random(in: -0.003...0.003) }, to: silent)
        XCTAssertEqual(try XCTUnwrap(HallucinationFilter.longestVoicedRun(in: silent)), 0)

        let spoken = folder.appendingPathComponent("spoken.wav")
        try Self.writeWAV([Float](repeating: 0, count: 16_000) + Self.tone(seconds: 0.3, total: 2), to: spoken)
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(HallucinationFilter.longestVoicedRun(in: spoken)), 0.15)

        // Unreadable: unknown, so nothing may be dropped for lack of speech.
        XCTAssertNil(HallucinationFilter.longestVoicedRun(in: folder.appendingPathComponent("missing.wav")))
    }

    /// At 27 % input volume a MacBook Pro recorded speech that never reached -40 dBFS, and every
    /// dictation ended in "keine Sprache". Only a short live dictation is dropped for lack of
    /// speech now, as on iOS; a longer one always reaches the model.
    func testOnlyAShortDictationIsDroppedWithoutSpeech() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }

        let shortcut = folder.appendingPathComponent("shortcut.wav")
        try Self.writeWAV(Self.roomNoise(seconds: 1), to: shortcut)
        XCTAssertTrue(HallucinationFilter.isAccidentalRecording(shortcut))

        let shortAnswer = folder.appendingPathComponent("short-answer.wav")
        try Self.writeWAV(Self.tone(seconds: 0.3, total: 2), to: shortAnswer)
        XCTAssertFalse(HallucinationFilter.isAccidentalRecording(shortAnswer))

        let long = folder.appendingPathComponent("long.wav")
        try Self.writeWAV(Self.roomNoise(seconds: 5), to: long)
        XCTAssertFalse(HallucinationFilter.isAccidentalRecording(long))

        XCTAssertFalse(HallucinationFilter.isAccidentalRecording(folder.appendingPathComponent("missing.wav")))
    }

    /// The same recording, measured: speech at about -45 dBFS over a floor of about -66 dBFS is
    /// speech, also in a short dictation. A steady hum below -40 dBFS or a quiet click is none.
    func testQuietSpeechCountsAboveTheNoiseFloor() throws {
        let floor = (0..<32_000).map { _ in Float.random(in: -0.0009...0.0009) }
        let quietAnswer = zip(floor, [Float](repeating: 0, count: 8_000) + Self.tone(seconds: 0.5, total: 1.5, amplitude: 0.008)).map { $0 + $1 }
        XCTAssertGreaterThanOrEqual(HallucinationFilter.longestVoicedRun(quietAnswer), 0.45)

        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("quiet-answer.wav")
        try Self.writeWAV(quietAnswer, to: file)
        XCTAssertFalse(HallucinationFilter.isAccidentalRecording(file))

        let hum = Self.tone(seconds: 2, total: 2, amplitude: 0.0045)
        XCTAssertEqual(HallucinationFilter.longestVoicedRun(hum), 0)

        let quietClick = zip(floor, [Float](repeating: 0, count: 8_000) + Self.tone(seconds: 0.06, total: 1.5, amplitude: 0.008)).map { $0 + $1 }
        XCTAssertTrue(HallucinationFilter.hasNoSpeech(longestVoicedRun: HallucinationFilter.longestVoicedRun(quietClick)))
    }

    private static func roomNoise(seconds: Double) -> [Float] {
        (0..<Int(seconds * 16_000)).map { _ in Float.random(in: -0.003...0.003) }
    }

    private static func tone(seconds: Double, total: Double, amplitude: Float = 0.08) -> [Float] {
        (0..<Int(total * 16_000)).map { index -> Float in
            let t = Double(index) / 16_000
            return t < seconds ? Float(sin(t * 2 * .pi * 180)) * amplitude : 0
        }
    }

    private static func writeWAV(_ samples: [Float], to url: URL) throws {
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 16_000, AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false,
        ]
        let file = try AVAudioFile(forWriting: url, settings: settings)
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(samples.count)))
        buffer.frameLength = buffer.frameCapacity
        samples.withUnsafeBufferPointer { buffer.floatChannelData![0].update(from: $0.baseAddress!, count: samples.count) }
        try file.write(from: buffer)
    }


}

final class InsertionFitterTests: XCTestCase {
    func testSharedCases() throws {
        try assertTextFixtures("InsertionFitter")
    }
}

final class WebsiteHostTests: XCTestCase {
    func testNormalizesInput() {
        XCTAssertEqual(WebsiteHost.normalized("https://www.Mail.google.com/mail/u/0"), "mail.google.com")
        XCTAssertEqual(WebsiteHost.normalized(" notion.so "), "notion.so")
        XCTAssertNil(WebsiteHost.normalized("gmail"))
        XCTAssertNil(WebsiteHost.normalized("mail google com"))
    }

    func testMatchesSubdomains() {
        XCTAssertTrue(WebsiteHost.matches("mail.google.com", rule: "google.com"))
        XCTAssertTrue(WebsiteHost.matches("mail.google.com", rule: "mail.google.com"))
        XCTAssertFalse(WebsiteHost.matches("notgoogle.com", rule: "google.com"))
    }
}
