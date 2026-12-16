import Foundation

/// Where Cohere Transcribe 2 Nano lies on disk, in both apps, and how an install of the
/// previous export (`CohereNanoFiles.previousFiles`) gives way to the pinned one.
///
/// The model of `CohereNanoFiles.revision` lives in `q8-<commit>` under `parent` and downloads
/// into `download-<commit>` next to it, so a download of another export never mixes with it.
/// A previous install keeps working until the pinned export is complete; then it goes
/// (`removePreviousIfReplaced`). The weights of both exports are the same bytes, so a
/// replacement copies them from the previous install (`previousCopy(of:)`) and downloads only
/// the changed graphs, about 1.5 MB.
///
/// Foundation only: the apps and the unit tests compile it.
struct CohereNanoInstall: Sendable {
    /// A folder an earlier build installed the previous export into.
    struct Previous: Sendable {
        /// Holds the model files.
        let files: URL
        /// Removed with it: `files` or a folder around it that only this install used.
        let folder: URL
    }

    enum Build: Equatable, Sendable {
        /// `CohereNanoFiles.files`, complete in `currentDirectory`.
        case current
        /// `CohereNanoFiles.previousFiles`, complete in this folder.
        case previous(URL)
    }

    /// Holds the model folder of the pinned export and its download folder.
    let parent: URL
    let previous: [Previous]
    /// Unfinished downloads of earlier builds. Nothing reads them any more.
    let leftovers: [URL]

    var currentDirectory: URL {
        parent.appendingPathComponent("q8-\(CohereNanoFiles.revision.prefix(12))", isDirectory: true)
    }

    /// Verified files of an unfinished download of the pinned export. A download that was cut
    /// short goes on from here; only a complete one moves to `currentDirectory`.
    var stagingDirectory: URL {
        parent.appendingPathComponent("download-\(CohereNanoFiles.revision.prefix(12))", isDirectory: true)
    }

    /// The export to load: the pinned one when complete, else a complete previous install,
    /// nil when there is none. Sizes only, no hashing (each file was checked when it arrived).
    var installed: Build? {
        if CohereNanoFiles.hasAllFiles(in: currentDirectory) { return .current }
        return previousDirectory.map(Build.previous)
    }

    /// The folder `installed` names.
    var installedDirectory: URL? {
        switch installed {
        case .current: currentDirectory
        case .previous(let directory): directory
        case nil: nil
        }
    }

    /// A previous install is in use and the pinned export is not complete yet.
    var needsUpgrade: Bool {
        if case .previous = installed { return true }
        return false
    }

    /// A complete previous install, also while the pinned export is complete next to it.
    var previousDirectory: URL? {
        previous.map(\.files).first { CohereNanoFiles.hasAll(CohereNanoFiles.previousFiles, in: $0) }
    }

    /// The folder holds either export completely (the keyboard's copy is checked with this).
    static func isComplete(_ directory: URL) -> Bool {
        CohereNanoFiles.hasAllFiles(in: directory) || CohereNanoFiles.hasAll(CohereNanoFiles.previousFiles, in: directory)
    }

    /// The file of a previous install with the same bytes as `file`, if one is on disk with
    /// its size. Its hash is checked after it is copied, never trusted.
    func previousCopy(of file: CohereNanoFiles.File) -> URL? {
        guard let same = CohereNanoFiles.previousFile(sameAs: file) else { return nil }
        for folder in previous.map(\.files) {
            let url = folder.appendingPathComponent(same.path)
            if CohereNanoFiles.size(of: url) == same.size { return url }
        }
        return nil
    }

    /// Moves a complete download into place in one step, replacing a half folder.
    func installStaged() throws {
        guard CohereNanoFiles.hasAllFiles(in: stagingDirectory) else {
            throw CohereNanoDownload.Failure.fileMismatch(L("unvollständig"))
        }
        let fileManager = FileManager.default
        if fileManager.fileExists(atPath: currentDirectory.path) {
            try fileManager.removeItem(at: currentDirectory)
        }
        try fileManager.moveItem(at: stagingDirectory, to: currentDirectory)
    }

    /// Deletes the previous install and the leftovers once the pinned export is complete.
    /// Does nothing before: until then the previous install is the one in use.
    @discardableResult
    func removePreviousIfReplaced() -> Bool {
        guard installed == .current else { return false }
        let fileManager = FileManager.default
        for folder in previous.map(\.folder) + leftovers where fileManager.fileExists(atPath: folder.path) {
            try? fileManager.removeItem(at: folder)
        }
        return true
    }

    /// Deletes unfinished downloads of earlier builds. Always safe: no build reads them.
    func removeLeftovers() {
        let fileManager = FileManager.default
        for folder in leftovers where fileManager.fileExists(atPath: folder.path) {
            try? fileManager.removeItem(at: folder)
        }
    }
}
