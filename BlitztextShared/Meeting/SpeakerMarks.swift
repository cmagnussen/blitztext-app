import Foundation

/// A name the user picked during a meeting as "speaking right now". `time` is the position in
/// the recording (file time: a pause is not in the file, so it is not counted), never the clock.
struct SpeakerMark: Codable, Equatable, Sendable {
    let time: TimeInterval
    let name: String
}

/// Turns the names marked during a meeting into names for the detected speakers, so the
/// transcript says "Anna" instead of "Person 2" without renaming afterwards from memory.
///
/// A person presses a moment after someone starts talking, and that someone goes on talking
/// after the press. So a mark looks a little ahead: the turn it falls into when that turn
/// goes on, otherwise whoever talks most just around and after it. Several marks on one
/// speaker vote; the marks are a help for naming, the detection of the voices stays as it is.
enum SpeakerMarks {
    /// Where a mark looks for its speaker. Measured on meeting recordings with marks placed a
    /// human reaction time after a speaker started (`docs/benchmarks/speaker-marks/README.md`).
    struct Window: Equatable, Sendable {
        /// A turn that contains the mark and goes on at least this long after it is the one meant.
        var holdAfter: TimeInterval
        /// Otherwise the speaker with the most speech from `before` seconds before the mark
        /// to `after` seconds after it.
        var before: TimeInterval
        var after: TimeInterval
        /// Without speech in that window, the closest turn within `reach` seconds; with none,
        /// the mark is dropped (marked during a silence).
        var reach: TimeInterval
    }

    static let window = Window(holdAfter: 1, before: 1, after: 4, reach: 5)

    /// The speaker a mark at `time` means, nil when nobody talks near it.
    static func speaker(at time: TimeInterval, in turns: [SpeakerTurn], window: Window = window) -> Int? {
        // Online meetings bring the own microphone's turns, which may overlap the others'.
        let containing = turns.filter { $0.start <= time && time <= $0.end }
        if let turn = containing.max(by: { $0.end < $1.end }), turn.end - time >= window.holdAfter {
            return turn.speaker
        }
        let seconds = speech(in: (time - window.before)...(time + window.after), turns: turns)
        if let best = seconds.max(by: { ($0.value, -$0.key) < ($1.value, -$1.key) }), best.value > 0 {
            return best.key
        }
        let closest = turns.min { distance(time, $0) < distance(time, $1) }
        guard let closest, distance(time, closest) <= window.reach else { return nil }
        return closest.speaker
    }

    /// The name for each speaker that marks point to.
    ///
    /// - Parameter ignoring: Speakers that never take a marked name, e.g. 0, the person at
    ///   this Mac in an online meeting: a mark on their own speech is dropped.
    /// - Returns: Per speaker the name most of its marks say; on a tie the one whose marks
    ///   cover more of that speaker's speech, then the later one. A name may go to two
    ///   speakers (one person the detection split in two); a speaker gets at most one name.
    static func names(
        marks: [SpeakerMark],
        turns: [SpeakerTurn],
        ignoring: Set<Int> = [],
        window: Window = window
    ) -> [Int: String] {
        struct Vote {
            var count = 0
            var seconds: TimeInterval = 0
            var last: TimeInterval = -.infinity
            var name = ""
        }
        var votes: [Int: [String: Vote]] = [:]
        for mark in marks.sorted(by: { $0.time < $1.time }) {
            let name = mark.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty,
                  let speaker = speaker(at: mark.time, in: turns, window: window),
                  !ignoring.contains(speaker) else { continue }
            let key = name.lowercased()
            var vote = votes[speaker, default: [:]][key] ?? Vote()
            vote.count += 1
            vote.seconds += speech(in: (mark.time - window.before)...(mark.time + window.after), turns: turns)[speaker] ?? 0
            vote.last = mark.time
            // The latest spelling, e.g. "anna" first and "Anna" later.
            vote.name = name
            votes[speaker, default: [:]][key] = vote
        }

        // One detected voice and several names: the detection put several people into one
        // speaker (or failed), so no single name fits it.
        let speakers = Set(turns.map(\.speaker)).subtracting(ignoring)
        let markedNames = Set(votes.values.flatMap(\.keys))
        if speakers.count < 2 && markedNames.count > 1 { return [:] }

        var result: [Int: String] = [:]
        for (speaker, byName) in votes {
            let winner = byName.values.max {
                ($0.count, $0.seconds, $0.last) < ($1.count, $1.seconds, $1.last)
            }
            if let winner { result[speaker] = winner.name }
        }
        return result
    }

    /// Stretches of speech from timed words, for a track without speaker detection: the
    /// microphone of an online meeting. Words less than `gap` apart belong to one stretch.
    static func turns(from words: [TimedWord], speaker: Int, gap: TimeInterval = 1) -> [SpeakerTurn] {
        var turns: [SpeakerTurn] = []
        for word in words.sorted(by: { $0.start < $1.start }) {
            if let last = turns.last, word.start - last.end < gap {
                turns[turns.count - 1] = SpeakerTurn(speaker: speaker, start: last.start, end: max(last.end, word.end))
            } else {
                turns.append(SpeakerTurn(speaker: speaker, start: word.start, end: word.end))
            }
        }
        return turns
    }

    /// Seconds of speech per speaker within `range`.
    private static func speech(in range: ClosedRange<TimeInterval>, turns: [SpeakerTurn]) -> [Int: TimeInterval] {
        var seconds: [Int: TimeInterval] = [:]
        for turn in turns {
            let overlap = min(turn.end, range.upperBound) - max(turn.start, range.lowerBound)
            if overlap > 0 { seconds[turn.speaker, default: 0] += overlap }
        }
        return seconds
    }

    private static func distance(_ time: TimeInterval, _ turn: SpeakerTurn) -> TimeInterval {
        time < turn.start ? turn.start - time : max(0, time - turn.end)
    }
}

extension MeetingRecord {
    /// Writes the marked names to the speakers of a fresh transcript, before the summary, so it
    /// already uses them. A speaker the user has named keeps that name, and only speakers with
    /// a part in the transcript get one: a name on a silent number would go to "Neue Person"
    /// (`MeetingRecord.reassign`).
    mutating func applySpeakerMarks(turns detected: [SpeakerTurn], ignoring: Set<Int> = []) {
        guard let marks = speakerMarks, !marks.isEmpty else { return }
        let speaking = Set(turns.map(\.speaker))
        for (speaker, name) in SpeakerMarks.names(marks: marks, turns: detected, ignoring: ignoring)
        where speaking.contains(speaker) {
            let existing = speakerNames[speaker]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if existing.isEmpty { speakerNames[speaker] = name }
        }
    }

    /// The names marked in this meeting, in the order they were first used.
    var markedNames: [String] {
        var seen: Set<String> = []
        return (speakerMarks ?? []).compactMap { mark in
            let name = mark.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty, seen.insert(name.lowercased()).inserted else { return nil }
            return name
        }
    }
}
