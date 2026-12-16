import Foundation

/// Removing a downloaded speech model in Settings > Modelle, as on the iPhone: Whisper and
/// Cohere Nano can go, Parakeet Ultra stays (it is the default and meetings always use it).
///
/// Removing never leaves Blitztext without a model: it is only offered while Parakeet is on
/// this Mac, and a removed model that was selected hands dictation to Parakeet first. While a
/// model downloads or a dictation or audio file is being transcribed, nothing is removed.
///
/// Foundation only, so the test bundle compiles it without the app.
enum SpeechModelRemoval {
    /// Why a model cannot be removed right now. Nil when it can.
    enum Block: Equatable {
        /// Parakeet is the default and the meeting model.
        case isDefault
        /// Without Parakeet on this Mac, removing this model may leave none to dictate with.
        case needsParakeet
        case downloading
        case transcribing
        case removing

        /// - Parameter parakeet: Parakeet's display name ("Parakeet Ultra").
        func message(parakeet: String) -> String {
            switch self {
            case .isDefault:
                return L("Standardmodell, bleibt auf diesem Mac. Meetings nutzen es immer.")
            case .needsParakeet:
                return L("Erst \(parakeet) laden, dann lassen sich andere Modelle entfernen.")
            case .downloading:
                return L("Während ein Modell geladen wird, lässt sich keines entfernen.")
            case .transcribing:
                return L("Während Blitztext transkribiert, lässt sich kein Modell entfernen.")
            case .removing:
                return L("Ein Modell wird gerade entfernt.")
            }
        }
    }

    /// What the app is doing that matters for removing a model.
    struct Situation: Equatable {
        var parakeetInstalled: Bool
        var isDownloading: Bool
        var isTranscribing: Bool
        var isRemoving: Bool
    }

    static func block(removing modelName: String, parakeetModelName: String, in situation: Situation) -> Block? {
        if modelName == parakeetModelName { return .isDefault }
        if situation.isRemoving { return .removing }
        if situation.isDownloading { return .downloading }
        if situation.isTranscribing { return .transcribing }
        if !situation.parakeetInstalled { return .needsParakeet }
        return nil
    }

    /// The model selected once `removed` is gone: Parakeet when `removed` is the selected model
    /// (`sameModel` treats both builds of Whisper Large v3 Turbo as one entry), else unchanged.
    static func selection(
        afterRemoving removed: String,
        selected: String,
        parakeetModelName: String,
        sameModel: (String, String) -> Bool = (==)
    ) -> String {
        sameModel(removed, selected) ? parakeetModelName : selected
    }

    /// The confirmation text: what goes, what it frees and what happens to dictation.
    static func confirmation(displayName: String, bytes: Int64?, isSelected: Bool, parakeet: String) -> String {
        var parts: [String] = []
        if let bytes {
            parts.append(L("Gibt \(formattedSize(bytes)) auf diesem Mac frei."))
        }
        if isSelected {
            parts.append(L("Diktate nutzen danach \(parakeet)."))
        }
        parts.append(L("Du kannst \(displayName) später wieder laden."))
        return parts.joined(separator: " ")
    }

    /// "626 MB", "4,3 GB": decimal units as the Finder shows them, German decimal comma.
    static func formattedSize(_ bytes: Int64) -> String {
        let megabytes = Double(bytes) / 1_000_000
        if megabytes < 999.5 {
            return "\(max(1, Int(megabytes.rounded()))) MB"
        }
        let gigabytes = (megabytes / 100).rounded() / 10
        return String(format: "%.1f GB", gigabytes).replacingOccurrences(of: ".", with: ",")
    }

    /// Bytes the files in `folders` take on disk. Missing folders count as zero; nil when none
    /// of them exists.
    static func size(of folders: [URL], fileManager: FileManager = .default) -> Int64? {
        var total: Int64 = 0
        var found = false
        for folder in folders where fileManager.fileExists(atPath: folder.path) {
            found = true
            let keys: [URLResourceKey] = [.totalFileAllocatedSizeKey, .fileAllocatedSizeKey, .isRegularFileKey]
            guard let enumerator = fileManager.enumerator(at: folder, includingPropertiesForKeys: keys) else { continue }
            for case let url as URL in enumerator {
                guard let values = try? url.resourceValues(forKeys: Set(keys)), values.isRegularFile == true else { continue }
                total += Int64(values.totalFileAllocatedSize ?? values.fileAllocatedSize ?? 0)
            }
        }
        return found ? total : nil
    }

    enum Failure: LocalizedError, Equatable {
        /// A folder is still there after the removal.
        case leftBehind

        var errorDescription: String? {
            L("Das Modell ließ sich nicht vollständig entfernen. Bitte noch einmal versuchen.")
        }
    }

    /// Removes every folder in `folders` with all it holds. A missing folder counts as removed.
    /// Throws `Failure.leftBehind` when one of them is still there afterwards, after trying all.
    static func remove(_ folders: [URL], fileManager: FileManager = .default) throws {
        var leftBehind = false
        for folder in folders {
            if fileManager.fileExists(atPath: folder.path) {
                try? fileManager.removeItem(at: folder)
            }
            if fileManager.fileExists(atPath: folder.path) {
                leftBehind = true
            }
        }
        if leftBehind { throw Failure.leftBehind }
    }
}
