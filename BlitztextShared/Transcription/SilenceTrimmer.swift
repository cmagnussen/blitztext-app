import Foundation

/// Cuts the silence before the first and after the last sound of a recording before Whisper
/// decodes it.
///
/// WhisperKit decodes in windows of 30 seconds. When the last segment of a window ends before
/// the audio does, it starts a new window at that point, unless less than one second is left
/// (`DecodingOptions.windowClipTime`). On a dictation that ends in two or three seconds of
/// silence (a thinking pause before letting go of the shortcut) that window holds nothing but
/// silence, and the model writes "Thank you.", "Vielen Dank." or "Продолжение следует...", or
/// repeats a sentence. With at most `margin` plus `edgeSilence` left after the last sound,
/// that window rarely starts.
///
/// Pauses between words stay as they are. Shortening them changed how the model wrote: on
/// 68 German test recordings with pauses of two to four seconds, cutting pauses down to
/// 0.6 seconds made 6 transcripts come out all lowercase without punctuation, cutting only the
/// edges none.
///
/// Nothing that might be a word is cut: the edges are the first and the last stretch of sound
/// (9 dB above the noise floor) as long as a short word, so a whispered last word after a
/// pause stays, and only a click or a bump goes with the silence around it. A recording
/// without a stretch loud enough for a word by the speech check stays as it is.
enum SilenceTrimmer {
    /// Most silence kept before the first and after the last sound, on top of `margin`.
    /// Together below WhisperKit's window clip time of one second.
    static let edgeSilence: Double = 0.4
    /// Kept beyond the first and the last frame with sound, so soft beginnings and endings stay.
    static let margin: Double = 0.25
    /// A frame counts as sound 9 dB above the noise floor, lower than the speech check of
    /// `HallucinationFilter` (15 dB): a breath or a soft consonant at the edge is kept, too.
    static let aboveNoiseFloor: Float = 2.82
    /// Fade where the audio was cut, so the cut never clicks.
    static let fadeSeconds: Double = 0.005
    /// WhisperKit decodes nothing at all from one second of audio or less (no window starts
    /// before `windowClipTime`). Shorter audio gets silence in front, where it starts no
    /// window of its own.
    static let shortestAudio: Double = 1.5
    static let frameSeconds: Double = 0.03

    static func frameLength(_ sampleRate: Double) -> Int { max(1, Int(sampleRate * frameSeconds)) }

    /// The recording without the silence at its edges, at least `shortestAudio` long.
    /// `levels` are `frameLevels(samples, ...)` when the caller has them already.
    static func trimmed(_ samples: [Float], levels: [Float]? = nil, sampleRate: Double = 16_000) -> [Float] {
        let frameLength = frameLength(sampleRate)
        let levels = levels ?? frameLevels(samples, frameLength: frameLength)
        var result = samples
        if let frames = keptFrames(levels: levels, frameSeconds: Double(frameLength) / sampleRate) {
            let start = frames.lowerBound * frameLength
            // The few samples after the last whole frame go with it.
            let end = frames.upperBound == levels.count ? samples.count : frames.upperBound * frameLength
            if start > 0 || end < samples.count {
                result = Array(samples[start..<end])
                let fade = min(max(1, Int(sampleRate * fadeSeconds)), result.count / 2)
                for step in 0..<fade {
                    let gain = Float(step) / Float(fade)
                    if start > 0 { result[step] *= gain }
                    if end < samples.count { result[result.count - 1 - step] *= gain }
                }
            }
        }
        let shortest = Int(sampleRate * shortestAudio)
        if !result.isEmpty, result.count < shortest {
            result = [Float](repeating: 0, count: shortest - result.count) + result
        }
        return result
    }

    /// The frames to keep, or nil when nothing is to be cut: no stretch of sound holds a word.
    static func keptFrames(levels: [Float], frameSeconds: Double) -> Range<Int>? {
        guard !levels.isEmpty else { return nil }
        let speech = HallucinationFilter.VoicedRunMeter.speechLevel(levels)
        let wordFrames = Int((HallucinationFilter.minimumVoicedSeconds / frameSeconds).rounded(.up))
        guard HallucinationFilter.VoicedRunMeter.longestRun(in: levels, above: speech) >= wordFrames else { return nil }
        // The edges: stretches of sound as long as a short word. A click or a bump before or
        // after the dictation is shorter and goes with the silence around it.
        let sounds = soundRuns(levels, above: soundLevel(levels, speechLevel: speech)).filter { $0.count >= wordFrames }
        guard let first = sounds.first, let last = sounds.last else { return nil }
        let edge = Int(((margin + edgeSilence) / frameSeconds).rounded())
        return max(0, first.lowerBound - edge)..<min(levels.count, last.upperBound + edge)
    }

    /// RMS of every whole frame.
    static func frameLevels(_ samples: [Float], frameLength: Int) -> [Float] {
        let count = samples.count / frameLength
        var levels = [Float](repeating: 0, count: count)
        samples.withUnsafeBufferPointer { buffer in
            for frame in 0..<count {
                var energy: Float = 0
                let start = frame * frameLength
                for sample in buffer[start..<(start + frameLength)] { energy += sample * sample }
                levels[frame] = (energy / Float(frameLength)).squareRoot()
            }
        }
        return levels
    }

    /// The level a frame must exceed to count as sound: 9 dB above the noise floor (the
    /// quietest tenth of frames), never below -60 dBFS and never above the speech level.
    static func soundLevel(_ levels: [Float], speechLevel: Float) -> Float {
        let noiseFloor = levels.sorted()[levels.count / 10]
        return min(speechLevel, max(noiseFloor * aboveNoiseFloor, HallucinationFilter.VoicedRunMeter.quietestLevel))
    }

    /// Runs of frames above `level`, gaps of up to two frames bridged as in the speech check.
    static func soundRuns(_ levels: [Float], above level: Float) -> [Range<Int>] {
        var runs: [Range<Int>] = []
        var runStart: Int?
        var lastSound = 0
        for (index, frame) in levels.enumerated() {
            if frame > level {
                if runStart == nil { runStart = index }
                lastSound = index
            } else if let start = runStart, index - lastSound > 2 {
                runs.append(start..<(lastSound + 1))
                runStart = nil
            }
        }
        if let start = runStart { runs.append(start..<(lastSound + 1)) }
        return runs
    }
}
