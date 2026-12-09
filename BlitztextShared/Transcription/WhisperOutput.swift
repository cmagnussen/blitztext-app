import Foundation

/// What `WhisperDictation` does with Whisper's segments, kept apart from WhisperKit so the
/// tests reach it: dropping invented segments at the end and spotting the lowercase style.
enum WhisperOutput {
    struct Segment: Equatable {
        var text: String
        /// Seconds in the audio Whisper decoded.
        var start: Double
        var end: Double
        /// The 30-second window the segment came from (WhisperKit's `seek`).
        var window: Int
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
