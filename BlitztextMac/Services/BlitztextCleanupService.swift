import Foundation
import ServiceManagement

enum BlitztextCleanupService {
    struct CleanupItemFailure: Identifiable, Equatable {
        let id = UUID()
        let url: URL
        let errorDescription: String
        /// What the message names; the file name unless the item is no file.
        var label: String?

        var name: String { label ?? url.lastPathComponent }
    }

    struct CleanupReport: Equatable {
        let removedURLs: [URL]
        let failedItems: [CleanupItemFailure]
        let knownInstallBundleURLs: [URL]

        var didSucceedFully: Bool {
            failedItems.isEmpty
        }
    }

    /// "Blitztext von diesem Mac entfernen" with local data, the documented way before deleting
    /// the app (RELEASE_MACOS.md). Also deletes the file key in the Keychain once the files it
    /// sealed are gone (`removingFileKey`).
    static func cleanupUserData() -> CleanupReport {
        removeLocalData(
            paths: [
                AppSupportPaths.settingsURL,
                AppSupportPaths.credentialsURL,
                AppSupportPaths.appSupportDirectoryURL,
                AppSupportPaths.cachesDirectoryURL,
                AppSupportPaths.preferencesURL,
                AppSupportPaths.savedApplicationStateDirectoryURL
            ],
            dataFolder: AppSupportPaths.appSupportDirectoryURL,
            unregisterLaunchAtLogin: true,
            deleteKey: KeychainService.deleteFileKey
        )
    }

    /// Removes `paths` and then the file key, unless sealed data lies behind a symbolic link
    /// (`sealedDataLink`, looked at before anything is removed). Then the data folder stays,
    /// link included, and so does the key: removing the link would leave the files at its
    /// target, and a second cleanup, finding no link any more, would delete the key they need.
    /// The result names the real target. Tests pass their own folders, remover and key.
    static func removeLocalData(
        paths: [URL],
        dataFolder: URL,
        unregisterLaunchAtLogin: Bool,
        remove: (URL) throws -> Void = { try FileManager.default.removeItem(at: $0) },
        deleteKey: () -> Bool
    ) -> CleanupReport {
        guard let linked = sealedDataLink(in: dataFolder) else {
            let report = cleanup(paths: paths, unregisterLaunchAtLogin: unregisterLaunchAtLogin, remove: remove)
            return removingFileKey(after: report, sealedFiles: dataFolder, delete: deleteKey)
        }
        let report = cleanup(
            paths: paths.filter { $0.standardizedFileURL != dataFolder.standardizedFileURL },
            unregisterLaunchAtLogin: unregisterLaunchAtLogin,
            remove: remove
        )
        let failure = CleanupItemFailure(
            url: linked.link,
            errorDescription: String(localized: "Daten liegen \u{00FC}ber einen Verweis in \(linked.target.path). Damit sie lesbar bleiben, beh\u{00E4}lt die Bereinigung den Ordner \(dataFolder.path) mit dem Verweis und den Schl\u{00FC}ssel im Schl\u{00FC}sselbund. Erst den Ordner \(linked.target.path) l\u{00F6}schen, dann erneut bereinigen."),
            label: String(localized: "Schl\u{00FC}sselbund")
        )
        return CleanupReport(
            removedURLs: report.removedURLs,
            failedItems: report.failedItems + [failure],
            knownInstallBundleURLs: report.knownInstallBundleURLs
        )
    }

    struct DataLink: Equatable {
        let link: URL
        /// Where the link leads, all links resolved.
        let target: URL
    }

    /// A symbolic link where sealed files may live and whose target exists: the data folder
    /// itself, or anything in it except the models (not sealed, often moved to another disk).
    /// A link whose target is gone holds nothing. Nil without one.
    static func sealedDataLink(in folder: URL) -> DataLink? {
        // The file's own attributes (lstat), not a cached resource value.
        func linked(_ url: URL) -> DataLink? {
            guard (try? FileManager.default.attributesOfItem(atPath: url.path)[.type] as? FileAttributeType) == .typeSymbolicLink else {
                return nil
            }
            let target = URL(fileURLWithPath: url.path).resolvingSymlinksInPath()
            guard target.path != url.path, FileManager.default.fileExists(atPath: target.path) else { return nil }
            return DataLink(link: url, target: target)
        }
        if let link = linked(folder) { return link }
        guard let items = FileManager.default.enumerator(
            at: folder, includingPropertiesForKeys: [.isSymbolicLinkKey], options: [], errorHandler: { _, _ in true }
        ) else { return nil }
        let models = folder.appendingPathComponent("models", isDirectory: true).standardizedFileURL.path
        for case let url as URL in items {
            if url.standardizedFileURL.path == models {
                items.skipDescendants()
                continue
            }
            if let link = linked(url) { return link }
        }
        return nil
    }

    /// The Keychain's file key (history, meetings, kept recordings) goes only after the folder
    /// with every file sealed with it is gone: with a file left, deleting the key would make it
    /// unreadable for good. Deleting history, meetings or kept recordings alone keeps the key,
    /// the other stores still use it.
    static func removingFileKey(after report: CleanupReport, sealedFiles folder: URL, delete: () -> Bool) -> CleanupReport {
        guard report.removedURLs.contains(folder) else { return report }
        guard delete() else {
            let failure = CleanupItemFailure(
                url: folder,
                errorDescription: String(localized: "Der Schl\u{00FC}ssel f\u{00FC}r die lokalen Dateien lie\u{00DF} sich nicht aus dem Schl\u{00FC}sselbund l\u{00F6}schen."),
                label: String(localized: "Schl\u{00FC}sselbund")
            )
            return CleanupReport(
                removedURLs: report.removedURLs,
                failedItems: report.failedItems + [failure],
                knownInstallBundleURLs: report.knownInstallBundleURLs
            )
        }
        return report
    }

    static func removeLaunchAtLoginRegistration() -> CleanupReport {
        cleanup(paths: [], unregisterLaunchAtLogin: true)
    }

    static func removeApplicationSupportFiles() -> CleanupReport {
        cleanup(
            paths: [
                AppSupportPaths.settingsURL,
                AppSupportPaths.credentialsURL,
                AppSupportPaths.appSupportDirectoryURL
            ],
            unregisterLaunchAtLogin: false
        )
    }

    static func removeCacheAndStateFiles() -> CleanupReport {
        cleanup(
            paths: [
                AppSupportPaths.cachesDirectoryURL,
                AppSupportPaths.preferencesURL,
                AppSupportPaths.savedApplicationStateDirectoryURL
            ],
            unregisterLaunchAtLogin: false
        )
    }

    static func knownInstallBundleURLs() -> [URL] {
        BlitztextInstallLocationService.knownInstallBundleURLs
    }

    /// - Parameter remove: Deletes one item; tests pass their own.
    static func cleanup(
        paths: [URL],
        unregisterLaunchAtLogin: Bool,
        remove: (URL) throws -> Void = { try FileManager.default.removeItem(at: $0) }
    ) -> CleanupReport {
        var removedURLs: [URL] = []
        var failedItems: [CleanupItemFailure] = []

        if unregisterLaunchAtLogin {
            do {
                try SMAppService.mainApp.unregister()
            } catch {
                failedItems.append(
                    CleanupItemFailure(
                        url: BlitztextInstallLocationService.bundleURL,
                        errorDescription: error.localizedDescription
                    )
                )
            }
        }

        for url in paths {
            do {
                try removeItem(at: url, using: remove)
                removedURLs.append(url)
            } catch {
                failedItems.append(
                    CleanupItemFailure(
                        url: url,
                        errorDescription: error.localizedDescription
                    )
                )
            }
        }

        return CleanupReport(
            removedURLs: removedURLs,
            failedItems: failedItems,
            knownInstallBundleURLs: BlitztextInstallLocationService.otherInstalledBundleURLs
        )
    }

    /// Removes the item; only a confirmed "no such file" counts as already gone. Before, a
    /// failed existence check (missing permission, a file system error) counted as gone too,
    /// and the file key could go while sealed files were still there.
    static func removeItem(at url: URL, using remove: (URL) throws -> Void) throws {
        do {
            try remove(url)
        } catch {
            guard isNoSuchFile(error) else { throw error }
        }
    }

    static func isNoSuchFile(_ error: Error) -> Bool {
        let error = error as NSError
        if error.domain == NSCocoaErrorDomain, error.code == NSFileNoSuchFileError { return true }
        if error.domain == NSPOSIXErrorDomain, error.code == Int(ENOENT) { return true }
        if let underlying = error.userInfo[NSUnderlyingErrorKey] as? NSError {
            return underlying.domain == NSPOSIXErrorDomain && underlying.code == Int(ENOENT)
        }
        return false
    }
}
