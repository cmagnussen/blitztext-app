import XCTest

/// Silence at the edges of a dictation, invented segments at its end and Whisper's lowercase
/// style. The regression cases in `recognition/whisper-ending.json` are measured WhisperKit
/// output on German recordings with thinking pauses.
final class WhisperSilenceTests: XCTestCase {
    private let rate = 16_000.0

    // MARK: - Synthetic audio

    private func noise(_ seconds: Double, level: Float = 0.003) -> [Float] {
        (0..<Int(seconds * rate)).map { _ in Float.random(in: -level...level) }
    }

    private func speech(_ seconds: Double, level: Float = 0.2) -> [Float] {
        (0..<Int(seconds * rate)).map { Float(sin(Double($0) / 8)) * level }
    }

    private func seconds(_ samples: [Float]) -> Double { Double(samples.count) / rate }

    /// What the trimmer keeps beyond the first and the last sound.
    private var edge: Double { SilenceTrimmer.margin + SilenceTrimmer.edgeSilence }

    // MARK: - SilenceTrimmer

    func testCutsSilenceAfterTheLastWord() {
        let recording = noise(0.3) + speech(2) + noise(3)
        let trimmed = SilenceTrimmer.trimmed(recording)
        XCTAssertEqual(seconds(trimmed), 0.3 + 2 + edge, accuracy: 0.04)
        // Below WhisperKit's window clip time, so the silence never gets a window of its own.
        XCTAssertLessThan(edge, 1)
        XCTAssertEqual(HallucinationFilter.longestVoicedRun(trimmed), HallucinationFilter.longestVoicedRun(recording), accuracy: 0.031)
    }

    func testCutsSilenceBeforeTheFirstWord() {
        let trimmed = SilenceTrimmer.trimmed(noise(3) + speech(2) + noise(0.3))
        XCTAssertEqual(seconds(trimmed), edge + 2 + 0.3, accuracy: 0.04)
    }

    func testKeepsPausesBetweenWords() {
        // Shortening pauses made Whisper write whole dictations in lowercase.
        let recording = speech(1) + noise(3) + speech(1) + noise(4) + speech(1)
        XCTAssertEqual(SilenceTrimmer.trimmed(recording), recording)
    }

    func testCutsAClickAfterTheDictation() {
        let click = [Float](repeating: 0.5, count: 960)
        let recording = speech(2) + noise(2) + click + noise(1)
        XCTAssertEqual(seconds(SilenceTrimmer.trimmed(recording)), 2 + edge, accuracy: 0.04)
    }

    func testKeepsQuietSpeech() {
        // About -51 dBFS speech over a -70 dBFS floor: below the loud level, still sound.
        let recording = noise(0.3, level: 0.0005) + speech(2, level: 0.006) + noise(3, level: 0.0005)
        let trimmed = SilenceTrimmer.trimmed(recording)
        XCTAssertEqual(seconds(trimmed), 0.3 + 2 + edge, accuracy: 0.04)
        XCTAssertGreaterThan(HallucinationFilter.longestVoicedRun(trimmed), 1.9)
    }

    func testKeepsAWhisperedLastWord() {
        // Below the speech level, above the sound level: a word, not a click.
        let recording = speech(2) + noise(3) + speech(0.3, level: 0.01) + noise(2)
        XCTAssertEqual(seconds(SilenceTrimmer.trimmed(recording)), 2 + 3 + 0.3 + edge, accuracy: 0.04)
    }

    func testFillsShortAudioWithSilenceInFront() {
        // WhisperKit decodes nothing from one second or less.
        let trimmed = SilenceTrimmer.trimmed(speech(0.2) + noise(2))
        XCTAssertEqual(seconds(trimmed), SilenceTrimmer.shortestAudio, accuracy: 0.001)
        XCTAssertTrue(trimmed.prefix(8_000).allSatisfy { $0 == 0 })
        XCTAssertGreaterThan(HallucinationFilter.longestVoicedRun(trimmed), 0.15)
        let short = speech(0.8)
        XCTAssertEqual(seconds(SilenceTrimmer.trimmed(short)), SilenceTrimmer.shortestAudio, accuracy: 0.001)
        XCTAssertEqual(Array(SilenceTrimmer.trimmed(short).suffix(short.count)), short)
    }

    func testLeavesARecordingWithoutAWordAsItIs() {
        let roomNoise = noise(4)
        XCTAssertEqual(SilenceTrimmer.trimmed(roomNoise), roomNoise)
        let clicks = noise(1) + [Float](repeating: 0.5, count: 960) + noise(2)
        XCTAssertEqual(SilenceTrimmer.trimmed(clicks), clicks)
        XCTAssertEqual(SilenceTrimmer.trimmed([]), [])
    }

    func testLeavesADictationWithoutSilenceAsItIs() {
        let recording = speech(2)
        XCTAssertEqual(SilenceTrimmer.trimmed(recording), recording)
    }

    func testFadesAtTheCut() {
        let trimmed = SilenceTrimmer.trimmed(noise(1) + speech(2) + noise(2))
        XCTAssertEqual(trimmed.first ?? 1, 0, accuracy: 0.0001)
        XCTAssertLessThan(abs(trimmed.last ?? 1), 0.003)
    }

    // MARK: - Invented ending

    private struct Fixture: Decodable {
        struct Segment: Decodable {
            let text: String
            let start: Double
            let end: Double
            let window: Int
        }
        struct Ending: Decodable {
            let name: String
            let speech: [[Double]]
            let duration: Double
            let segments: [Segment]
            let expected: String
        }
        struct Lowercase: Decodable {
            let name: String
            let first: String
            let start: String?
            let retry: String?
            let accepted: Bool?
        }
        let endings: [Ending]
        let lowercase: [Lowercase]
    }

    private func fixture() throws -> Fixture {
        try loadTextFixture(Fixture.self, "recognition/whisper-ending")
    }

    /// Room noise with speech in the given seconds.
    private func recording(speech regions: [[Double]], duration: Double) -> [Float] {
        var samples = noise(duration)
        for region in regions {
            for index in Int(region[0] * rate)..<min(samples.count, Int(region[1] * rate)) {
                samples[index] = Float(sin(Double(index) / 8)) * 0.2
            }
        }
        return samples
    }

    func testDropsOnlyInventedSegmentsAtTheEnd() throws {
        let cases = try fixture().endings
        XCTAssertFalse(cases.isEmpty)
        for example in cases {
            let samples = recording(speech: example.speech, duration: example.duration)
            let levels = SilenceTrimmer.frameLevels(samples, frameLength: 480)
            let segments = example.segments.map {
                WhisperOutput.Segment(text: $0.text, start: $0.start, end: $0.end, window: $0.window)
            }
            let kept = WhisperOutput.withoutInventedEnding(
                segments,
                levels: levels,
                speechLevel: HallucinationFilter.VoicedRunMeter.speechLevel(levels)
            )
            XCTAssertEqual(WhisperOutput.text(kept), example.expected, example.name)
        }
    }

    func testInventedSegmentNeedsAKnownPhraseOverSilence() {
        XCTAssertTrue(HallucinationFilter.isInventedSegment(" Thank you.", voicedSeconds: 0))
        XCTAssertTrue(HallucinationFilter.isInventedSegment(" Vielen Dank.", voicedSeconds: 0.1))
        XCTAssertTrue(HallucinationFilter.isInventedSegment(" Продолжение следует...", voicedSeconds: 0))
        XCTAssertTrue(HallucinationFilter.isInventedSegment(" ...", voicedSeconds: 0))
        XCTAssertTrue(HallucinationFilter.isInventedSegment(" Untertitel im Auftrag des ZDF, 2021", voicedSeconds: 0))
        // Spoken: a run of speech under the segment keeps it.
        XCTAssertFalse(HallucinationFilter.isInventedSegment(" Vielen Dank.", voicedSeconds: 0.4))
        // Anything else stays, even over silence: timestamps can be off.
        XCTAssertFalse(HallucinationFilter.isInventedSegment(" Bitte schick mir die Unterlagen.", voicedSeconds: 0))
        XCTAssertFalse(HallucinationFilter.isInventedSegment(" 2.", voicedSeconds: 0))
        XCTAssertFalse(HallucinationFilter.isInventedSegment("", voicedSeconds: 0))
    }

    func testKeepsEverythingWithoutSegments() {
        XCTAssertEqual(WhisperOutput.withoutInventedEnding([], levels: [], speechLevel: 0.01), [])
    }

    func testAnEmptySegmentDoesNotShieldAnInventedOne() {
        let samples = recording(speech: [[0.3, 2.5]], duration: 6)
        let levels = SilenceTrimmer.frameLevels(samples, frameLength: 480)
        let segments = [
            WhisperOutput.Segment(text: " Ich habe heute mit dem Team gesprochen.", start: 0, end: 2.3, window: 0),
            WhisperOutput.Segment(text: " Thank you.", start: 2.3, end: 5, window: 36_800),
            WhisperOutput.Segment(text: "", start: 5, end: 6, window: 36_800),
        ]
        let kept = WhisperOutput.withoutInventedEnding(segments, levels: levels, speechLevel: HallucinationFilter.VoicedRunMeter.speechLevel(levels))
        XCTAssertEqual(WhisperOutput.text(kept), " Ich habe heute mit dem Team gesprochen.")
    }

    func testSpeechRightAfterTheSentenceCountsBeyondTheSlack() {
        // "Danke" spoken without a pause: the voice runs on 0.6 s past the sentence end.
        let samples = recording(speech: [[0.3, 2.6]], duration: 4)
        let levels = SilenceTrimmer.frameLevels(samples, frameLength: 480)
        let segments = [
            WhisperOutput.Segment(text: " Bitte trag das ein.", start: 0, end: 2.0, window: 0),
            WhisperOutput.Segment(text: " Danke.", start: 2.0, end: 2.6, window: 0),
        ]
        let kept = WhisperOutput.withoutInventedEnding(segments, levels: levels, speechLevel: HallucinationFilter.VoicedRunMeter.speechLevel(levels))
        XCTAssertEqual(kept, segments)
    }

    // MARK: - Invented phrases anywhere

    /// Breath and room noise: loud, but without a pitch.
    private func breath(_ seconds: Double, level: Float = 0.05) -> [Float] {
        (0..<Int(seconds * rate)).map { _ in Float.random(in: -level...level) }
    }

    private func words(_ text: String, from start: Double, to end: Double) -> [WhisperOutput.Word] {
        let parts = text.split(separator: " ", omittingEmptySubsequences: true)
        let step = (end - start) / Double(max(parts.count, 1))
        return parts.enumerated().map { index, part in
            WhisperOutput.Word(text: " " + part, start: start + Double(index) * step, end: start + Double(index + 1) * step)
        }
    }

    private func segment(_ text: String, _ start: Double, _ end: Double, window: Int = 0, timed: Bool = true) -> WhisperOutput.Segment {
        WhisperOutput.Segment(text: " " + text, start: start, end: end, window: window, words: timed ? words(text, from: start, to: end) : [])
    }

    private func segment(_ parts: [(String, Double, Double)], window: Int = 0) -> WhisperOutput.Segment {
        let timed = parts.flatMap { words($0.0, from: $0.1, to: $0.2) }
        return WhisperOutput.Segment(
            text: timed.map(\.text).joined(), start: parts.first?.1 ?? 0, end: parts.last?.2 ?? 0, window: window, words: timed
        )
    }

    private func filtered(_ segments: [WhisperOutput.Segment], over samples: [Float]) -> String {
        let pitch = WhisperOutput.PitchMeter(samples: samples)
        return WhisperOutput.text(WhisperOutput.withoutUnheardPhrases(segments, voicedSeconds: pitch.voicedSeconds))
    }

    func testPitchMeterHearsVoiceNotBreath() {
        let recording = noise(0.5) + speech(1) + noise(1) + breath(1) + noise(0.5)
        let pitch = WhisperOutput.PitchMeter(samples: recording)
        XCTAssertEqual(pitch.voicedSeconds(from: 0.5, to: 1.5), 1, accuracy: 0.06)
        // Breath at -26 dBFS: far above the speech check's level, no pitch.
        XCTAssertEqual(pitch.voicedSeconds(from: 2.5, to: 3.5), 0)
        XCTAssertEqual(pitch.voicedSeconds(from: 1.6, to: 2.4), 0)
        XCTAssertEqual(pitch.voicedSeconds(from: 3, to: 2), 0)
        XCTAssertEqual(WhisperOutput.PitchMeter(samples: []).voicedSeconds(from: 0, to: 1), 0)
        // The energy check alone hears the breath as a word.
        XCTAssertGreaterThan(HallucinationFilter.longestVoicedRun(noise(0.5) + breath(1) + noise(0.5)), 0.5)
    }

    func testDropsAThankYouOverABreathAtTheEnd() {
        // The breath after the last sentence passes the energy check of the invented ending.
        let recording = noise(0.3) + speech(2.2) + noise(1) + breath(0.6) + noise(0.5)
        let segments = [segment("Bitte schick mir die Unterlagen.", 0.3, 2.5), segment("Thank you.", 3.4, 4.1)]
        let levels = SilenceTrimmer.frameLevels(recording, frameLength: 480)
        let ending = WhisperOutput.withoutInventedEnding(segments, levels: levels, speechLevel: HallucinationFilter.VoicedRunMeter.speechLevel(levels))
        XCTAssertEqual(ending, segments)
        XCTAssertEqual(filtered(segments, over: recording), " Bitte schick mir die Unterlagen.")
    }

    func testDropsAThankYouInsideASegmentWithText() {
        let recording = noise(0.3) + speech(2.2) + noise(1.2) + breath(0.5) + noise(0.4)
        let segments = [segment([("Bitte schick mir die Unterlagen.", 0.3, 2.5), ("Vielen Dank.", 3.5, 4.1)])]
        let kept = WhisperOutput.withoutUnheardPhrases(segments, voicedSeconds: WhisperOutput.PitchMeter(samples: recording).voicedSeconds)
        XCTAssertEqual(WhisperOutput.text(kept), " Bitte schick mir die Unterlagen.")
        XCTAssertEqual(kept.first?.end ?? 0, 2.5, accuracy: 0.001)
        XCTAssertEqual(kept.first?.words.count, 5)
    }

    func testDropsAThankYouAfterAPauseInTheMiddle() {
        let recording = noise(0.3) + speech(2) + noise(2.5) + speech(2) + noise(0.5)
        let segments = [
            segment("Der Termin ist verschoben.", 0.3, 2.3),
            segment("Danke.", 3.0, 3.6),
            segment("Neuer Termin ist Mittwoch.", 4.8, 6.8),
        ]
        XCTAssertEqual(filtered(segments, over: recording), " Der Termin ist verschoben. Neuer Termin ist Mittwoch.")
    }

    func testKeepsASpokenThankYouAnywhere() {
        // Said at the end after a pause, in the middle, and right after a sentence.
        let recording = noise(0.3) + speech(2) + noise(1.5) + speech(0.5) + noise(1.5) + speech(2) + noise(0.1) + speech(0.4) + noise(0.5)
        let segments = [
            segment("Der Termin ist verschoben.", 0.3, 2.3),
            segment("Danke.", 3.8, 4.3),
            segment([("Neuer Termin ist Mittwoch.", 5.8, 7.8), ("Thank you.", 7.9, 8.3)]),
        ]
        XCTAssertEqual(filtered(segments, over: recording), WhisperOutput.text(segments))
    }

    func testKeepsASpokenThankYouWithTimestampsALittleOff() {
        // Whisper puts the words 0.2 s after the voice starts and runs on into the silence.
        let recording = noise(0.3) + speech(2) + noise(1.5) + speech(0.4) + noise(1.5)
        let segments = [segment("Der Termin ist verschoben.", 0.3, 2.3), segment("Vielen Dank.", 4.0, 4.6)]
        XCTAssertEqual(filtered(segments, over: recording), WhisperOutput.text(segments))
        // A quick "Danke." with 0.15 s of voice, placed a little late.
        let quick = noise(0.3) + speech(2) + noise(1.5) + speech(0.15) + noise(1.5)
        let short = [segment("Der Termin ist verschoben.", 0.3, 2.3), segment("Danke.", 3.85, 4.1)]
        XCTAssertEqual(filtered(short, over: quick), WhisperOutput.text(short))
    }

    func testOnlyKnownPhrasesGo() {
        let recording = noise(0.3) + speech(2) + noise(1) + breath(1) + noise(0.5)
        let segments = [segment("Der Termin ist verschoben.", 0.3, 2.3), segment("Bitte trag das ein.", 3.3, 4.3)]
        XCTAssertEqual(filtered(segments, over: recording), WhisperOutput.text(segments))
        // A phrase inside a longer sentence is no invented sentence.
        let thanks = [segment("Vielen Dank für die Unterlagen.", 3.3, 4.3)]
        XCTAssertEqual(filtered(thanks, over: recording), WhisperOutput.text(thanks))
    }

    func testWithoutMatchingWordsOnlyAWholeSegmentGoes() {
        let recording = noise(0.3) + speech(2) + noise(1) + breath(1) + noise(0.5)
        // Words that do not add up to the text: the segment stays whole.
        var mixed = segment([("Der Termin ist verschoben.", 0.3, 2.3), ("Thank you.", 3.3, 4.3)])
        mixed.text = " Der Termin ist verschoben. Thank you!"
        XCTAssertEqual(filtered([mixed], over: recording), mixed.text)
        // No word timestamps at all: a phrase that is its own segment still goes.
        let untimed = [segment("Der Termin ist verschoben.", 0.3, 2.3, timed: false), segment("Thank you.", 3.3, 4.3, timed: false)]
        XCTAssertEqual(filtered(untimed, over: recording), " Der Termin ist verschoben.")
        XCTAssertEqual(WhisperOutput.withoutUnheardPhrases([], voicedSeconds: { _, _ in 0 }), [])
    }

    // MARK: - Lowercase style

    func testSpotsTheLowercaseStyle() throws {
        let cases = try fixture().lowercase
        XCTAssertFalse(cases.isEmpty)
        for example in cases {
            XCTAssertEqual(WhisperOutput.capitalizedStart(of: example.first), example.start, example.name)
            if let retry = example.retry {
                XCTAssertEqual(WhisperOutput.isCasedRetry(retry, of: example.first), example.accepted, example.name)
            }
        }
    }

    func testRetriesOnlyOneWindow() {
        let lowercase = " dennoch sollten sie den rat von behörden befolgen"
        let oneWindow = [WhisperOutput.Segment(text: lowercase, start: 0, end: 5, window: 0)]
        XCTAssertEqual(WhisperOutput.capitalizedStart(of: oneWindow), " Dennoch")
        // WhisperKit would put the prefix at the start of the second window, too.
        let twoWindows = oneWindow + [WhisperOutput.Segment(text: " alle schilder beachten", start: 30, end: 33, window: 480_000)]
        XCTAssertNil(WhisperOutput.capitalizedStart(of: twoWindows))
        XCTAssertNil(WhisperOutput.capitalizedStart(of: []))

        let retry = [WhisperOutput.Segment(text: " Dennoch sollten sie den Rat von Behörden befolgen.", start: 0, end: 5, window: 0)]
        XCTAssertTrue(WhisperOutput.isCasedRetry(retry, of: oneWindow))
        let splitRetry = [
            WhisperOutput.Segment(text: " Dennoch sollten sie den Rat", start: 0, end: 3, window: 0),
            WhisperOutput.Segment(text: " Dennoch von Behörden befolgen.", start: 3, end: 5, window: 48_000),
        ]
        XCTAssertFalse(WhisperOutput.isCasedRetry(splitRetry, of: oneWindow))
        XCTAssertFalse(WhisperOutput.isCasedRetry([], of: oneWindow))
    }
}
