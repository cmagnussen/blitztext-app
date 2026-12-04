import Foundation
import Observation
import ServiceManagement

@Observable
@MainActor
final class LaunchAtLoginService {
    var isEnabled = false
    var helperText = String(localized: "Blitztext startet nicht automatisch.")
    var errorText: String?

    init() {
        refresh()
    }

    func refresh() {
        let status = SMAppService.mainApp.status

        switch status {
        case .enabled:
            isEnabled = true
            helperText = String(localized: "Blitztext startet beim Anmelden automatisch.")
        case .notFound:
            isEnabled = false
            helperText = String(localized: "Blitztext muss in /Applications liegen, damit der Anmeldestart verf\u{00FC}gbar ist.")
        case .requiresApproval:
            isEnabled = true
            helperText = String(localized: "Noch in den Systemeinstellungen freigeben.")
        case .notRegistered:
            isEnabled = false
            helperText = String(localized: "Blitztext startet nicht automatisch.")
        @unknown default:
            isEnabled = false
            helperText = String(localized: "Auf diesem Mac nicht verfügbar.")
        }
    }

    func setEnabled(_ enabled: Bool) {
        errorText = nil

        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            refresh()
        } catch {
            refresh()
            errorText = enabled
                ? String(localized: "Anmeldestart konnte nicht aktiviert werden. Lege Blitztext in /Applications und versuche es erneut.")
                : String(localized: "Anmeldestart konnte nicht deaktiviert werden. Bitte versuche es erneut.")
        }
    }
}
