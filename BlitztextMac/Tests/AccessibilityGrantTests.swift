import XCTest

/// macOS 27.3: a grant for chosen apps only. Below 27.3 nothing may change, and any doubt
/// on 27.3 must read as a full grant.
final class AccessibilityGrantTests: XCTestCase {
    private func signals(_ trusted: Bool, all: Bool?, post: Bool?) -> AccessibilityGrantSignals {
        AccessibilityGrantSignals(processTrusted: trusted, allApplications: all, postEventPreflight: post)
    }

    private func status(_ override: Bool, _ grant: AccessibilityGrant, dismissed: Bool = false) -> AccessibilityGrantStatus {
        AccessibilityGrantStatus(hasProtectionOverride: override, grant: grant, partialDismissed: dismissed)
    }

    // MARK: Version

    func testProtectionOverrideStartsWith27_3() {
        func version(_ major: Int, _ minor: Int, _ patch: Int = 0) -> OperatingSystemVersion {
            OperatingSystemVersion(majorVersion: major, minorVersion: minor, patchVersion: patch)
        }
        XCTAssertFalse(AccessibilityGrantCheck.hasProtectionOverride(version(14, 0)))
        XCTAssertFalse(AccessibilityGrantCheck.hasProtectionOverride(version(26, 9)))
        XCTAssertFalse(AccessibilityGrantCheck.hasProtectionOverride(version(27, 2, 1)))
        XCTAssertTrue(AccessibilityGrantCheck.hasProtectionOverride(version(27, 3)))
        XCTAssertTrue(AccessibilityGrantCheck.hasProtectionOverride(version(27, 4)))
        XCTAssertTrue(AccessibilityGrantCheck.hasProtectionOverride(version(28, 0)))
    }

    // MARK: Classification

    func testBelow27_3OnlyTrustCounts() {
        // Every combination of the other two signals, even ones that would read partial on 27.3.
        for all in [true, false, nil] as [Bool?] {
            for post in [true, false, nil] as [Bool?] {
                XCTAssertEqual(AccessibilityGrantCheck.classify(signals(true, all: all, post: post), hasProtectionOverride: false), .full)
                XCTAssertEqual(AccessibilityGrantCheck.classify(signals(false, all: all, post: post), hasProtectionOverride: false), .missing)
            }
        }
    }

    func testFullGrantOn27_3() {
        XCTAssertEqual(AccessibilityGrantCheck.classify(signals(true, all: true, post: true), hasProtectionOverride: true), .full)
    }

    func testPartialGrantInAFreshProcess() {
        XCTAssertEqual(AccessibilityGrantCheck.classify(signals(true, all: false, post: false), hasProtectionOverride: true), .partial)
    }

    func testSwitchToChosenAppsWithoutRelaunchReadsPartial() {
        // Measured on 27.3: full grant, "Zugriff entfernen", added again with "Apps", same
        // process. Posting events still says yes from the first grant, yet nothing lands.
        XCTAssertEqual(AccessibilityGrantCheck.classify(signals(true, all: false, post: true), hasProtectionOverride: true), .partial)
        XCTAssertEqual(AccessibilityGrantCheck.classify(signals(true, all: false, post: nil), hasProtectionOverride: true), .partial)
    }

    func testPostingEventsDoesNotDecide() {
        // Posting stuck at its first answer after the user switched to all apps.
        XCTAssertEqual(AccessibilityGrantCheck.classify(signals(true, all: true, post: false), hasProtectionOverride: true), .full)
    }

    func testMissingValuesReadAsFull() {
        for (all, post) in [(nil, false), (nil, nil), (nil, true), (true, nil)] as [(Bool?, Bool?)] {
            XCTAssertEqual(
                AccessibilityGrantCheck.classify(signals(true, all: all, post: post), hasProtectionOverride: true), .full,
                "all=\(String(describing: all)) post=\(String(describing: post))"
            )
        }
    }

    func testNotTrustedIsMissingOn27_3() {
        XCTAssertEqual(AccessibilityGrantCheck.classify(signals(false, all: false, post: false), hasProtectionOverride: true), .missing)
        XCTAssertEqual(AccessibilityGrantCheck.classify(signals(false, all: nil, post: nil), hasProtectionOverride: true), .missing)
    }

    func testDismissalLastsWhileTheReadingStaysPartial() {
        XCTAssertTrue(AccessibilityGrantCheck.keepsDismissal(true, for: .partial))
        XCTAssertFalse(AccessibilityGrantCheck.keepsDismissal(true, for: .full))
        XCTAssertFalse(AccessibilityGrantCheck.keepsDismissal(true, for: .missing))
        XCTAssertFalse(AccessibilityGrantCheck.keepsDismissal(false, for: .partial))
    }

    // MARK: Assistant and menu state

    func testReadyStates() {
        XCTAssertTrue(status(false, .full).isReady)
        XCTAssertFalse(status(false, .missing).isReady)
        XCTAssertTrue(status(true, .full).isReady)
        XCTAssertFalse(status(true, .missing).isReady)
        XCTAssertFalse(status(true, .partial).isReady)
        XCTAssertTrue(status(true, .partial).showsPartial)
        // One click on "Einfügen klappt bei mir" makes the step ready.
        XCTAssertTrue(status(true, .partial, dismissed: true).isReady)
        XCTAssertFalse(status(true, .partial, dismissed: true).showsPartial)
    }

    // MARK: Texts below 27.3 are the ones from before

    func testTextsBelow27_3AreUnchanged() {
        let missing = status(false, .missing)
        let full = status(false, .full)
        XCTAssertEqual(AccessibilityGrantTexts.missingPasteMessage(hasProtectionOverride: false),
                       "Einf\u{00FC}gen braucht die Bedienungshilfen. Der Text liegt in der Zwischenablage.")
        XCTAssertEqual(AccessibilityGrantTexts.notInsertedMessage(full), "Nicht eingef\u{00FC}gt, der Text liegt in der Zwischenablage.")
        XCTAssertEqual(AccessibilityGrantTexts.notInsertedMessage(missing), "Nicht eingef\u{00FC}gt, der Text liegt in der Zwischenablage.")
        XCTAssertEqual(AccessibilityGrantTexts.openButton(hasProtectionOverride: false), "Bedienungshilfen \u{00F6}ffnen")
        XCTAssertEqual(AccessibilityGrantTexts.repairButton(hasProtectionOverride: false), "Steht schon auf an?")
        XCTAssertEqual(AccessibilityGrantTexts.assistantDetail(full, hasRequested: false),
                       "Blitztext darf den Text dort einf\u{00FC}gen, wo dein Cursor steht.")
        XCTAssertEqual(AccessibilityGrantTexts.assistantDetail(missing, hasRequested: false),
                       "Damit der Text dort landet, wo dein Cursor steht. macOS fragt dazu nach den Bedienungshilfen.")
        XCTAssertEqual(AccessibilityGrantTexts.assistantDetail(missing, hasRequested: true),
                       "In den Systemeinstellungen bei Bedienungshilfen Blitztext einschalten. Danach geht es hier von selbst weiter.")
        XCTAssertEqual(AccessibilityGrantTexts.menuTitle(missing), "Einf\u{00FC}gen braucht Bedienungshilfen")
        XCTAssertEqual(AccessibilityGrantTexts.menuDetail(missing), "Nach Updates kann macOS die Freigabe neu verlangen.")
        XCTAssertEqual(AccessibilityGrantTexts.settingsTitle(missing), "Direktes Einf\u{00FC}gen ist noch nicht freigegeben.")
        XCTAssertEqual(AccessibilityGrantTexts.settingsDetail(missing),
                       "\u{00D6}ffne Bedienungshilfen und aktiviere Blitztext. Steht Blitztext dort schon auf an, hier die Freigabe zur\u{00FC}cksetzen und danach neu erlauben.")
    }

    // MARK: Paste with a partial grant

    func testReadsCountOnlyWithoutAPartialGrant() {
        XCTAssertTrue(status(false, .full).trustsPasteReads)
        XCTAssertTrue(status(false, .missing).trustsPasteReads)
        XCTAssertTrue(status(true, .full).trustsPasteReads)
        // Measured on 27.3: something reads the clipboard although the paste was dropped.
        XCTAssertFalse(status(true, .partial).trustsPasteReads)
        // "Einfügen klappt bei mir" hides the hints, but a read still proves nothing.
        XCTAssertFalse(status(true, .partial, dismissed: true).trustsPasteReads)
    }

    /// A full grant and everything below 27.3 paste as before, whatever a dismissal says.
    func testFullGrantAndOlderSystemsPasteAsBefore() {
        for grant in [AccessibilityGrant.full, .missing] {
            for override in [false, true] {
                for dismissed in [false, true] {
                    let handling = status(override, grant, dismissed: dismissed).pasteClipboard
                    XCTAssertEqual(handling, .asSettings)
                    XCTAssertFalse(handling.keepsTranscript)
                    XCTAssertFalse(handling.reportsNotInsertedAtOnce)
                    XCTAssertTrue(handling.restoresPrevious(setting: true))
                    XCTAssertFalse(handling.restoresPrevious(setting: false))
                }
            }
        }
        // Classified only from 27.3 on; a partial value without the setting changes nothing.
        XCTAssertEqual(status(false, .partial).pasteClipboard, .asSettings)
    }

    /// Not dismissed: the dictation stays on the clipboard and the pill warns at once.
    func testPartialGrantKeepsTheTranscriptAndWarns() {
        let handling = status(true, .partial).pasteClipboard
        XCTAssertEqual(handling, .keepTranscriptAndWarn)
        XCTAssertTrue(handling.keepsTranscript)
        XCTAssertTrue(handling.reportsNotInsertedAtOnce)
        XCTAssertFalse(handling.restoresPrevious(setting: true))
    }

    /// "Einfügen klappt bei mir": no warning, but the dictation still stays on the clipboard,
    /// even with "Zwischenablage wiederherstellen" on, so nothing is lost if the reading was right.
    func testDismissedPartialGrantKeepsTheTranscriptWithoutWarning() {
        let dismissed = status(true, .partial, dismissed: true)
        let handling = dismissed.pasteClipboard
        XCTAssertEqual(handling, .keepTranscript)
        XCTAssertTrue(handling.keepsTranscript)
        XCTAssertFalse(handling.reportsNotInsertedAtOnce)
        XCTAssertFalse(handling.restoresPrevious(setting: true))
        XCTAssertFalse(handling.restoresPrevious(setting: false))
        // The hints stay hidden.
        XCTAssertFalse(dismissed.showsPartial)
        XCTAssertTrue(dismissed.isReady)
        XCTAssertEqual(AccessibilityGrantTexts.notInsertedMessage(dismissed), AccessibilityGrantTexts.notInsertedMessage)
    }

    func testDismissButtonSaysTheDictationStaysOnTheClipboard() {
        XCTAssertTrue(AccessibilityGrantTexts.dismissPartialHelp.hasSuffix(
            "Das Diktat bleibt zur Sicherheit in der Zwischenablage."
        ))
    }

    // MARK: Texts from 27.3 on

    private let setting = "\u{201E}Umgehen von Schutzfunktionen f\u{00FC}r System und Apps\u{201C}"
    private let allApps = "\u{201E}Schutzfunktionen des Systems umgehen\u{201C}"
    private let blueButton = "nicht den blauen Knopf \u{201E}Apps\u{201C}"
    private let confirm = "\u{201E}Umgehen der Schutzfunktionen f\u{00FC}r System und Apps erlauben\u{201C}"
    private let removeAccess = "\u{201E}Zugriff entfernen\u{201C}"
    private let redWarning = "rote Warnung"
    private let onlyToType = "Blitztext braucht das nur, um deinen Text in die App im Vordergrund zu schreiben."

    /// The labels System Settings shows on 27.3 (Build 26C62, German).
    func testLabelsAreTheOnesSystemSettingsShows() {
        XCTAssertEqual(ProtectionOverrideLabels.setting, "Umgehen von Schutzfunktionen f\u{00FC}r System und Apps")
        XCTAssertEqual(ProtectionOverrideLabels.allApps, "Schutzfunktionen des Systems umgehen")
        XCTAssertEqual(ProtectionOverrideLabels.chooseApps, "Apps")
        XCTAssertEqual(ProtectionOverrideLabels.confirm, "Umgehen der Schutzfunktionen f\u{00FC}r System und Apps erlauben")
        XCTAssertEqual(ProtectionOverrideLabels.removeAccess, "Zugriff entfernen")
    }

    func testPartialTextsSayHowToChangeTheGrant() {
        let partial = status(true, .partial)
        // Long texts: remove, add again with the full option, confirm the warning.
        for text in [
            AccessibilityGrantTexts.assistantDetail(partial, hasRequested: false),
            AccessibilityGrantTexts.assistantDetail(partial, hasRequested: true),
            AccessibilityGrantTexts.settingsDetail(partial),
        ] {
            for part in [setting, "\u{24D8}", removeAccess, "\u{201E}+\u{201C}", allApps, blueButton, redWarning, onlyToType, confirm] {
                XCTAssertTrue(text.contains(part), "\(part) missing in: \(text)")
            }
        }
        // The narrow menu notice.
        let menu = AccessibilityGrantTexts.menuDetail(partial)
        XCTAssertTrue(menu.contains("entfernen"), menu)
        XCTAssertTrue(menu.contains(allApps), menu)
        XCTAssertTrue(menu.contains("nicht mit \u{201E}Apps\u{201C}"), menu)
        XCTAssertEqual(AccessibilityGrantTexts.menuTitle(partial), "Nur f\u{00FC}r ausgew\u{00E4}hlte Apps freigegeben")
        XCTAssertEqual(AccessibilityGrantTexts.settingsTitle(partial), "Direktes Einf\u{00FC}gen ist nur f\u{00FC}r ausgew\u{00E4}hlte Apps freigegeben.")
    }

    func testNotInsertedNoticeNamesCauseOnlyForAPartialGrant() {
        let partialText = AccessibilityGrantTexts.notInsertedMessage(status(true, .partial))
        let generic = "Nicht eingef\u{00FC}gt, der Text liegt in der Zwischenablage."
        // The pill cuts after three lines: where the text is must come first.
        XCTAssertEqual(partialText, "\(generic) Blitztext ist nur f\u{00FC}r ausgew\u{00E4}hlte Apps freigegeben.")
        XCTAssertEqual(AccessibilityGrantTexts.notInsertedMessage(status(true, .full)), generic)
        XCTAssertEqual(AccessibilityGrantTexts.notInsertedMessage(status(true, .missing)), generic)
        // Dismissed: the user says pasting works, so a missed paste has another cause.
        XCTAssertEqual(AccessibilityGrantTexts.notInsertedMessage(status(true, .partial, dismissed: true)), generic)
    }

    func testMissingGrantTextsOn27_3NameTheNewSetting() {
        let missing = status(true, .missing)
        XCTAssertTrue(AccessibilityGrantTexts.missingPasteMessage(hasProtectionOverride: true).contains(setting))
        // The assistant has the steps before the click: System Settings closes the menu.
        for text in [
            AccessibilityGrantTexts.assistantDetail(missing, hasRequested: false),
            AccessibilityGrantTexts.assistantDetail(missing, hasRequested: true),
            AccessibilityGrantTexts.settingsDetail(missing),
        ] {
            for part in [setting, "\u{201E}+\u{201C}", allApps, blueButton, redWarning, onlyToType, confirm] {
                XCTAssertTrue(text.contains(part), "\(part) missing in: \(text)")
            }
        }
        let menu = AccessibilityGrantTexts.menuDetail(missing)
        XCTAssertTrue(menu.contains(setting), menu)
        XCTAssertTrue(menu.contains(allApps), menu)
        XCTAssertEqual(AccessibilityGrantTexts.openButton(hasProtectionOverride: true), "Systemeinstellungen \u{00F6}ffnen")
        XCTAssertEqual(AccessibilityGrantTexts.assistantDetail(status(true, .full), hasRequested: true),
                       "Blitztext darf den Text dort einf\u{00FC}gen, wo dein Cursor steht.")
    }

    func testRepairStepsReplaceTheReset() {
        let steps = AccessibilityGrantTexts.repairSteps
        XCTAssertTrue(steps.hasPrefix("So geht es von vorn: "), steps)
        for part in [setting, removeAccess, "\u{201E}+\u{201C}", allApps, blueButton, redWarning, confirm] {
            XCTAssertTrue(steps.contains(part), "\(part) missing in: \(steps)")
        }
        // Measured on 27.3: a new grant counts while Blitztext runs.
        XCTAssertFalse(steps.contains("neu starten"), steps)
    }

    private var textsFrom27_3: [String] {
        let statuses = [status(true, .missing), status(true, .partial)]
        return [
            AccessibilityGrantTexts.missingPasteMessage(hasProtectionOverride: true),
            AccessibilityGrantTexts.notInsertedMessage(status(true, .partial)),
            AccessibilityGrantTexts.openButton(hasProtectionOverride: true),
            AccessibilityGrantTexts.repairButton(hasProtectionOverride: true),
            AccessibilityGrantTexts.repairSteps,
            AccessibilityGrantTexts.dismissPartialHelp,
        ] + statuses.flatMap { status in
            [
                AccessibilityGrantTexts.assistantDetail(status, hasRequested: false),
                AccessibilityGrantTexts.assistantDetail(status, hasRequested: true),
                AccessibilityGrantTexts.menuTitle(status),
                AccessibilityGrantTexts.menuDetail(status),
                AccessibilityGrantTexts.settingsTitle(status),
                AccessibilityGrantTexts.settingsDetail(status),
            ]
        }
    }

    /// From 27.3 on "Bedienungshilfen" lists only assistive apps; Blitztext is not there.
    func testTextsFrom27_3NeverPointToAccessibility() {
        for text in textsFrom27_3 {
            XCTAssertFalse(text.contains("Bedienungshilfen"), text)
            // The old guesses from Apple's support page.
            XCTAssertFalse(text.contains("Systemschutz umgehen"), text)
            XCTAssertFalse(text.contains("Apps ausw\u{00E4}hlen"), text)
        }
    }

    func testTextsUseNoDashes() {
        for text in textsFrom27_3 {
            XCTAssertFalse(text.contains("\u{2013}") || text.contains("\u{2014}"), text)
        }
    }

    // MARK: Log line

    func testLogLineCarriesTheSignalsOnly() {
        let line = AccessibilityGrantCheck.logLine(
            grant: .partial,
            signals: signals(true, all: false, post: false),
            dismissed: false,
            system: "Version 27.3 (Build 26C60)"
        )
        XCTAssertEqual(line, "Accessibility grant: state=partial dismissed=false axTrusted=true allApps=false postEvent=false os=Version 27.3 (Build 26C60)")
        let below = AccessibilityGrantCheck.logLine(
            grant: .full, signals: signals(true, all: nil, post: nil), dismissed: false, system: "Version 27.2.1 (Build 26B131)"
        )
        XCTAssertTrue(below.contains("allApps=n/a postEvent=n/a"))
    }
}
