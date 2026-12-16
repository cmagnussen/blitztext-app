import Foundation

/// macOS 27.3 moves what pasting needs from Accessibility to a new setting, "System & App
/// Protection Override". It can be granted for all apps or only for chosen ones. Measured on
/// 27.3 (Build 26C62): with chosen apps only, `AXIsProcessTrusted()` is true, the
/// all-applications check is false, and Cmd+V sent through the HID event tap is dropped
/// everywhere, even in the chosen apps, so nothing lands. Post-event preflight is false too
/// in a fresh process, but keeps its first answer (true after a full grant) until a relaunch.
///
/// Everything here is pure logic; `AccessibilityPermissionService` reads the system.
enum AccessibilityGrant: Equatable {
    /// Not trusted at all (as before 27.3).
    case missing
    /// Trusted, and nothing says the grant is limited. Below 27.3 every trusted state.
    case full
    /// 27.3 or later: trusted, but only for chosen apps.
    case partial
}

/// What the system answered. A value is nil when it was not asked (below 27.3, or while the
/// process is not trusted) or the call could not be made.
struct AccessibilityGrantSignals: Equatable {
    /// `AXIsProcessTrusted()`.
    var processTrusted: Bool
    /// `AXIsProcessTrustedWithOptions` with the all-applications target.
    var allApplications: Bool?
    /// `CGPreflightPostEventAccess()`. Keeps its first answer for the life of the process
    /// (measured on 27.3), so it is only asked once the process is trusted, and only logged.
    var postEventPreflight: Bool?
}

enum AccessibilityGrantCheck {
    /// The first macOS with the protection override.
    static let protectionOverrideVersion = OperatingSystemVersion(majorVersion: 27, minorVersion: 3, patchVersion: 0)

    static func hasProtectionOverride(_ version: OperatingSystemVersion) -> Bool {
        let first = protectionOverrideVersion
        if version.majorVersion != first.majorVersion { return version.majorVersion > first.majorVersion }
        return version.minorVersion >= first.minorVersion
    }

    /// Partial when the all-applications check says no. Posting events does not decide: it
    /// keeps its first answer for the life of the process, so after a full grant it stays true
    /// when the user switches to chosen apps without relaunching (measured on 27.3, and our
    /// own steps tell users to switch exactly like that). It only goes into the log. A missing
    /// value counts as full, so a reading that could not be made brings back the behaviour from
    /// before 27.3.
    static func classify(_ signals: AccessibilityGrantSignals, hasProtectionOverride: Bool) -> AccessibilityGrant {
        guard signals.processTrusted else { return .missing }
        guard hasProtectionOverride else { return .full }
        return signals.allApplications == false ? .partial : .full
    }

    /// A dismissed warning stays dismissed only while the reading stays partial, so a later
    /// switch to chosen apps warns again.
    static func keepsDismissal(_ dismissed: Bool, for grant: AccessibilityGrant) -> Bool {
        dismissed && grant == .partial
    }

    /// One line for the log, without any dictated text.
    static func logLine(
        grant: AccessibilityGrant,
        signals: AccessibilityGrantSignals,
        dismissed: Bool,
        system: String
    ) -> String {
        func text(_ value: Bool?) -> String { value.map { $0 ? "true" : "false" } ?? "n/a" }
        return "Accessibility grant: state=\(grant) dismissed=\(dismissed) axTrusted=\(text(signals.processTrusted)) "
            + "allApps=\(text(signals.allApplications)) postEvent=\(text(signals.postEventPreflight)) os=\(system)"
    }
}

/// The step and the notices about pasting, below and from 27.3 on.
struct AccessibilityGrantStatus: Equatable {
    var hasProtectionOverride: Bool
    var grant: AccessibilityGrant
    /// "Einfügen klappt bei mir": the user says pasting works despite a partial reading.
    var partialDismissed: Bool

    /// A partial grant the user has not waved off.
    var showsPartial: Bool { grant == .partial && !partialDismissed }
    /// What the assistant, the menu and setup completion count as ready.
    var isReady: Bool { grant != .missing && !showsPartial }
    /// What a paste does with the clipboard under this reading.
    var pasteClipboard: PasteClipboardHandling {
        guard hasProtectionOverride, grant == .partial else { return .asSettings }
        return partialDismissed ? .keepTranscript : .keepTranscriptAndWarn
    }
    /// Whether a read of the pasted text may count as a paste that landed. Not while the
    /// grant reads partial, dismissed or not: on 27.3 something still reads the clipboard
    /// right after the dropped Cmd+V (not the target app), and counting that read put the old
    /// clipboard back, so the dictation was gone.
    var trustsPasteReads: Bool { pasteClipboard == .asSettings }
}

/// The clipboard during a paste, from `AccessibilityGrantStatus.pasteClipboard`.
enum PasteClipboardHandling: Equatable {
    /// Full grant, or below 27.3: as always. The transcript is a promise, a read counts as a
    /// paste that landed, and "Zwischenablage wiederherstellen" decides what comes back.
    case asSettings
    /// Partial reading after "Einfügen klappt bei mir": the transcript stays on the clipboard
    /// whatever reads it, so a dictation is never lost, but there is no notice, since the user
    /// says pasting works. Return only when Accessibility shows the text in the field.
    case keepTranscript
    /// Partial reading, not dismissed: the transcript stays on the clipboard, the pill says at
    /// once that it was not inserted, and no Return follows.
    case keepTranscriptAndWarn

    /// The transcript goes on the clipboard as text and stays, whatever the setting says.
    var keepsTranscript: Bool { self != .asSettings }
    /// The pill reports "Nicht eingefügt" right after the shortcut, without waiting for a read.
    var reportsNotInsertedAtOnce: Bool { self == .keepTranscriptAndWarn }
    /// Whether the previous clipboard may come back after the paste.
    func restoresPrevious(setting: Bool) -> Bool { self == .asSettings && setting }
}

/// Apple's German labels for the new setting, as System Settings shows them on 27.3 (Build
/// 26C62; seen there and in its string table, `SecurityPrivacyExtension.appex`). English in
/// the comments, for the English UI.
enum ProtectionOverrideLabels {
    /// The area under "Datenschutz & Sicherheit" ("System & App Protection Override"). From
    /// 27.3 on "Bedienungshilfen" lists only assistive apps such as screen readers.
    static var setting: String { L("Umgehen von Schutzfunktionen f\u{00FC}r System und Apps") }
    /// After "+": the grey button on the left ("Override System Protections"). What pasting needs.
    static var allApps: String { L("Schutzfunktionen des Systems umgehen") }
    /// After "+": the blue default button ("Choose Apps"). Only chosen apps; pasting fails.
    static var chooseApps: String { L("Apps") }
    /// The red button of the warning that follows `allApps` ("Allow System & App Protection Override").
    static var confirm: String { L("Umgehen der Schutzfunktionen f\u{00FC}r System und Apps erlauben") }
    /// In the sheet behind an app's info button ("Remove Access"). The scope cannot be changed
    /// there; the app has to be removed and added again.
    static var removeAccess: String { L("Zugriff entfernen") }
}

/// The texts about pasting, German source with English in the catalog. Labels are filled in,
/// the quotes belong to the sentence (German „…“, English “…”). Below 27.3 they are the ones
/// Blitztext had before. `var`, never `static let`: `L()` follows the UI language.
enum AccessibilityGrantTexts {
    private typealias Labels = ProtectionOverrideLabels

    // MARK: Building blocks (27.3 or later)

    /// Adding Blitztext with the full scope. The blue default button is the wrong one.
    private static var addSteps: String {
        L("In den Systemeinstellungen unter \u{201E}\(Labels.setting)\u{201C} mit \u{201E}+\u{201C} Blitztext hinzuf\u{00FC}gen und \u{201E}\(Labels.allApps)\u{201C} w\u{00E4}hlen, nicht den blauen Knopf \u{201E}\(Labels.chooseApps)\u{201C}.")
    }

    /// Changing an existing grant: System Settings cannot change the scope, only remove it.
    /// "\u{24D8}" is the info button of an app row.
    private static var changeSteps: String {
        L("In den Systemeinstellungen unter \u{201E}\(Labels.setting)\u{201C} bei Blitztext auf \u{24D8} und auf \u{201E}\(Labels.removeAccess)\u{201C} klicken. Dann mit \u{201E}+\u{201C} Blitztext neu hinzuf\u{00FC}gen und \u{201E}\(Labels.allApps)\u{201C} w\u{00E4}hlen, nicht den blauen Knopf \u{201E}\(Labels.chooseApps)\u{201C}.")
    }

    /// The red warning macOS shows after `allApps`, so it does not come as a surprise.
    private static var warning: String {
        L("macOS zeigt danach eine rote Warnung mit allem, worauf die App zugreifen k\u{00F6}nnte. Blitztext braucht das nur, um deinen Text in die App im Vordergrund zu schreiben. Best\u{00E4}tige mit \u{201E}\(Labels.confirm)\u{201C}.")
    }

    private static var partialCause: String {
        L("Blitztext ist nur f\u{00FC}r ausgew\u{00E4}hlte Apps freigegeben, so kommt kein Text an.")
    }

    private static var noTextArrives: String { L("So kommt kein Text an.") }

    // MARK: Paste

    /// Pasting found no grant at all; the text went to the clipboard.
    static func missingPasteMessage(hasProtectionOverride: Bool) -> String {
        hasProtectionOverride
            ? L("Einf\u{00FC}gen braucht die Freigabe \u{201E}\(Labels.setting)\u{201C}. Der Text liegt in der Zwischenablage.")
            : L("Einf\u{00FC}gen braucht die Bedienungshilfen. Der Text liegt in der Zwischenablage.")
    }

    static var notInsertedMessage: String { L("Nicht eingef\u{00FC}gt, der Text liegt in der Zwischenablage.") }

    /// Nothing read the paste in time, or the grant is for chosen apps only (then Blitztext
    /// does not wait for a read at all). The pill shows three lines at most, so where the
    /// text is comes first; the steps are in the menu and the settings.
    static func notInsertedMessage(_ status: AccessibilityGrantStatus) -> String {
        guard status.showsPartial else { return notInsertedMessage }
        return notInsertedMessage + " " + L("Blitztext ist nur f\u{00FC}r ausgew\u{00E4}hlte Apps freigegeben.")
    }

    // MARK: Setup assistant

    static func openButton(hasProtectionOverride: Bool) -> String {
        hasProtectionOverride ? L("Systemeinstellungen \u{00F6}ffnen") : L("Bedienungshilfen \u{00F6}ffnen")
    }

    /// From 27.3 on the steps are there before the click: System Settings closes the menu.
    static func assistantDetail(_ status: AccessibilityGrantStatus, hasRequested: Bool) -> String {
        if status.isReady { return L("Blitztext darf den Text dort einf\u{00FC}gen, wo dein Cursor steht.") }
        guard status.hasProtectionOverride else {
            return hasRequested
                ? L("In den Systemeinstellungen bei Bedienungshilfen Blitztext einschalten. Danach geht es hier von selbst weiter.")
                : L("Damit der Text dort landet, wo dein Cursor steht. macOS fragt dazu nach den Bedienungshilfen.")
        }
        if status.showsPartial { return [partialCause, changeSteps, warning].joined(separator: " ") }
        return hasRequested
            ? [addSteps, warning, L("Danach geht es hier von selbst weiter.")].joined(separator: " ")
            : [L("Damit der Text dort landet, wo dein Cursor steht."), addSteps, warning].joined(separator: " ")
    }

    /// Below 27.3: "Steht schon auf an?", which resets the grant. From 27.3 on the reset would
    /// remove a grant that still works, so the button only shows the steps by hand.
    static func repairButton(hasProtectionOverride: Bool) -> String {
        hasProtectionOverride ? L("Klappt nicht?") : L("Steht schon auf an?")
    }

    static var dismissPartialButton: String { L("Einf\u{00FC}gen klappt bei mir") }
    /// The same in the narrow menu notice.
    static var dismissPartialShort: String { L("Klappt bei mir") }
    /// Tooltip of the dismiss button.
    static var dismissPartialHelp: String {
        L("Nur w\u{00E4}hlen, wenn der Text trotzdem in der App ankommt. Blendet diesen Hinweis aus. Das Diktat bleibt zur Sicherheit in der Zwischenablage.")
    }

    // MARK: Menu

    static func menuTitle(_ status: AccessibilityGrantStatus) -> String {
        if status.showsPartial { return L("Nur f\u{00FC}r ausgew\u{00E4}hlte Apps freigegeben") }
        return status.hasProtectionOverride ? L("Einf\u{00FC}gen braucht eine Freigabe") : L("Einf\u{00FC}gen braucht Bedienungshilfen")
    }

    /// Short: the menu notice is narrow. The full steps are in the assistant and the settings.
    static func menuDetail(_ status: AccessibilityGrantStatus) -> String {
        if status.showsPartial {
            return L("So kommt kein Text an. Blitztext in den Systemeinstellungen entfernen und mit \u{201E}\(Labels.allApps)\u{201C} neu hinzuf\u{00FC}gen, nicht mit \u{201E}\(Labels.chooseApps)\u{201C}.")
        }
        return status.hasProtectionOverride
            ? L("In den Systemeinstellungen unter \u{201E}\(Labels.setting)\u{201C} Blitztext mit \u{201E}+\u{201C} hinzuf\u{00FC}gen und \u{201E}\(Labels.allApps)\u{201C} w\u{00E4}hlen.")
            : L("Nach Updates kann macOS die Freigabe neu verlangen.")
    }

    // MARK: Settings

    static func settingsTitle(_ status: AccessibilityGrantStatus) -> String {
        status.showsPartial
            ? L("Direktes Einf\u{00FC}gen ist nur f\u{00FC}r ausgew\u{00E4}hlte Apps freigegeben.")
            : L("Direktes Einf\u{00FC}gen ist noch nicht freigegeben.")
    }

    static func settingsDetail(_ status: AccessibilityGrantStatus) -> String {
        guard status.hasProtectionOverride else {
            return L("\u{00D6}ffne Bedienungshilfen und aktiviere Blitztext. Steht Blitztext dort schon auf an, hier die Freigabe zur\u{00FC}cksetzen und danach neu erlauben.")
        }
        // The title already says it is limited to chosen apps.
        if status.showsPartial { return [noTextArrives, changeSteps, warning].joined(separator: " ") }
        return [addSteps, warning].joined(separator: " ")
    }

    /// From 27.3 on, instead of resetting the grant ("Klappt nicht?", "Freigabe zurücksetzen"):
    /// start over by hand. A new grant counts at once, without a restart.
    static var repairSteps: String {
        [L("So geht es von vorn:"), changeSteps, warning].joined(separator: " ")
    }
}
