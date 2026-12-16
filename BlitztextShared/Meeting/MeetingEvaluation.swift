import Foundation

/// Where the iPhone meeting flow stands. Kept here, without UIKit, so the rules for starting an
/// evaluation can be checked in tests.
enum MeetingPhase: Equatable {
    case idle
    case recording(startedAt: Date)
    case processing(step: String, progress: Double?)
    /// iOS ended the background time during an evaluation: what was done is kept, the
    /// evaluation goes on when the app is in front again.
    case interrupted(UUID)
    case done(UUID)
    case failed(String, meetingID: UUID?)

    enum EvaluationStart {
        /// "Stopp und auswerten" or a call that ended the recording: the phase is still
        /// `.recording` when the evaluation starts.
        case afterRecording
        /// "Jetzt auswerten", "Auswertung fortsetzen", "Erneut auswerten" or the return to the
        /// foreground.
        case byUser
    }

    /// Never two evaluations at once, and never one while a recording runs, except the
    /// recording that just ended.
    func allowsEvaluation(_ start: EvaluationStart) -> Bool {
        switch self {
        case .processing: false
        case .recording: start == .afterRecording
        case .idle, .interrupted, .done, .failed: true
        }
    }
}

/// Results of finished steps of an evaluation that is not on disk yet, so an evaluation stopped
/// for the background goes on after the last finished step instead of from the start. Only
/// for the running app session; once the transcript is saved they are dropped.
@MainActor
final class MeetingStepResults {
    var words: [UUID: [TimedWord]] = [:]
    var speakers: [UUID: [SpeakerTurn]] = [:]

    func forget(_ meetingID: UUID) {
        words[meetingID] = nil
        speakers[meetingID] = nil
    }
}

/// The order of a meeting evaluation on the iPhone, kept apart from models and UI so it can be
/// checked in tests. The transcript is saved as soon as it exists, before the summary, which
/// takes the longest on a long meeting: if the app is closed or stopped by iOS during the
/// summary, the transcript stays. A meeting that already has its transcript (an evaluation
/// that stopped during the summary) goes on with the summary and needs no recording.
///
/// A stop (task cancelled) takes effect before the next step starts. A step that still
/// finishes keeps its result: words and speakers in `steps`, a summary in the record.
@MainActor
struct MeetingEvaluation {
    /// The words with their times, from the recording.
    var recognizeWords: @MainActor (MeetingRecord) async throws -> [TimedWord]
    /// Who speaks when; empty when speaker detection did not work. Throws only for a stop.
    var detectSpeakers: @MainActor (MeetingRecord) async throws -> [SpeakerTurn]
    /// The transcript by person. Throws when nothing was recognized.
    var makeTranscript: @MainActor ([TimedWord], [SpeakerTurn]) throws -> [MeetingTurn]
    /// Writes summary or note into the record.
    var summarize: @MainActor (inout MeetingRecord) async -> Void
    /// Saves the record and says whether it reached the disk.
    var save: @MainActor (MeetingRecord) -> Bool
    let steps: MeetingStepResults

    enum Failure: LocalizedError, Equatable {
        /// The meeting could not be written, e.g. the iPhone is full. The recording stays.
        case notSaved

        var errorDescription: String? {
            L("Das Ergebnis ließ sich nicht sichern, vielleicht ist der Speicher des iPhones voll. Die Aufnahme bleibt erhalten. Bitte Speicher freigeben und erneut auswerten.")
        }
    }

    /// Returns the evaluated meeting, saved. Throws `CancellationError` for a stop (the meeting
    /// stays "not evaluated" with what is done) and `Failure.notSaved` when a write failed.
    func run(_ start: MeetingRecord, summarizes: Bool) async throws -> MeetingRecord {
        var record = start
        let id = record.id
        if record.turns.isEmpty {
            let words: [TimedWord]
            if let finished = steps.words[id] {
                words = finished
            } else {
                try Task.checkCancellation()
                words = try await recognizeWords(record)
                steps.words[id] = words
            }
            let speakers: [SpeakerTurn]
            if let finished = steps.speakers[id] {
                speakers = finished
            } else {
                try Task.checkCancellation()
                speakers = try await detectSpeakers(record)
                steps.speakers[id] = speakers
            }
            do {
                record.turns = try makeTranscript(words, speakers)
            } catch {
                // Nothing recognized: the next try recognizes again (maybe with another
                // language or model) instead of reusing the empty result.
                steps.forget(id)
                throw error
            }
            record.status = .pending
            guard save(record) else { throw Failure.notSaved }
            steps.forget(id)
        }
        if summarizes && record.summary == nil {
            try Task.checkCancellation()
            await summarize(&record)
            // A summary that came back stays. One cut off by the stop would only say it
            // failed: drop the note, it goes on later.
            if Task.isCancelled && record.summary == nil { throw CancellationError() }
        }
        record.status = .done
        guard save(record) else { throw Failure.notSaved }
        return record
    }
}
