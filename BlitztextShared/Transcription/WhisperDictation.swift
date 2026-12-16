import Foundation
import WhisperKit

/// How both apps run Whisper on a dictation: silence at the edges cut (`SilenceTrimmer`), one
/// language per dictation, the capitals Whisper sometimes drops brought back, and text dropped
/// that Whisper most likely invented (`WhisperOutput`). Short live dictations without speech
/// never get here: both apps check for speech before any model runs
/// (`HallucinationFilter.longestVoicedRun(in:)`); a cough or a click that passes that check
/// still loses a lone "Thank you." here.
///
/// No dictionary or style prompt: with WhisperKit 0.18 and Large v3 Turbo, any `promptTokens`
/// (a single word as well as a punctuated German sentence) made the decoder stop at once and
/// return an empty text.
enum WhisperDictation {
    enum Outcome: Equatable {
        case text(String)
        /// Only a phrase Whisper invents on silence ("Thank you."), on a recording with hardly
        /// any speech: the Mac treats it as a dictation without speech, so a short one goes.
        case inventedOnSilence
    }

    /// The text, empty when Whisper most likely invented it.
    static func transcribe(_ pipeline: WhisperKit, audioPath: String) async throws -> String {
        switch try await run(pipeline, audioPath: audioPath) {
        case .text(let text): return text
        case .inventedOnSilence: return ""
        }
    }

    /// No fixed language from the settings: Whisper follows a given language strictly and turns
    /// English speech into German. `run` detects the language once per dictation up to 30
    /// seconds and passes it here, so every retry decodes in that one language. Left to
    /// itself, WhisperKit detects the language again for each 30-second window and for each
    /// retry with a higher temperature, where it samples the language token: a window of
    /// silence at the end of German dictations came out as English ("Thank you."), Russian or
    /// Portuguese.
    ///
    /// No check of the first token: when the model is unsure of its first word, WhisperKit
    /// stops the first pass and retries with rising temperature. With the streaming build of
    /// Large v3 Turbo (the one on iOS and on Macs from M2) those retries returned nothing or a
    /// lone "Vielen Dank." for dictations with speech: 8 of 55 Swiss German recordings and
    /// 3 of 20 clips of two seconds. Without the check the first
    /// pass runs to the end; the other fallback checks stay. Standard German, English, silence
    /// and noise gave the same text with and without it, and so did the plain Turbo build.
    static func decodingOptions(language: String?) -> DecodingOptions {
        var options = DecodingOptions(task: .transcribe, language: language, detectLanguage: language == nil)
        options.firstTokenLogProbThreshold = nil
        // Segment texts without special tokens, so the end of a transcript can be checked
        // segment by segment.
        options.skipSpecialTokens = true
        // Where each word lies in the audio, so a "Thank you." nobody said can be found even
        // inside a segment with real text (`WhisperOutput.withoutUnheardPhrases`).
        options.wordTimestamps = true
        return options
    }

    static func run(_ pipeline: WhisperKit, audioPath: String) async throws -> Outcome {
        var samples = try AudioProcessor.loadAudioAsFloatArray(fromPath: audioPath)
        let sampleRate = Double(WhisperKit.sampleRate)
        let frameLength = SilenceTrimmer.frameLength(sampleRate)
        let levels = SilenceTrimmer.frameLevels(samples, frameLength: frameLength)
        let speechLevel = HallucinationFilter.VoicedRunMeter.speechLevel(levels)
        let longestVoicedRun = Double(HallucinationFilter.VoicedRunMeter.longestRun(in: levels, above: speechLevel) * frameLength) / sampleRate
        let audio = SilenceTrimmer.trimmed(samples, levels: levels, sampleRate: sampleRate)
        samples = []
        let audioLevels = SilenceTrimmer.frameLevels(audio, frameLength: frameLength)
        let pitch = WhisperOutput.PitchMeter(samples: audio, sampleRate: sampleRate, levels: audioLevels)
        func withoutInventedEnding(_ segments: [WhisperOutput.Segment]) -> [WhisperOutput.Segment] {
            WhisperOutput.withoutInventedEnding(segments, levels: audioLevels, speechLevel: speechLevel)
        }

        var options = decodingOptions(language: try? await language(pipeline, audio))
        var segments = withoutInventedEnding(try await Self.segments(pipeline, audio, options))
        if let start = WhisperOutput.capitalizedStart(of: segments), let tokenizer = pipeline.tokenizer {
            options.prefixTokens = tokenizer.encode(text: start).filter { $0 < tokenizer.specialTokens.specialTokenBegin }
            do {
                let retry = withoutInventedEnding(try await Self.segments(pipeline, audio, options))
                if WhisperOutput.isCasedRetry(retry, of: segments) { segments = retry }
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                // The first result stays.
            }
        }
        let text = WhisperOutput.text(segments).trimmingCharacters(in: .whitespacesAndNewlines)
        // A "Thank you." nobody said goes wherever it stands, also in the middle of the text
        // and next to real text in one segment.
        let heard = WhisperOutput.text(WhisperOutput.withoutUnheardPhrases(segments, voicedSeconds: pitch.voicedSeconds))
            .trimmingCharacters(in: .whitespacesAndNewlines)

        // Whether the recording had speech at all is still decided on everything Whisper wrote:
        // a lone "Thank you." on a cough stays a dictation without speech.
        guard let result = HallucinationFilter.whisperText(text, longestVoicedRun: longestVoicedRun) else {
            return .inventedOnSilence
        }
        // A text the check above found to be only invented phrases stays empty.
        return .text(result.isEmpty || heard == text ? result : HallucinationFilter.removingTrailingCredits(heard))
    }

    /// The language of a dictation that fits into one window, detected at temperature 0.
    /// Nil for longer audio: a long recording may change its language, so WhisperKit detects
    /// it per window there, as before. Nil, too, when detection fails.
    private static func language(_ pipeline: WhisperKit, _ audio: [Float]) async throws -> String? {
        guard audio.count <= WhisperKit.sampleRate * 30 else { return nil }
        return try await pipeline.detectLangauge(audioArray: audio).language
    }

    private static func segments(_ pipeline: WhisperKit, _ audio: [Float], _ options: DecodingOptions) async throws -> [WhisperOutput.Segment] {
        try await pipeline.transcribe(audioArray: audio, decodeOptions: options)
            .flatMap(\.segments)
            .map { segment in
                WhisperOutput.Segment(
                    text: segment.text,
                    start: Double(segment.start),
                    end: Double(segment.end),
                    window: segment.seek,
                    words: (segment.words ?? []).map { WhisperOutput.Word(text: $0.word, start: Double($0.start), end: Double($0.end)) }
                )
            }
    }
}
