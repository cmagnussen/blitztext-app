import Foundation
import Observation
#if os(iOS)
import AVFoundation
#endif

struct MeetingRecord: Codable, Equatable, Identifiable {
    enum Status: String, Codable {
        /// Audio is kept until processing succeeds, so an interrupted meeting can be retried.
        case pending
        case done
    }

    let id: UUID
    let createdAt: Date
    var title: String
    var duration: TimeInterval
    var status: Status
    var turns: [MeetingTurn] = []
    var speakerNames: [Int: String] = [:]
    var summary: String?
    /// Why the summary is missing, e.g. no language model available.
    var summaryNote: String?
    /// The live notes as they stood when the recording ended, for the Markdown file.
    /// Optional, so meetings stored before keep loading.
    var liveNotes: String?
    /// When a recording without a record came back as this meeting (iPhone,
    /// `MeetingStore.adoptableRecordings`). Its 30 days wait from here, not from the recording.
    var adoptedAt: Date?
    /// Who was speaking, marked by the user while recording (`SpeakerMarks`). Optional like
    /// `liveNotes`, so meetings stored before keep loading; older versions skip the key.
    var speakerMarks: [SpeakerMark]?

    /// "Meeting am 17. Okt. 2026, 11:58" in the UI language, whatever the system language.
    /// Stored with the meeting: a meeting keeps the title it got.
    static func title(startedAt date: Date, in language: UILanguage = UIText.language) -> String {
        L("Meeting am \(dateText(date, in: language))", in: language)
    }

    /// The title a meeting gets from its start, in any UI language: renaming it to that is not
    /// a renaming.
    static func isDateTitle(_ title: String, startedAt date: Date) -> Bool {
        UILanguage.allCases.contains { title == Self.title(startedAt: date, in: $0) }
    }

    /// "27. Okt. 2026, 14:07".
    static func dateText(_ date: Date, in language: UILanguage = UIText.language) -> String {
        date.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened, locale: language.locale()))
    }

    /// "Interview Müller" for "Interview Müller.m4a", for a meeting evaluated from a file;
    /// the date title when the name is empty.
    static func title(forFile url: URL, now: Date = Date()) -> String {
        let name = url.deletingPathExtension().lastPathComponent.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? title(startedAt: now) : name
    }

    /// The name on screen and in what the user copies or saves, in the UI language. Speaker 0
    /// is the microphone in an online meeting, the person at this Mac.
    func name(for speaker: Int) -> String {
        if let custom = customName(for: speaker) { return custom }
        return speaker == 0 ? L("Ich") : L("Person \(speaker)")
    }

    /// The name in the transcript for a language model: German as always, whatever the UI
    /// language, so summaries and live notes do not change with it.
    func modelName(for speaker: Int) -> String {
        if let custom = customName(for: speaker) { return custom }
        return speaker == 0 ? "Ich" : "Person \(speaker)"
    }

    private func customName(for speaker: Int) -> String? {
        let custom = speakerNames[speaker]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return custom.isEmpty ? nil : custom
    }

    var speakers: [Int] {
        Array(Set(turns.map(\.speaker))).sorted()
    }

    /// Gives one part to another person (`[MeetingTurn].reassign`). A name nobody speaks under
    /// any more goes with the last part, so "Neue Person", which may get that number again,
    /// starts without a stranger's name.
    @discardableResult
    mutating func reassign(turn id: UUID, to speaker: Int) -> Bool {
        guard turns.reassign(turn: id, to: speaker) else { return false }
        let speaking = Set(turns.map(\.speaker))
        speakerNames = speakerNames.filter { speaking.contains($0.key) }
        return true
    }

    /// "Name: text" per turn, the form used for the summary (`modelName`).
    var transcriptText: String {
        transcriptText(ownName: nil)
    }

    /// For a language model: the person at this Mac ("Ich") appears as `ownName` unless
    /// renamed, so the tasks they take on are assigned to them and not to a stranger.
    func transcriptText(ownName: String?) -> String {
        turns.map { turn in
            let name = turn.speaker == 0 && customName(for: 0) == nil ? (ownName ?? modelName(for: 0)) : modelName(for: turn.speaker)
            return "\(name): \(turn.text)"
        }.joined(separator: "\n\n")
    }

    /// "Name: text" per turn with the names shown on screen, for copying and sharing.
    var displayTranscriptText: String {
        turns.map { "\(name(for: $0.speaker)): \($0.text)" }.joined(separator: "\n\n")
    }

    /// Title and transcript by person, e.g. to continue in another AI app.
    var transcriptShareText: String {
        title + "\n\n" + displayTranscriptText
    }

    var shareText: String {
        var parts = [title]
        if let summary { parts.append(summary) }
        parts.append(L("Transkript") + "\n\n" + displayTranscriptText)
        return parts.joined(separator: "\n\n")
    }

    /// "42 Min., 2 Personen".
    var overview: String {
        MeetingMarkdown.overview(duration: duration, people: speakers.count)
    }

    /// The result as a Markdown file, with the time of every turn. The copied texts and the
    /// transcript for the summary stay as they are. A renamed meeting has no date in its title
    /// any more; the file keeps it in front of the overview.
    var markdown: String { markdownDocument.markdown }

    var markdownDocument: MeetingMarkdown.Document {
        let dated = Self.isDateTitle(title, startedAt: createdAt) ? overview : Self.dateText(createdAt) + " \u{00B7} " + overview
        return MeetingMarkdown.Document(
            title: title,
            overview: dated,
            summary: summary,
            liveNotes: liveNotes,
            turns: turns.map { MeetingMarkdown.Turn(start: $0.start, name: name(for: $0.speaker), text: $0.text) }
        )
    }

    var audioURL: URL {
        MeetingStore.directoryURL.appendingPathComponent("\(id.uuidString).wav")
    }

    /// What the Mac played during an online meeting, i.e. the other side.
    var systemAudioURL: URL {
        MeetingStore.directoryURL.appendingPathComponent("\(id.uuidString)-system.caf")
    }
}

/// Meetings stay on the device: on the iPhone protected by iOS Data Protection, on the Mac
/// encrypted like the history, with the Keychain file key (`KeychainService`,
/// `SealedStoreFiles`).
@Observable
@MainActor
final class MeetingStore {
    private(set) var meetings: [MeetingRecord] = []
    /// False for previews and snapshots: nothing is read from or written to disk.
    private let isPersistent: Bool
    /// Set by the Mac cleanup: the meetings are gone and nothing is written for the rest of the
    /// session (`closeForCleanup`).
    private var isClosed = false

    nonisolated static var directoryURL: URL {
        #if os(macOS)
        AppSupportPaths.appSupportDirectoryURL.appendingPathComponent("Meetings", isDirectory: true)
        #else
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            .appendingPathComponent("Blitztext/Meetings", isDirectory: true)
        #endif
    }

    /// Keeps a recording out of Time Machine and iCloud backups: it is unencrypted and goes
    /// once the meeting is evaluated, a copy in a backup would not. On the Mac only the audio
    /// files; the encrypted meetings in the same folder stay in the backup. On the iPhone the
    /// whole folder: transcripts, names and summaries are plain JSON there, protected by iOS
    /// Data Protection, and stay on this iPhone. The mark is on the folder, so the atomic
    /// writes of `meetings.json` keep it.
    nonisolated static func excludeFromBackup(_ url: URL) {
        var url = url
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? url.setResourceValues(values)
    }

    /// Audio of a meeting that was never evaluated is kept this long for a later evaluation,
    /// then deleted, on the Mac and on the iPhone. Transcripts and summaries are not affected.
    nonisolated static let pendingAudioRetention: TimeInterval = 30 * 24 * 60 * 60

    #if os(iOS)
    /// When this iPhone first ran a build whose result page offers "Jetzt auswerten" for a
    /// meeting that was not evaluated. Up to 1.2.4 a meeting whose evaluation was cut off
    /// (app closed or stopped by iOS) had no way back, so its 30 days count from here, not
    /// from the meeting.
    nonisolated static let retryAvailableSinceKey = "MeetingStore.retryAvailableSince"

    /// The stored date, or `now`, stored on the first call.
    nonisolated static func retryAvailableSince(in defaults: UserDefaults = .standard, now: Date = Date()) -> Date {
        if let stored = defaults.object(forKey: retryAvailableSinceKey) as? Date { return stored }
        defaults.set(now, forKey: retryAvailableSinceKey)
        return now
    }
    #endif

    #if os(macOS)
    private let files: SealedStoreFiles
    /// The stored meetings did not open because the Keychain did not give the file key: the
    /// file stays untouched, and the meetings of this session wait in the side file until the
    /// key is back (`SealedStoreFiles`). They are on disk there, so their audio may go.
    private var isLockedOut = false

    nonisolated static var files: SealedStoreFiles {
        .keychain(
            main: directoryURL.appendingPathComponent(".meetings"),
            pending: directoryURL.appendingPathComponent(".meetings-pending")
        )
    }

    /// - Parameter files: Where the meetings live; tests pass a folder of their own.
    init(persistent: Bool = true, files: SealedStoreFiles = MeetingStore.files) {
        isPersistent = persistent
        self.files = files
        guard persistent else { return }
        // The folder the records live in: Application Support, or a test's own folder.
        let directory = files.mainURL.deletingLastPathComponent()
        var recordsAreComplete = true
        switch files.readMain([MeetingRecord].self) {
        case .value(let stored):
            meetings = stored
        case .missing:
            // `readMain` also says missing when an existing file could not be read at all.
            recordsAreComplete = !FileManager.default.fileExists(atPath: files.mainURL.path)
        case .unreadable:
            recordsAreComplete = false
            // Most likely sealed with the Keychain key the Keychain did not give: leave the
            // file. Another Mac's key or a later format: keep it aside, never overwrite it.
            if files.keyIsUnavailable() {
                isLockedOut = true
            } else {
                files.moveMainAside()
            }
        }
        // Recorded while an earlier session could not open the meetings.
        if let pending = files.readPending([MeetingRecord].self) {
            meetings = LockedOutMerge.merged(meetings, pending, date: \.createdAt)
            save()
        }
        migrateSpeakerLabels()
        // Meetings saved with a machine-derived key move to the Keychain key now, not only
        // with the next change.
        if !isLockedOut {
            files.migrateLegacy(files.mainURL)
        }
        // With the records unreadable (locked out, or kept aside), every recording would look
        // orphaned: keep them.
        if recordsAreComplete {
            removeStaleAudio(in: directory)
        }
    }

    #else
    nonisolated private static var fileURL: URL { directoryURL.appendingPathComponent("meetings.json") }

    init(persistent: Bool = true) {
        isPersistent = persistent
        guard persistent else { return }
        // Installations before this build kept transcripts and summaries in backups. A missing
        // folder gets the mark when the first meeting is saved.
        Self.excludeFromBackup(Self.directoryURL)
        // Stored at the first launch of this build, with or without meetings.
        let retrySince = Self.retryAvailableSince()
        guard FileManager.default.fileExists(atPath: Self.fileURL.path) else {
            // No records: a recording here lost its record (the first write failed).
            let adopted = adoptRecordings()
            removeStaleAudio(in: Self.directoryURL, retryAvailableSince: retrySince, keeping: adopted)
            return
        }
        if let data = try? Data(contentsOf: Self.fileURL),
           let meetings = try? JSONDecoder().decode([MeetingRecord].self, from: data) {
            self.meetings = meetings
        } else {
            // Never overwrite meetings that only this build cannot read (a later format):
            // keep the file aside so they can still be recovered. Their recordings stay too.
            // If it cannot be moved, nothing is written over it this session.
            writesAreBlocked = !Self.moveAside(Self.fileURL)
            return
        }
        migrateSpeakerLabels()
        let adopted = adoptRecordings()
        removeStaleAudio(in: Self.directoryURL, retryAvailableSince: retrySince, keeping: adopted)
    }

    /// Meetings.json could not be read and not be moved aside: saving would replace it.
    private var writesAreBlocked = false

    /// Moves an unreadable meetings file to `<name>.unreadable-<time>-<random>`, a name no
    /// earlier move took. Returns whether the file is out of the way.
    nonisolated static func moveAside(_ url: URL, now: Date = Date()) -> Bool {
        let stamp = Int(now.timeIntervalSince1970)
        let aside = url.deletingLastPathComponent()
            .appendingPathComponent(url.lastPathComponent + ".unreadable-\(stamp)-\(UUID().uuidString.prefix(8))")
        do {
            try FileManager.default.moveItem(at: url, to: aside)
            return true
        } catch {
            return !FileManager.default.fileExists(atPath: url.path)
        }
    }

    /// A finished recording lies in the folder from "Stopp und auswerten" on; its record is
    /// written right after. If that write failed (a full iPhone) and the app ended, the
    /// recording had no record and the next launch deleted it. Now it comes back as a meeting
    /// that was not evaluated, with "Jetzt auswerten", and waits like one. Returns the meetings
    /// taken back: this launch never deletes their recordings.
    private func adoptRecordings() -> Set<UUID> {
        let adopted = Self.adoptableRecordings(in: Self.directoryURL, meetings: meetings)
        guard !adopted.isEmpty else { return [] }
        meetings = (meetings + adopted).sorted { $0.createdAt > $1.createdAt }
        save()
        return Set(adopted.map(\.id))
    }

    /// Records for the meeting recordings in `directory` that no meeting knows: named exactly
    /// `<meeting id>.wav` like `MeetingRecord.audioURL` (the cleanup compares the same way),
    /// readable as audio and at least a second long. Recording start from the file's creation
    /// date (moving keeps it), length from the audio file. Nothing while a meetings file that
    /// could not be read lies aside: its meetings may own these recordings, which then stay
    /// protected as before.
    nonisolated static func adoptableRecordings(in directory: URL, meetings: [MeetingRecord], now: Date = Date()) -> [MeetingRecord] {
        guard let urls = try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.creationDateKey, .contentModificationDateKey],
            options: []
        ) else { return [] }
        guard !urls.contains(where: { $0.lastPathComponent.contains(".unreadable-") }) else { return [] }
        var known = Set(meetings.map(\.id))
        return urls.sorted { $0.lastPathComponent < $1.lastPathComponent }.compactMap { file -> MeetingRecord? in
            let name = file.deletingPathExtension().lastPathComponent
            guard file.pathExtension == "wav",
                  let id = UUID(uuidString: name), id.uuidString == name,
                  !known.contains(id),
                  let audio = try? AVAudioFile(forReading: file),
                  audio.fileFormat.sampleRate > 0 else { return nil }
            let duration = Double(audio.length) / audio.fileFormat.sampleRate
            guard duration >= 1 else { return nil }
            known.insert(id)
            let values = try? file.resourceValues(forKeys: [.creationDateKey, .contentModificationDateKey])
            let startedAt = values?.creationDate ?? values?.contentModificationDate ?? Date()
            return MeetingRecord(
                id: id,
                createdAt: startedAt,
                title: MeetingRecord.title(startedAt: startedAt),
                duration: duration,
                status: .pending,
                adoptedAt: now
            )
        }
    }
    #endif

    /// Deletes audio that no meeting needs any more: files without a record (a recording cut
    /// off by a crash before the record was written), the audio of evaluated meetings (deleted
    /// right after the transcript was saved, unless that failed) and the audio of meetings that
    /// have been waiting for an evaluation longer than `pendingAudioRetention`. Runs at launch,
    /// only with the records read completely.
    private func removeStaleAudio(in directory: URL, retryAvailableSince: Date? = nil, keeping kept: Set<UUID> = []) {
        let keptNames = Set(kept.map(\.uuidString))
        for file in Self.staleAudio(in: directory, meetings: meetings, now: Date(), retryAvailableSince: retryAvailableSince)
        where !keptNames.contains(file.deletingPathExtension().lastPathComponent) {
            try? FileManager.default.removeItem(at: file)
        }
    }

    /// The recordings in `directory` that `removeStaleAudio` deletes. While a meetings file
    /// that could not be read lies aside in the folder (`*.unreadable-*`, also a side file on
    /// the Mac), a recording without a known meeting may belong to one of those meetings: it
    /// stays. Recordings of known meetings follow the rules either way. A meeting waits for its
    /// evaluation from when it was recorded or, if later, from when its recording came back
    /// (`adoptedAt`) or from `retryAvailableSince` (the
    /// iPhone: since when the app offers to evaluate it again).
    nonisolated static func staleAudio(
        in directory: URL,
        meetings: [MeetingRecord],
        now: Date,
        retryAvailableSince: Date? = nil
    ) -> [URL] {
        guard let urls = try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: nil,
            options: []
        ) else { return [] }
        let meetingsKeptAside = urls.contains { $0.lastPathComponent.contains(".unreadable-") }
        let cutoff = now.addingTimeInterval(-pendingAudioRetention)
        let known = Dictionary(meetings.map { ($0.id.uuidString, $0) }, uniquingKeysWith: { first, _ in first })
        return urls.filter { file in
            guard !file.lastPathComponent.hasPrefix("."),
                  ["wav", "caf"].contains(file.pathExtension.lowercased()) else { return false }
            var name = file.deletingPathExtension().lastPathComponent
            if name.hasSuffix("-system") { name.removeLast("-system".count) }
            guard let record = known[name] else { return !meetingsKeptAside }
            let waitingSince = max(record.createdAt, record.adoptedAt ?? .distantPast, retryAvailableSince ?? .distantPast)
            return record.status == .done || waitingSince < cutoff
        }
    }

    #if DEBUG
    /// The stored meetings for debug checks: reads only, never moves an unreadable file aside.
    static func readWithoutRepair() -> [MeetingRecord]? {
        #if os(macOS)
        if case .value(let stored) = files.readMain([MeetingRecord].self) { return stored }
        return nil
        #else
        guard let data = try? Data(contentsOf: fileURL) else { return nil }
        return try? JSONDecoder().decode([MeetingRecord].self, from: data)
        #endif
    }
    #endif

    /// Summaries written before speakers became "Person N" still name them "Sprecher N".
    private func migrateSpeakerLabels() {
        var changed = false
        for index in meetings.indices {
            guard let summary = meetings[index].summary, summary.contains("Sprecher ") else { continue }
            meetings[index].summary = summary.replacingOccurrences(
                of: #"Sprecher (\d+)"#, with: "Person $1", options: .regularExpression
            )
            changed = true
        }
        if changed { save() }
    }

    /// Forgets the meetings and takes no more writes until the app quits, for the cleanup that
    /// deletes them from disk.
    func closeForCleanup() {
        meetings = []
        isClosed = true
    }

    func meeting(id: UUID) -> MeetingRecord? {
        meetings.first { $0.id == id }
    }

    /// Returns whether the meetings reached the disk, so audio is only deleted once its
    /// transcript is safe.
    @discardableResult
    func upsert(_ record: MeetingRecord) -> Bool {
        guard !isClosed else { return false }
        #if os(iOS)
        let previous = meetings
        #endif
        if let index = meetings.firstIndex(where: { $0.id == record.id }) {
            meetings[index] = record
        } else {
            meetings.insert(record, at: 0)
        }
        guard save() else {
            #if os(iOS)
            // Show what is on disk, not a result that is only in memory. A new meeting stays:
            // its recording is on disk, and it can still be evaluated.
            if previous.contains(where: { $0.id == record.id }) {
                meetings = previous
            }
            #endif
            return false
        }
        return true
    }

    /// Sets only the summary of a meeting that still exists, so a delete or a rename made
    /// while the summary was being written is kept.
    func setSummary(_ summary: String?, note: String?, for id: UUID) {
        guard let index = meetings.firstIndex(where: { $0.id == id }) else { return }
        meetings[index].summary = summary
        meetings[index].summaryNote = note
        save()
    }

    /// Gives a meeting its own name, e.g. „Kick-off Kunde X“ (public issue #49). An empty
    /// name brings back the date title.
    func rename(id: UUID, to name: String) {
        guard let index = meetings.firstIndex(where: { $0.id == id }) else { return }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        meetings[index].title = trimmed.isEmpty ? MeetingRecord.title(startedAt: meetings[index].createdAt) : trimmed
        save()
    }

    func delete(id: UUID) {
        if let record = meeting(id: id) {
            try? FileManager.default.removeItem(at: record.audioURL)
            try? FileManager.default.removeItem(at: record.systemAudioURL)
        }
        meetings.removeAll { $0.id == id }
        save()
    }

    @discardableResult
    private func save() -> Bool {
        guard !isClosed else { return false }
        guard isPersistent else { return true }
        #if os(macOS)
        if isLockedOut {
            unlockIfKeyIsBack()
        }
        do {
            if isLockedOut {
                try files.writePending(meetings)
            } else {
                try files.writeMain(meetings)
                files.removePending()
            }
            return true
        } catch {
            return false
        }
        #else
        guard !writesAreBlocked else { return false }
        do {
            try FileManager.default.createDirectory(at: Self.directoryURL, withIntermediateDirectories: true)
            Self.excludeFromBackup(Self.directoryURL)
            let data = try JSONEncoder().encode(meetings)
            // "Until first unlock": processing may finish while the phone is locked.
            try data.write(to: Self.fileURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            return true
        } catch {
            return false
        }
        #endif
    }

    #if os(macOS)
    /// The Keychain gives the key again (asked again at most every few minutes, without UI):
    /// read the main file and take over the meetings that waited in the side file.
    private func unlockIfKeyIsBack() {
        guard !files.keyIsUnavailable() else { return }
        switch files.readMain([MeetingRecord].self) {
        case .value(let stored):
            meetings = LockedOutMerge.merged(stored, meetings, date: \.createdAt)
        case .missing:
            break
        case .unreadable:
            files.moveMainAside()
        }
        isLockedOut = false
    }
    #endif
}
