import AVFoundation
import XCTest

final class HallucinationFilterTests: XCTestCase {
    func testCreditsAreAlwaysInvented() {
        XCTAssertTrue(HallucinationFilter.isCredit("Untertitel im Auftrag des ZDF, 2021"))
        XCTAssertTrue(HallucinationFilter.isCredit("Untertitel der Amara.org-Community"))
        XCTAssertTrue(HallucinationFilter.isCredit("Thanks for watching!"))
        XCTAssertFalse(HallucinationFilter.isCredit("Vielen Dank."))
        XCTAssertFalse(HallucinationFilter.isCredit("1234"))
    }

    /// Review of #68: a cough or click of 0.15 to 0.3 s passes the speech check, and Whisper
    /// wrote "Thank you." on it again. Said with real speech, the phrase stays.
    func testDoubtfulPhraseOnlyCountsWithHardlyAnySpeech() {
        XCTAssertTrue(HallucinationFilter.isInvented("Thank you.", longestVoicedRun: 0.2))
        XCTAssertTrue(HallucinationFilter.isInvented("Vielen Dank.", longestVoicedRun: 0.25))
        XCTAssertFalse(HallucinationFilter.isInvented("Vielen Dank.", longestVoicedRun: 0.9))
        XCTAssertFalse(HallucinationFilter.isInvented("Danke, bis morgen", longestVoicedRun: 0.2))
        XCTAssertTrue(HallucinationFilter.isInvented("Untertitel im Auftrag des ZDF, 2021", longestVoicedRun: 5))
        XCTAssertFalse(HallucinationFilter.isInvented("", longestVoicedRun: 0))
    }

    /// Review of #69: Whisper's invented phrase on a cough or click counts as no speech, so a
    /// short recording goes instead of being kept as "Aufnahme ohne Text"; real text stays.
    func testWhisperTextOnHardlyAnySpeechCountsAsNoSpeech() {
        XCTAssertNil(HallucinationFilter.whisperText("Thank you.", longestVoicedRun: 0.2))
        XCTAssertNil(HallucinationFilter.whisperText("Untertitel im Auftrag des ZDF, 2021", longestVoicedRun: 0.2))
        // Speech under the credit: no text, but not "no speech", so the recording is kept.
        XCTAssertEqual(HallucinationFilter.whisperText("Untertitel im Auftrag des ZDF, 2021", longestVoicedRun: 5), "")
        XCTAssertEqual(HallucinationFilter.whisperText("Vielen Dank.", longestVoicedRun: 0.9), "Vielen Dank.")
        XCTAssertEqual(HallucinationFilter.whisperText("Bis morgen.", longestVoicedRun: 0.2), "Bis morgen.")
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

    func testRemovesTrailingCredits() {
        XCTAssertEqual(
            HallucinationFilter.removingTrailingCredits("Wir sehen uns morgen. Untertitel im Auftrag des ZDF, 2021."),
            "Wir sehen uns morgen."
        )
        XCTAssertEqual(
            HallucinationFilter.removingTrailingCredits("Bis morgen! Untertitel der Amara.org-Community"),
            "Bis morgen!"
        )
        XCTAssertEqual(HallucinationFilter.removingTrailingCredits("Danke fürs Zuschauen!"), "")
        XCTAssertEqual(
            HallucinationFilter.removingTrailingCredits("Die Untertitel im Auftrag des ZDF sind gut."),
            "Die Untertitel im Auftrag des ZDF sind gut."
        )
    }
}

final class InsertionFitterTests: XCTestCase {
    func testLeavesSpaceForTypingAtFieldEnd() {
        let field = FocusedField(textBefore: "Text ")
        XCTAssertEqual(InsertionFitter.appendingSpaceAtFieldEnd("Hallo", field: field), "Hallo ")
        XCTAssertEqual(InsertionFitter.appendingSpaceAtFieldEnd("Hallo.", field: field), "Hallo. ")
        XCTAssertEqual(InsertionFitter.appendingSpaceAtFieldEnd("Hallo ", field: field), "Hallo ")
        XCTAssertEqual(InsertionFitter.appendingSpaceAtFieldEnd("", field: field), "")
    }

    func testDoesNotAddSpaceWithoutAConfirmedFieldEnd() {
        XCTAssertEqual(InsertionFitter.appendingSpaceAtFieldEnd("Hallo", field: nil), "Hallo")
        for field in [FocusedField(textAfter: "."), FocusedField(selectedText: "Word")] {
            XCTAssertEqual(InsertionFitter.appendingSpaceAtFieldEnd("Hallo", field: field), "Hallo")
        }
    }

    func testAddsSpaceBetweenWords() {
        XCTAssertEqual(InsertionFitter.fit("Und dann los.", before: "Wir starten", after: ""), " und dann los.")
        XCTAssertEqual(InsertionFitter.fit("Weiter geht's.", before: "Fertig.", after: ""), " Weiter geht's.")
        XCTAssertEqual(InsertionFitter.fit("Hallo", before: "Text ", after: ""), "Hallo")
    }

    /// "Regel.Keine Regel.": capital and no space is what a read gives that does not show
    /// the previous sentence yet (why the field is read again when the recording ends).
    func testCapitalAndNoSpaceComeFromAStaleRead() {
        XCTAssertEqual(InsertionFitter.fit("Keine Regel.", before: "", after: ""), "Keine Regel.")
        XCTAssertEqual(InsertionFitter.fit("Keine Regel.", before: "Leider auch keine Regel.", after: ""), " Keine Regel.")
    }

    func testCapitalizesAtSentenceStart() {
        XCTAssertEqual(InsertionFitter.fit("danke dir.", before: "", after: ""), "Danke dir.")
        XCTAssertEqual(InsertionFitter.fit("danke dir.", before: "Hallo Anna,\n", after: ""), "Danke dir.")
        XCTAssertEqual(InsertionFitter.fit("danke dir.", before: "Gut so! ", after: ""), "Danke dir.")
    }

    func testKeepsNounsAndPolitePronounsMidSentence() {
        XCTAssertEqual(InsertionFitter.fit("Montag passt.", before: "Ich glaube,", after: ""), " Montag passt.")
        XCTAssertEqual(InsertionFitter.fit("Sie kommen.", before: "Ich hoffe,", after: ""), " Sie kommen.")
        XCTAssertEqual(InsertionFitter.fit("I agree.", before: "Honestly,", after: ""), " I agree.")
        XCTAssertEqual(InsertionFitter.fit("API läuft.", before: "Die", after: ""), " API läuft.")
    }

    func testDropsPeriodWhereTheSentenceGoesOn() {
        XCTAssertEqual(InsertionFitter.fit("Das Angebot.", before: "Ich schicke dir ", after: " morgen früh."), "das Angebot")
        XCTAssertEqual(InsertionFitter.fit("Ich komme.", before: "", after: "."), "Ich komme")
        XCTAssertEqual(InsertionFitter.fit("Siehe Liste usw.", before: "", after: " weiter"), "Siehe Liste usw.")
    }

    func testAddsSpaceBeforeFollowingWord() {
        XCTAssertEqual(InsertionFitter.fit("Hallo", before: "", after: "Welt"), "Hallo ")
        XCTAssertEqual(InsertionFitter.fit("Hallo", before: "", after: " Welt"), "Hallo")
    }

    func testRespectsBracketsQuotesAndDashes() {
        XCTAssertEqual(InsertionFitter.fit("Siehe oben", before: "(", after: ")"), "Siehe oben")
        XCTAssertEqual(InsertionFitter.fit("Zitat", before: "Er sagte „", after: ""), "Zitat")
        XCTAssertEqual(InsertionFitter.fit("Zitat", before: "Er sagte \"", after: ""), "Zitat")
        XCTAssertEqual(InsertionFitter.fit("Weiter", before: "\"Ende\"", after: ""), " Weiter")
        XCTAssertEqual(InsertionFitter.fit("Und weiter", before: "gut -", after: ""), " und weiter")
        XCTAssertEqual(InsertionFitter.fit("Mail", before: "E-", after: ""), "Mail")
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
