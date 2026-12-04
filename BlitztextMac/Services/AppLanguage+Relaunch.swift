import AppKit

extension AppLanguage {
    /// Starts a second instance of the app, then quits this one so the new language is read at launch.
    /// If the launch fails, this instance keeps running and tells the user.
    static func relaunch() {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: configuration) { app, error in
            DispatchQueue.main.async {
                if error == nil, app != nil {
                    NSApp.terminate(nil)
                } else {
                    let alert = NSAlert()
                    alert.messageText = String(localized: "Neustart fehlgeschlagen")
                    alert.informativeText = String(localized: "Die App läuft weiter. Bitte Blitztext selbst neu öffnen.")
                    alert.runModal()
                }
            }
        }
    }
}
