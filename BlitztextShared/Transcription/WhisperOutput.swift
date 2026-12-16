import Foundation

/// What `WhisperDictation` does with Whisper's segments, kept apart from WhisperKit so the
/// tests reach it: dropping invented segments at the end, dropping invented phrases nobody
/// said, and spotting the lowercase style.
enum WhisperOutput {
    struct Word: Equatable {
        /// As WhisperKit gives it, with the space before it (" Vielen", " Dank.").
        var text: String
        /// Seconds in the audio Whisper decoded.
        var start: Double
        var end: Double
    }

    struct Segment: Equatable {
        var text: String
        /// Seconds in the audio Whisper decoded.
        var start: Double
        var end: Double
        /// The 30-second window the segment came from (WhisperKit's `seek`).
        var window: Int
        /// Word timestamps, empty when Whisper gave none.
        var words: [Word] = []
    }

    static func text(_ segments: [Segment]) -> String {
        segments.map(\.text).joined()
    }

    // MARK: - Invented ending

    /// Speech is looked for this far beyond a segment's timestamps, which can be off a little.
    static let timestampSlack = 0.3

    /// The segments without those at the end that hold no word of the recording
    /// (`HallucinationFilter.isInventedSegment`). `levels` are the 30 ms frame levels of the
    /// audio Whisper decoded, `speechLevel` the level a frame must exceed to be speech.
    static func withoutInventedEnding(_ segments: [Segment], levels: [Float], speechLevel: Float, frameSeconds: Double = 0.03) -> [Segment] {
        var kept = segments
        while let last = kept.last {
            // A segment without text adds nothing and must not shield an invented one before it.
            if last.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                kept.removeLast()
                continue
            }
            let previousEnd = kept.dropLast().last?.end
            let voiced = voicedSeconds(of: last, after: previousEnd, levels: levels, speechLevel: speechLevel, frameSeconds: frameSeconds)
            guard HallucinationFilter.isInventedSegment(last.text, voicedSeconds: voiced) else { break }
            kept.removeLast()
        }
        return kept
    }

    /// Longest run of speech under a segment, `timestampSlack` beyond its timestamps, but never
    /// before the end of the segment before it. Whisper often ends a sentence a little before
    /// the speech does and starts the invented segment right there ("Unterlagen." ends at
    /// 13.66 s, the voice at 13.86 s, "Thank you." starts at 13.66 s), so speech still going
    /// on where the segment before it ended belongs to that segment, for up to
    /// `timestampSlack`, and does not count. A "Danke." spoken without the slightest pause
    /// after the sentence before it keeps what it has beyond that.
    static func voicedSeconds(of segment: Segment, after previousEnd: Double?, levels: [Float], speechLevel: Float, frameSeconds: Double) -> Double {
        let start = max(segment.start - timestampSlack, previousEnd ?? 0)
        var from = max(0, Int((start / frameSeconds).rounded(.down)))
        let to = min(levels.count, Int(((segment.end + timestampSlack) / frameSeconds).rounded(.up)))
        if let previousEnd, previousEnd >= segment.start - timestampSlack {
            let tail = min(to, from + Int((timestampSlack / frameSeconds).rounded()))
            while from < tail, levels[from] > speechLevel { from += 1 }
        }
        guard from < to else { return 0 }
        return Double(HallucinationFilter.VoicedRunMeter.longestRun(in: Array(levels[from..<to]), above: speechLevel)) * frameSeconds
    }

    // MARK: - Invented phrases anywhere

    /// Pitch is looked for this far beyond a phrase's word timestamps, never into the
    /// sentence before or after it.
    static let phraseSlack = 0.15

    /// Less voiced sound than this under a phrase (fewer than three 30 ms frames): nobody said
    /// it. On the bench every spoken "Danke." or "Thank you." had three voiced frames or more,
    /// most invented phrases over breaths and room tone none or two
    /// (`scripts/whisper-filter/README.md`). In doubt a phrase stays.
    static let minimumPhraseVoicedSeconds = 0.08

    /// The segments without the sentences Whisper made up over a pause, a breath or room
    /// noise, wherever they stand: at the end, in the middle after a thinking pause, or inside
    /// a segment with real text ("... die Unterlagen. Vielen Dank."). Only sentences that are
    /// a credit, a doubtful or a silence phrase (`HallucinationFilter.isSilencePhrase`) are
    /// looked at, and one goes only when there is no voiced sound under its words
    /// (`voicedSeconds` of the stretch, see `PitchMeter`). A "Danke."
    /// that was said has a pitch and stays, also when Whisper places it a little off.
    ///
    /// Sentences end at ".", "!", "?" and "…" and at segment boundaries. A segment without word
    /// timestamps counts as one sentence. When a segment's words do not add up to its text,
    /// only a phrase that is the whole segment can go.
    static func withoutUnheardPhrases(_ segments: [Segment], voicedSeconds: (Double, Double) -> Double) -> [Segment] {
        struct Unit {
            var segment: Int
            /// Word indexes in the segment, or nil for the whole segment.
            var words: Range<Int>?
            var text: String
            var start: Double
            var end: Double
        }
        var units: [Unit] = []
        for (index, segment) in segments.enumerated() {
            let words = segment.words
            guard !words.isEmpty, words.map(\.text).joined() == segment.text else {
                units.append(Unit(segment: index, words: nil, text: segment.text, start: segment.start, end: segment.end))
                continue
            }
            var first = 0
            for (position, word) in words.enumerated() {
                let last = position == words.count - 1
                if last || endsSentence(word.text) {
                    let range = first..<(position + 1)
                    let text = words[range].map(\.text).joined()
                    units.append(Unit(segment: index, words: range, text: text, start: words[first].start, end: word.end))
                    first = position + 1
                }
            }
        }

        var dropped = Set<Int>()
        for (position, unit) in units.enumerated() where HallucinationFilter.isSilencePhrase(unit.text) {
            // Whole-segment units and units of a segment with timestamps are both fine; a part
            // of a segment without matching words never becomes a unit.
            let before = position > 0 ? units[position - 1].end : 0
            let after = position + 1 < units.count ? units[position + 1].start : .infinity
            let from = max(unit.start - phraseSlack, min(before, unit.start))
            let to = min(unit.end + phraseSlack, max(after, unit.end))
            if voicedSeconds(from, to) < minimumPhraseVoicedSeconds {
                dropped.insert(position)
            }
        }
        guard !dropped.isEmpty else { return segments }

        var result: [Segment] = []
        for (index, segment) in segments.enumerated() {
            let own = units.enumerated().filter { $0.element.segment == index }
            let kept = own.filter { !dropped.contains($0.offset) }
            if kept.count == own.count {
                result.append(segment)
                continue
            }
            guard !kept.isEmpty else { continue }
            var trimmed = segment
            let ranges = kept.compactMap(\.element.words)
            trimmed.words = ranges.flatMap { Array(segment.words[$0]) }
            trimmed.text = trimmed.words.map(\.text).joined()
            trimmed.start = trimmed.words.first?.start ?? segment.start
            trimmed.end = trimmed.words.last?.end ?? segment.end
            result.append(trimmed)
        }
        return result
    }

    private static func endsSentence(_ word: String) -> Bool {
        guard let last = word.trimmingCharacters(in: .whitespaces).last else { return false }
        return ".!?…".contains(last)
    }

    // MARK: - Pitch

    /// Voiced sound in a stretch of audio: frames with a pitch between 70 and 400 Hz that are
    /// louder than the room. Every spoken word has some (vowels, m, n, l); a breath, a sigh,
    /// a click, a fan or room noise has none, however loud. The energy check alone counts a
    /// breath close to the microphone as speech.
    struct PitchMeter {
        /// Lowest periodicity of a voiced frame: normalized autocorrelation at the pitch period.
        /// Vowels reach 0.8 and more, breath and room noise stay below 0.4.
        static let voicedPeriodicity: Float = 0.6
        static let lowestPitch = 70.0
        static let highestPitch = 400.0

        private let samples: [Float]
        private let sampleRate: Double
        private let frameLength: Int
        private let levels: [Float]
        /// A voiced frame is louder than this: 9 dB above the noise floor, as the sound check of
        /// `SilenceTrimmer`, so a faint hum in the room does not count.
        private let soundLevel: Float

        init(samples: [Float], sampleRate: Double = 16_000, levels: [Float]? = nil) {
            self.samples = samples
            self.sampleRate = sampleRate
            frameLength = max(1, Int(sampleRate * 0.03))
            let levels = levels ?? SilenceTrimmer.frameLevels(samples, frameLength: frameLength)
            self.levels = levels
            if levels.isEmpty {
                soundLevel = HallucinationFilter.VoicedRunMeter.quietestLevel
            } else {
                let noiseFloor = levels.sorted()[levels.count / 10]
                soundLevel = max(noiseFloor * SilenceTrimmer.aboveNoiseFloor, HallucinationFilter.VoicedRunMeter.quietestLevel)
            }
        }

        var frameSeconds: Double { Double(frameLength) / sampleRate }

        /// Seconds of voiced frames between `start` and `end`.
        func voicedSeconds(from start: Double, to end: Double) -> Double {
            let first = max(0, Int((start / frameSeconds).rounded(.down)))
            let last = min(levels.count, Int((end / frameSeconds).rounded(.up)))
            guard first < last else { return 0 }
            var voiced = 0
            for frame in first..<last where levels[frame] > soundLevel && periodicity(frame: frame) >= Self.voicedPeriodicity {
                voiced += 1
            }
            return Double(voiced) * frameSeconds
        }

        /// Highest normalized autocorrelation of the frame for a pitch period between
        /// `highestPitch` and `lowestPitch`, without the mean, corrected for the shorter overlap.
        func periodicity(frame: Int) -> Float {
            let start = frame * frameLength
            guard start + frameLength <= samples.count else { return 0 }
            var mean: Float = 0
            for index in start..<(start + frameLength) { mean += samples[index] }
            mean /= Float(frameLength)
            var centered = [Float](repeating: 0, count: frameLength)
            var energy: Float = 0
            for index in 0..<frameLength {
                let value = samples[start + index] - mean
                centered[index] = value
                energy += value * value
            }
            guard energy > 1e-10 else { return 0 }
            let shortest = max(1, Int(sampleRate / Self.highestPitch))
            let longest = min(frameLength - 1, Int(sampleRate / Self.lowestPitch))
            guard shortest < longest else { return 0 }
            var best: Float = 0
            centered.withUnsafeBufferPointer { values in
                for lag in shortest...longest {
                    var sum: Float = 0
                    for index in 0..<(frameLength - lag) { sum += values[index] * values[index + lag] }
                    let corrected = sum * Float(frameLength) / Float(frameLength - lag)
                    best = max(best, corrected / energy)
                }
            }
            return best
        }
    }

    // MARK: - Lowercase style

    /// Fewer words than this in lowercase are no sign of the lowercase style.
    static let lowercaseStyleWords = 4

    /// The first word with a capital letter, as decoding prefix, when Whisper wrote the whole
    /// dictation in its lowercase style: not a single capital letter in at least
    /// `lowercaseStyleWords` words, usually without punctuation, too ("dennoch sollten sie den
    /// rat von behörden befolgen alle schilder beachten"). The model picks that style with its
    /// first word and keeps it to the end; on the same German recordings it came and went with
    /// how much silence was around the speech. Decoding again with the first word capitalized
    /// brings back capitals and punctuation.
    ///
    /// Only for one window: WhisperKit puts the prefix at the start of every window, so on a
    /// dictation longer than 30 seconds it would repeat the word.
    static func capitalizedStart(of segments: [Segment]) -> String? {
        guard !segments.isEmpty, Set(segments.map(\.window)).count == 1 else { return nil }
        return capitalizedStart(of: text(segments))
    }

    /// Nil for text with any capital letter, for text mostly in a script without case and for
    /// fewer than `lowercaseStyleWords` words.
    static func capitalizedStart(of text: String) -> String? {
        let words = text.split(whereSeparator: \.isWhitespace)
        let letters = text.filter(\.isLetter)
        guard words.count >= lowercaseStyleWords,
              !text.contains(where: \.isUppercase),
              letters.filter(\.isLowercase).count * 2 >= letters.count,
              let first = words.first, let initial = first.first, initial.isLowercase else { return nil }
        return " " + initial.uppercased() + first.dropFirst()
    }

    /// True when the decoding with a capitalized start can replace the first one: one window,
    /// out of the lowercase style (a capital after the first letter, or punctuation), and the
    /// same words. A forced start may change the decoding, and a lost "nicht" is worse than
    /// lost capitals, see `sameWords`.
    static func isCasedRetry(_ retry: [Segment], of first: [Segment]) -> Bool {
        guard !retry.isEmpty, Set(retry.map(\.window)).count == 1 else { return false }
        return isCasedRetry(text(retry), of: text(first))
    }

    static func isCasedRetry(_ retry: String, of first: String) -> Bool {
        let body = retry.drop(while: \.isWhitespace).dropFirst()
        guard body.contains(where: \.isUppercase) || body.contains(where: { ".?!,".contains($0) }) else { return false }
        return sameWords(retry, first)
    }

    /// Most letters the retry may miss compared to the first result.
    static let missingLettersAllowed = 3

    /// True when two transcripts say the same, apart from case, punctuation, spaces and a few
    /// letters: letters and digits, lowercased, differ by at most one in 20 and the retry
    /// misses at most `missingLettersAllowed` of them ("so dass" and "sodass", "kontinuum" and
    /// "Continuum" pass; a dropped "nicht" does not).
    static func sameWords(_ retry: String, _ first: String) -> Bool {
        let a = letters(first), b = letters(retry)
        guard b.count + missingLettersAllowed >= a.count else { return false }
        return editDistance(a, b) <= max(missingLettersAllowed, a.count / 20)
    }

    private static func letters(_ text: String) -> [Character] {
        Array(text.lowercased().filter { $0.isLetter || $0.isNumber })
    }

    private static func editDistance(_ a: [Character], _ b: [Character]) -> Int {
        guard !a.isEmpty else { return b.count }
        guard !b.isEmpty else { return a.count }
        var previous = Array(0...b.count)
        var current = [Int](repeating: 0, count: b.count + 1)
        for i in 1...a.count {
            current[0] = i
            for j in 1...b.count {
                current[j] = min(previous[j] + 1, current[j - 1] + 1, previous[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1))
            }
            swap(&previous, &current)
        }
        return previous[b.count]
    }
}
