import SwiftUI
import AppKit

/// The settings window: the areas in a sidebar on the left, the chosen one on the right.
struct SettingsContentView: View {
    @Bindable var appState: AppState

    static let windowSize = CGSize(width: 780, height: 640)
    /// The sections were made for the popover; wider than this, their text lines get too long.
    private static let contentWidth: CGFloat = 520

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(SettingsPane.allCases) { pane in
                    Button {
                        appState.settingsPane = pane
                    } label: {
                        Label(pane.title, systemImage: pane.symbol)
                            .font(.ui(13, appState.settingsPane == pane ? .semibold : .regular))
                            .foregroundStyle(appState.settingsPane == pane ? BlitztextTheme.onAccent : Color.primary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(appState.settingsPane == pane ? BlitztextTheme.accent : Color.clear)
                            )
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(appState.settingsPane == pane ? .isSelected : [])
                }
                Spacer(minLength: 0)
            }
            .padding(12)
            .frame(width: 190)
            .frame(maxHeight: .infinity, alignment: .top)

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text(appState.settingsPane.title)
                        .font(.ui(20, .bold))
                    CustomizeSettingsView(appState: appState, pane: appState.settingsPane)
                }
                .id(appState.settingsPane)
                .frame(maxWidth: Self.contentWidth, alignment: .leading)
                .padding(24)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(minWidth: Self.windowSize.width, minHeight: 480)
        .background(BlitztextTheme.page)
        // From 27.3 on the grant can switch between all and chosen apps while the window
        // stays open; read it again whenever a window comes to the front. Below 27.3 as before.
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in
            if appState.hasProtectionOverride { appState.refreshAccessibilityPermission() }
        }
        .onAppear {
            appState.refreshAccessibilityPermission()
            // Without a speech model nothing works, so that area comes first then.
            if !appState.isConfigured { appState.settingsPane = .models }
        }
    }
}

enum SettingsPane: Int, CaseIterable, Identifiable {
    case general
    case dictation
    case workflows
    case models
    case meeting
    case dictionary

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .general: return L("Allgemein")
        case .dictation: return L("Diktat")
        case .workflows: return L("Modi")
        case .models: return L("Modelle")
        case .meeting: return "Meeting"
        case .dictionary: return L("W\u{00F6}rterbuch")
        }
    }

    var symbol: String {
        switch self {
        case .general: return "gearshape"
        case .dictation: return "mic"
        case .workflows: return "text.bubble"
        case .models: return "cpu"
        case .meeting: return "person.2.wave.2"
        case .dictionary: return "character.book.closed"
        }
    }

    /// For file names of the design snapshots.
    var slug: String {
        switch self {
        case .general: return "general"
        case .dictation: return "dictation"
        case .workflows: return "modes"
        case .models: return "models"
        case .meeting: return "meeting"
        case .dictionary: return "dictionary"
        }
    }
}

// MARK: - Section Label (quiet style)

private struct SectionLabel: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.ui(12.5, .semibold))
    }
}

// MARK: - System sections (in "Allgemein")

/// Shown at the top of "Allgemein" only while pasting is not allowed yet, or from macOS 27.3
/// on while it is allowed for chosen apps only.
struct PermissionWarningSection: View {
    @Bindable var appState: AppState
    @State private var isResetting = false
    @State private var resetErrorText: String?

    var body: some View {
        SettingsSection(title: L("Berechtigungen")) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.ui(12, .semibold))
                    .foregroundStyle(BlitztextTheme.danger)
                    .frame(width: 18, height: 18)

                VStack(alignment: .leading, spacing: 3) {
                    Text(AccessibilityGrantTexts.settingsTitle(appState.accessibilityStatus))
                        .font(.ui(11.5, .semibold))
                        .foregroundStyle(.primary)

                    Text(AccessibilityGrantTexts.settingsDetail(appState.accessibilityStatus))
                        .font(.ui(12))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)

                    if let resetErrorText {
                        Text(resetErrorText)
                            .font(.ui(12))
                            .foregroundStyle(BlitztextTheme.danger)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }

            // Three buttons don't fit the popover width, so the reset moves to its own line.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    openButton
                    recheckButton
                    resetButton
                }
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        openButton
                        recheckButton
                    }
                    resetButton
                }
            }
            if appState.accessibilityStatus.showsPartial {
                // A wrong reading must not cost a working Mac its paste: this hides the
                // warnings; the dictation still stays on the clipboard (`pasteClipboard`).
                Button(AccessibilityGrantTexts.dismissPartialButton) { appState.dismissPartialGrant() }
                    .buttonStyle(SubtleButtonStyle())
                    .help(AccessibilityGrantTexts.dismissPartialHelp)
            }
        }
    }

    private var openButton: some View {
        Button(AccessibilityGrantTexts.openButton(hasProtectionOverride: appState.hasProtectionOverride)) {
            appState.requestAccessibilityPermission()
        }
        .buttonStyle(SubtleButtonStyle())
    }

    private var recheckButton: some View {
        Button("Erneut pr\u{00FC}fen") {
            appState.refreshAccessibilityPermission()
        }
        .buttonStyle(SubtleButtonStyle())
    }

    private var resetButton: some View {
        Button("Freigabe zur\u{00FC}cksetzen") {
            // From 27.3 on a reset would remove a grant that still works: the steps by hand.
            if appState.hasProtectionOverride {
                resetErrorText = AccessibilityGrantTexts.repairSteps
                return
            }
            isResetting = true
            resetErrorText = nil
            Task {
                if !(await appState.resetAccessibilityPermission()) {
                    resetErrorText = L("Zur\u{00FC}cksetzen hat nicht geklappt. In Bedienungshilfen Blitztext mit \u{201E}\u{2212}\u{201C} entfernen und neu hinzuf\u{00FC}gen.")
                }
                isResetting = false
            }
        }
        .buttonStyle(SubtleButtonStyle())
        .disabled(isResetting)
    }
}

/// Shown only when Blitztext runs outside /Applications or a second copy exists.
struct InstallationWarningSection: View {
    @State private var currentInstallLocation = BlitztextInstallLocationService.currentInstallLocation
    @State private var installActionErrorText: String?

    static var isNeeded: Bool {
        guard !BlitztextInstallLocationService.isPreviewBuild else { return false }
        return !BlitztextInstallLocationService.currentInstallLocation.isCanonicalInstall
            || !BlitztextInstallLocationService.otherInstalledBundleURLs.isEmpty
    }

    var body: some View {
        SettingsSection(title: L("Installation")) {

            Text(installationHeadline)
                .font(.ui(11.5, .semibold))
                .foregroundStyle(.primary)

            Text(installationDetail)
                .font(.ui(12))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Text(BlitztextInstallLocationService.bundleURL.path)
                .font(.system(size: 10.5, design: .monospaced))
                .foregroundStyle(.secondary)
                .textSelection(.enabled)

            if !BlitztextInstallLocationService.otherInstalledBundleURLs.isEmpty {
                Text("Auf diesem Mac liegen weitere Blitztext-Kopien. Behalte nur eine, sonst startet die App womöglich doppelt.")
                    .font(.ui(12))
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: 8) {
                if BlitztextInstallLocationService.shouldOfferMoveToApplications {
                    Button("Nach /Applications bewegen") {
                        moveToApplications()
                    }
                    .buttonStyle(SubtleButtonStyle())
                }

                Button("Im Finder zeigen") {
                    revealInFinder(urls: [BlitztextInstallLocationService.bundleURL])
                }
                .buttonStyle(SubtleButtonStyle())

                if !BlitztextInstallLocationService.otherInstalledBundleURLs.isEmpty {
                    Button("Weitere Kopien zeigen") {
                        revealInFinder(urls: BlitztextInstallLocationService.otherInstalledBundleURLs)
                    }
                    .buttonStyle(SubtleButtonStyle())
                }
            }

            if let installActionErrorText {
                Text(installActionErrorText)
                    .font(.ui(12))
                    .foregroundStyle(BlitztextTheme.danger)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .onAppear { refreshInstallState() }
    }

    private var installationHeadline: String {
        switch currentInstallLocation {
        case .applications:
            return L("Blitztext liegt am richtigen Ort.")
        case .userApplications:
            return L("Blitztext liegt noch in ~/Applications.")
        case .outsideApplications:
            return L("Blitztext liegt noch nicht in /Applications.")
        case .unknown:
            return L("Der Installationsort konnte nicht sicher erkannt werden.")
        }
    }

    private var installationDetail: String {
        switch currentInstallLocation {
        case .applications:
            if BlitztextInstallLocationService.otherInstalledBundleURLs.isEmpty {
                return L("Für stabile Login-Items und Updates nur diese Kopie weiterverwenden.")
            }
            return L("Diese Kopie ist korrekt. Zusätzliche Kopien solltest du später entfernen.")
        case .userApplications:
            return L("Für Team-Rollouts und saubere Updates sollte Blitztext nur aus /Applications laufen.")
        case .outsideApplications:
            return L("Verschiebe Blitztext einmal nach /Applications, damit Anmeldestart und spätere Updates sauber bleiben.")
        case .unknown:
            return L("Öffne Blitztext möglichst direkt aus /Applications.")
        }
    }

    private func refreshInstallState() {
        currentInstallLocation = BlitztextInstallLocationService.currentInstallLocation
        installActionErrorText = nil
    }

    private func moveToApplications() {
        installActionErrorText = nil

        do {
            try BlitztextInstallLocationService.moveToApplicationsAndRelaunch()
        } catch {
            installActionErrorText = error.localizedDescription
        }
    }

    private func revealInFinder(urls: [URL]) {
        guard !urls.isEmpty else { return }
        NSWorkspace.shared.activateFileViewerSelecting(urls)
    }
}

struct LaunchAtLoginSection: View {
    @State private var launchAtLoginService = LaunchAtLoginService()

    var body: some View {
        SettingsSection(title: L("Beim Anmelden")) {

            Toggle("Blitztext automatisch starten", isOn: Binding(
                get: { launchAtLoginService.isEnabled },
                set: { launchAtLoginService.setEnabled($0) }
            ))
            .toggleStyle(.trailingSwitch)

            Text(launchAtLoginService.errorText ?? launchAtLoginService.helperText)
                .font(.ui(12))
                .foregroundStyle(
                    launchAtLoginService.errorText == nil
                        ? AnyShapeStyle(.secondary)
                        : AnyShapeStyle(.red)
                )
                .fixedSize(horizontal: false, vertical: true)
        }
        .onAppear { launchAtLoginService.refresh() }
    }
}

/// Version, GitHub, release notes, licenses, updates and removal.
struct AboutBlitztextSection: View {
    @Bindable var appState: AppState

    @State private var showCleanupOptions = false
    @State private var deleteLocalDataOnCleanup = true
    @State private var cleanupStatusText: String?
    @State private var cleanupErrorText: String?

    static let repositoryURL = "https://github.com/cmagnussen/blitztext-app"

    var body: some View {
        SettingsSection(title: L("\u{00DC}ber Blitztext")) {

            HStack(spacing: 10) {
                Text("Version \(appVersion)")
                    .font(.ui(11.5, .semibold))
                Spacer(minLength: 8)
                Button {
                    if let url = URL(string: Self.repositoryURL) {
                        NSWorkspace.shared.open(url)
                    }
                } label: {
                    Label {
                        Text("Auf GitHub ansehen")
                    } icon: {
                        Image("GitHubMark")
                            .resizable()
                            .frame(width: 13, height: 13)
                    }
                    .font(.ui(11.5, .medium))
                }
                .buttonStyle(.glassAction)
                .help("Blitztext ist Open Source. Ein Stern auf GitHub hilft.")
            }

            Button("Feedback senden") { sendFeedback() }
                .buttonStyle(SubtleButtonStyle())
                .help("\u{00D6}ffnet eine vorbereitete Mail an \(FeedbackMail.address). Du siehst alles, bevor sie rausgeht.")

            Button("Neuigkeiten in \(WhatsNew.version) anzeigen") {
                appState.showWhatsNewAgain()
            }
            .buttonStyle(SubtleButtonStyle())

            Button("Lizenzen und Hinweise") {
                if let url = Bundle.main.url(forResource: "Licenses", withExtension: "txt") {
                    NSWorkspace.shared.open(url)
                }
            }
            .buttonStyle(SubtleButtonStyle())

            // Macs where Jamf delivers Blitztext show nothing about updates: nobody has to act.
            if appState.appUpdateService.updatesInApp {
                if !BlitztextInstallLocationService.currentInstallLocation.isCanonicalInstall {
                    Text("Auto-Updates laufen erst sauber, wenn Blitztext aus /Applications gestartet wird.")
                        .font(.ui(12))
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Button("Nach Updates suchen") {
                        appState.appUpdateService.checkForUpdates()
                    }
                    .buttonStyle(SubtleButtonStyle())

                    Toggle("Automatisch nach Updates suchen", isOn: Binding(
                        get: { appState.appUpdateService.automaticallyChecksForUpdates },
                        set: { appState.appUpdateService.automaticallyChecksForUpdates = $0 }
                    ))
                    .toggleStyle(.trailingSwitch)

                    Toggle("Updates automatisch laden", isOn: Binding(
                        get: { appState.appUpdateService.automaticallyDownloadsUpdates },
                        set: { appState.appUpdateService.automaticallyDownloadsUpdates = $0 }
                    ))
                    .toggleStyle(.trailingSwitch)
                }

                Text(appState.appUpdateService.statusText)
                    .font(.ui(12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                // No update feed in this build: new versions come from the releases page.
                Text("Neue Versionen gibt es auf der Releases-Seite.")
                    .font(.ui(12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                Button("Releases-Seite \u{00F6}ffnen") {
                    if let url = URL(string: Self.repositoryURL + "/releases") {
                        NSWorkspace.shared.open(url)
                    }
                }
                .buttonStyle(SubtleButtonStyle())
            }

            Divider().opacity(0.3)

            if showCleanupOptions {
                Toggle("Einstellungen, API-Keys und Modelle l\u{00F6}schen", isOn: $deleteLocalDataOnCleanup)
                    .toggleStyle(.trailingSwitch)

                Text(deleteLocalDataOnCleanup
                    ? "Entfernt auch den Anmeldestart. Blitztext beendet sich danach, dann die App aus /Applications l\u{00F6}schen."
                    : "Entfernt auch den Anmeldestart. Danach Blitztext beenden und die App aus /Applications l\u{00F6}schen.")
                    .font(.ui(12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                HStack(spacing: 8) {
                    Button("Abbrechen") {
                        showCleanupOptions = false
                    }
                    .buttonStyle(SubtleButtonStyle())

                    Button("Jetzt bereinigen") {
                        runCleanup()
                    }
                    .buttonStyle(SubtleButtonStyle())
                    .foregroundStyle(BlitztextTheme.danger)
                }
            } else {
                Button("Blitztext von diesem Mac entfernen \u{2026}") {
                    showCleanupOptions = true
                }
                .buttonStyle(SubtleButtonStyle())
            }

            if let cleanupStatusText {
                Text(cleanupStatusText)
                    .font(.ui(12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if let cleanupErrorText {
                Text(cleanupErrorText)
                    .font(.ui(12))
                    .foregroundStyle(BlitztextTheme.danger)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// A prepared mail in the mail app; without one the address lands on the clipboard.
    private func sendFeedback() {
        let details = [
            "Spracherkennung: \(LocalTranscriptionModel.displayName(for: appState.selectedLocalModelName))",
            "K\u{00FC}rzel: \(appState.appSettings.hotkeyMode == .hold ? "Halten" : "Dr\u{00FC}cken")",
            "KI-Modi: \(appState.appSettings.rewriteEngine.displayName)",
            "Updates: \(appState.appUpdateService.isManagedByDeviceManagement ? "Ger\u{00E4}teverwaltung" : "in der App")",
        ]
        guard let url = FeedbackMail.url(details: details), NSWorkspace.shared.open(url) else {
            appState.copyToClipboard(FeedbackMail.address)
            return
        }
    }

    private var appVersion: String {
        let info = Bundle.main.infoDictionary ?? [:]
        let version = (info["CFBundleShortVersionString"] as? String) ?? "?"
        let build = (info["CFBundleVersion"] as? String) ?? "?"
        return "\(version) (\(build))"
    }

    private func runCleanup() {
        cleanupStatusText = nil
        cleanupErrorText = nil

        if deleteLocalDataOnCleanup {
            // First, so nothing running writes history, meetings or a kept recording back
            // into the folder (and seals it with a new key) after it is gone.
            appState.closeLocalDataForCleanup()
        }
        let report = deleteLocalDataOnCleanup
            ? BlitztextCleanupService.cleanupUserData()
            : BlitztextCleanupService.removeLaunchAtLoginRegistration()

        if deleteLocalDataOnCleanup {
            AIProvider.allCases.forEach(APIKeyStore.delete)
            WebhookSecretStore.deleteAll()
            appState.aiProvider = nil
            appState.aiKeyRevision += 1
        }

        let urlsToReveal = report.knownInstallBundleURLs.isEmpty
            ? [BlitztextInstallLocationService.bundleURL]
            : report.knownInstallBundleURLs
        let failureSummary = report.failedItems
            .map { "\($0.name): \($0.errorDescription)" }
            .joined(separator: "\n")

        if deleteLocalDataOnCleanup {
            // Without its data this session must not go on: a new recording would write audio
            // that no store takes any more. Blitztext quits, also after a partial cleanup,
            // which says first what is left.
            if !report.failedItems.isEmpty {
                let alert = NSAlert()
                alert.messageText = L("Nicht alles konnte bereinigt werden")
                alert.informativeText = failureSummary + L("\n\nBlitztext wird jetzt beendet.")
                alert.alertStyle = .warning
                alert.runModal()
            }
            revealInFinder(urls: urlsToReveal)
            NSApp.terminate(nil)
            return
        }

        if report.failedItems.isEmpty {
            cleanupStatusText = L("Anmeldestart wurde deaktiviert. Jetzt Blitztext beenden und aus /Applications löschen.")
            showCleanupOptions = false
            revealInFinder(urls: urlsToReveal)
            return
        }

        cleanupErrorText = L("Nicht alles konnte bereinigt werden:\n\(failureSummary)")
    }

    private func revealInFinder(urls: [URL]) {
        guard !urls.isEmpty else { return }
        NSWorkspace.shared.activateFileViewerSelecting(urls)
    }
}

// MARK: - Meeting

/// The switches for a meeting are on its start page, which remembers the last choice; a
/// second copy here would change the same values from two places.
struct MeetingNotesSection: View {
    var body: some View {
        SettingsSection(title: L("Aufnahmen")) {
            Text("Online-Meeting, Live-Notizen und Zusammenfassung w\u{00E4}hlst du beim Start eines Meetings. Blitztext merkt sich die letzte Wahl.")
                .font(.ui(12))
                .fixedSize(horizontal: false, vertical: true)
            Text("Die Aufnahme wird nach der Auswertung gel\u{00F6}scht. Ein Meeting ohne Auswertung beh\u{00E4}lt sie 30 Tage. Transkript und Zusammenfassung liegen verschl\u{00FC}sselt auf diesem Mac.")
                .font(.ui(12))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

// MARK: - Settings panes

struct CustomizeSettingsView: View {
    @Bindable var appState: AppState
    var pane: SettingsPane = .general
    @State private var newTerm = ""
    @State private var transferStatus: String?
    @State private var showsImproverPrompt = false
    @State private var showsDampfPrompt = false

    private var installedLocalModels: [LocalTranscriptionModel] {
        LocalTranscriptionService.installedModels()
    }

    private var localModelOptions: [LocalTranscriptionModel] {
        LocalTranscriptionService.modelOptions(selected: appState.selectedLocalModelName)
    }

    private var installedModelsText: String {
        let count = installedLocalModels.count
        return count == 1 ? L("1 Modell f\u{00FC}r die Spracherkennung installiert.") : L("\(count) Modelle f\u{00FC}r die Spracherkennung installiert.")
    }

    /// The modes in "Tastenkürzel": the menu's modes, and Blitztext Lokal after Blitztext.
    /// It has no menu entry, but its fn combo works, so it must be visible here.
    private var shortcutListModes: [WorkflowType] {
        appState.menuModes.flatMap { $0 == .tapTalk ? [$0, .localTapTalk] : [$0] }
    }

    private var aiEngineStatusText: String {
        switch TextRewriter.localAvailability {
        case .available:
            return appState.appSettings.rewriteEngine == .automatic
                ? L("Apple Intelligence ist bereit. Umformulieren läuft auf diesem Mac.")
                : L("Umformulieren läuft über den Modell-Anbieter unten.")
        case .unavailable(let reason):
            return appState.isAIProviderReady
                ? L("\(reason) Bis dahin übernimmt der Modell-Anbieter unten.")
                : L("\(reason) Für die KI-Modi unten einen Modell-Anbieter mit API-Key hinterlegen.")
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {

            if pane == .general {
            if !appState.accessibilityPermissionGranted || appState.accessibilityStatus.showsPartial {
                PermissionWarningSection(appState: appState)
            }
            if InstallationWarningSection.isNeeded {
                InstallationWarningSection()
            }

            PipelineOverviewSection(appState: appState)

            UILanguageSection()

            LaunchAtLoginSection()

            WebhookSettingsSection(appState: appState)

            AboutBlitztextSection(appState: appState)
            }

            if pane == .dictation {
            // MARK: Tastenkuerzel
            SettingsSection(title: L("Tastenk\u{00FC}rzel")) {

                VStack(spacing: 6) {
                    ForEach(shortcutListModes) { type in
                        HStack(spacing: 6) {
                            let replaced = appState.appSettings.customHotkey(for: type) != nil
                                && !appState.hotkeyService.failedCustomHotkeys.contains(type)
                            let switchedOff = appState.appSettings.switchedOffFnShortcuts.contains(type)
                            if type.isBuiltIn {
                                Text(type.hotkeyLabel)
                                    .font(.system(size: 10.5, design: .monospaced))
                                    .lineLimit(1)
                                    .strikethrough(replaced || switchedOff)
                                    .foregroundStyle(replaced || switchedOff ? .tertiary : .secondary)
                                    .frame(width: 118, alignment: .leading)
                                    .help(replaced
                                        ? L("Ersetzt durch dein eigenes K\u{00FC}rzel")
                                        : switchedOff ? L("Ausgeschaltet") : L("Standard-K\u{00FC}rzel, nur auf Apple-Tastaturen"))
                            } else {
                                Text("kein fn")
                                    .font(.system(size: 10.5, design: .monospaced))
                                    .foregroundStyle(.tertiary)
                                    .frame(width: 118, alignment: .leading)
                                    .help("Eigene Modi starten nur mit einem eigenen K\u{00FC}rzel.")
                            }
                            Text(appState.displayName(for: type))
                                .font(.ui(11.5, .medium))
                                .lineLimit(1)
                            Spacer(minLength: 4)
                            HotkeyRecorderButton(appState: appState, type: type)
                        }
                    }
                }

                Text("Eigenes K\u{00FC}rzel rechts festlegen, z.\u{202F}B. \u{2303}\u{2325}D oder F13. Es ersetzt das fn-K\u{00FC}rzel dieses Modus. N\u{00F6}tig f\u{00FC}r externe Tastaturen, dort funktioniert fn nicht. \u{2303}Space und \u{2303}\u{2325}Space belegt macOS f\u{00FC}r die Eingabequelle.")
                    .font(.ui(12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                // Blitztext Lokal is not in the menu, so its fn combo gets a switch here
                // (public issue #89: it kept starting dictation after all shortcuts were replaced).
                Toggle("fn + Shift + Ctrl startet Blitztext Lokal", isOn: $appState.appSettings.usesLocalFnShortcut)
                    .toggleStyle(.trailingSwitch)
                    .font(.ui(11.5))

                Text("Blitztext Lokal schreibt wortgenau wie Blitztext, nur ohne Modus je App, und steht nicht im Men\u{00FC}. Ist der Schalter aus, startet fn + Shift + Ctrl nichts mehr.")
                    .font(.ui(12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                // Mode picker
                VStack(alignment: .leading, spacing: 8) {
                    Text("Modus")
                        .font(.ui(12))
                        .foregroundStyle(.secondary)

                    SegmentedToggle(
                        options: HotkeyMode.allCases,
                        selection: $appState.appSettings.hotkeyMode,
                        label: { $0.displayName }
                    )
                }
            }

            // MARK: Aufnahme & Einfuegen
            SettingsSection(title: L("Aufnahme & Einf\u{00FC}gen")) {

                MicrophonePickerRow()

                Toggle("Aufnahmeanzeige zeigen", isOn: $appState.appSettings.showsRecordingIndicator)
                    .toggleStyle(.trailingSwitch)

                Text("Eine kleine lila Anzeige bewegt sich mit deiner Stimme, solange Blitztext aufnimmt und schreibt. Ein Klick stoppt die Aufnahme oder öffnet das laufende Meeting. Ziehen verschiebt sie, ein Rechtsklick blendet sie für die laufende Aufnahme aus.")
                    .font(.ui(12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                Toggle("Ton aus w\u{00E4}hrend der Aufnahme", isOn: $appState.appSettings.muteOutputWhileRecording)
                    .toggleStyle(.trailingSwitch)
                    .font(.ui(11.5))

                Text("Podcast, Musik oder Video sind stumm, solange Blitztext aufnimmt, und danach sofort wieder zu h\u{00F6}ren. Pausieren kann Blitztext sie nicht, weil macOS Apps nicht verr\u{00E4}t, was gerade l\u{00E4}uft.")
                    .font(.ui(12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                Toggle("Zwischenablage danach wiederherstellen", isOn: $appState.appSettings.restoreClipboardAfterPaste)
                    .toggleStyle(.trailingSwitch)
                    .font(.ui(11.5))

                Text("Was du vorher kopiert hattest, ist nach dem Einf\u{00FC}gen wieder da.")
                    .font(.ui(12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                Toggle("Automatische Abs\u{00E4}tze", isOn: $appState.appSettings.automaticParagraphs)
                    .toggleStyle(.trailingSwitch)
                    .font(.ui(11.5))

                Text("Lange Diktate und Audiodateien bekommen nach etwa vier S\u{00E4}tzen einen Absatz. W\u{00F6}rter und Satzzeichen bleiben, wie sie sind.")
                    .font(.ui(12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                Toggle("An den Text am Cursor anpassen", isOn: $appState.appSettings.fitToSurroundingText)
                    .toggleStyle(.trailingSwitch)
                    .font(.ui(11.5))

                Text("Setzt Leerzeichen und Gro\u{00DF}- und Kleinschreibung passend zum Text davor und danach, am Ende eines mehrzeiligen Textfelds auch ein Leerzeichen zum Weiterschreiben. Blitztext liest dazu das Textfeld \u{00FC}ber die Bedienungshilfen, Passwortfelder nie.")
                    .font(.ui(12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                GermanVariantPicker(selection: $appState.appSettings.germanVariant)

                VStack(alignment: .leading, spacing: 8) {
                    Text("Verlauf aufbewahren")
                        .font(.ui(12))
                        .foregroundStyle(.secondary)

                    SegmentedToggle(
                        options: HistoryRetention.allCases,
                        selection: $appState.appSettings.historyRetention,
                        label: { $0.displayName }
                    )

                    Text("Nur auf diesem Mac und verschl\u{00FC}sselt. Aus l\u{00F6}scht den Verlauf sofort.")
                        .font(.ui(12))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            }

            if pane == .models {
            // MARK: Spracherkennung
            SettingsSection(title: L("Spracherkennung")) {

                Text("Blitztext transkribiert immer auf diesem Mac. Das Audio verlässt das Gerät nicht.")
                    .font(.ui(12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                HStack(spacing: 6) {
                    Image(systemName: appState.selectedLocalModelIsInstalled ? "checkmark.circle.fill" : "arrow.down.circle.fill")
                        .font(.ui(11, .semibold))
                        .foregroundStyle(appState.selectedLocalModelIsInstalled ? BlitztextTheme.accent : .secondary)
                    Text(appState.selectedLocalModelIsInstalled ? installedModelsText : L("Das ausgewählte Modell wird beim Installieren lokal gespeichert."))
                        .font(.ui(12))
                        .foregroundStyle(.secondary)
                    Spacer()
                }

                HStack(spacing: 8) {
                    Text("Sprache")
                        .font(.ui(12))
                        .foregroundStyle(.secondary)

                    Picker("", selection: Binding(
                        get: { appState.transcriptionSettings.language },
                        set: { appState.transcriptionSettings.language = $0 }
                    )) {
                        ForEach(TranscriptionSettings.languageOptions, id: \.code) { option in
                            Text(option.label).tag(option.code)
                        }
                    }
                    .labelsHidden()
                    .controlSize(.small)
                }

                Text(appState.transcriptionSettings.usesAutomaticLanguage
                     ? "Das Modell erkennt die Sprache jedes Diktats selbst. Gut, wenn du in mehreren Sprachen diktierst; bei sehr kurzen Diktaten kann es daneben liegen."
                     : "Die gewählte Sprache hilft dem Modell bei kurzen oder leisen Diktaten. Zum Diktieren in mehreren Sprachen „Automatisch erkennen“ wählen.")
                    .font(.ui(12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                HStack(spacing: 8) {
                    Text("Lokales Modell")
                        .font(.ui(12))
                        .foregroundStyle(.secondary)

                    Picker("", selection: Binding(
                        get: { appState.selectedLocalModelName },
                        set: { appState.appSettings.selectedLocalTranscriptionModelName = $0 }
                    )) {
                        ForEach(localModelOptions) { model in
                            Text(model.pickerLabel).tag(model.id)
                        }
                    }
                    .labelsHidden()
                    .controlSize(.small)
                    .disabled(appState.isDownloadingLocalModel)
                }

                Text(SpeechModelRecommendation.line(selected: appState.selectedLocalModelName))
                    .font(.ui(11.5, .medium))
                    .foregroundStyle(BlitztextTheme.accent)
                    .fixedSize(horizontal: false, vertical: true)

                if let rating = LocalModelRating.rating(for: appState.selectedLocalModelName) {
                    ModelRatingPanel(rating: rating, modelName: appState.selectedLocalModelName)
                }

                if LocalTranscriptionService.normalizedModelName(appState.selectedLocalModelName) != ParakeetTranscriber.modelName {
                    Text(SpeechModelRecommendation.meetingNote)
                        .font(.ui(10.5))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if let progress = appState.localModelDownloadProgress {
                    VStack(alignment: .leading, spacing: 4) {
                        ProgressView(value: progress)
                        Text(appState.localModelDownloadStatusText ?? L("Modell wird geladen..."))
                            .font(.ui(12))
                            .foregroundStyle(.secondary)
                    }
                } else {
                    HStack(spacing: 10) {
                        Button(appState.localModelDownloadButtonTitle) {
                            appState.installSelectedLocalModel()
                        }
                        .controlSize(.small)
                        .disabled(appState.selectedLocalModelIsInstalled)

                        Link("Modellseite", destination: LocalTranscriptionService.modelPageURL(for: appState.selectedLocalModelName))
                            .font(.ui(10.5, .medium))
                    }
                }

                if let errorText = appState.localModelDownloadErrorText {
                    Text(errorText)
                        .font(.ui(12))
                        .foregroundStyle(BlitztextTheme.danger)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Divider().opacity(0.3)

                InstalledSpeechModelsView(appState: appState)
            }

            // MARK: KI-Modi
            SettingsSection(title: L("KI-Modi")) {

                Picker("", selection: $appState.appSettings.rewriteEngine) {
                    ForEach(TextRewriter.Engine.allCases) { engine in
                        Text(engine.displayName).tag(engine)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()

                Text(aiEngineStatusText)
                    .font(.ui(12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                Toggle("KI-Modi sehen den Text am Cursor", isOn: $appState.appSettings.aiSeesFieldContext)
                    .toggleStyle(.trailingSwitch)
                    .font(.ui(11.5))

                Text("Blitztext+, $%&!, :) und eigene Modi bekommen den Text rund um den Cursor als Kontext, etwa die Mail, auf die du antwortest. Mit einem Modell-Anbieter geht dieser Text mit an den Anbieter.")
                    .font(.ui(12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            MacAIProviderSection(appState: appState)

            HStack(spacing: 8) {
                Text("Das lokale KI-Modell f\u{00FC}r Meetings steht unter Meeting.")
                    .font(.ui(12))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 4)
                Button("Zu Meeting") { appState.settingsPane = .meeting }
                    .buttonStyle(.subtle)
            }
            }

            if pane == .meeting {
            LocalLanguageModelSection()

            MeetingNotesSection()
            }

            if pane == .workflows {
            ForEach([WorkflowType.tapTalk, .localTapTalk]) { type in
                SettingsSection(title: appState.displayName(for: type)) {
                    ModeSummary(appState: appState, type: type)
                    PressReturnAfterInsertToggle(appState: appState, type: type)
                }
            }

            // MARK: Blitztext+
            SettingsSection(title: appState.displayName(for: .textImprover)) {
                ModeSummary(appState: appState, type: .textImprover)
                PressReturnAfterInsertToggle(appState: appState, type: .textImprover)

                VStack(alignment: .leading, spacing: 8) {
                    Text("Schreibstil")
                        .font(.ui(12))
                        .foregroundStyle(.secondary)

                    SegmentedToggle(
                        options: TextImprovementSettings.TextTone.allCases,
                        selection: $appState.textImprovementSettings.tone,
                        label: { $0.displayName }
                    )
                }

                VStack(alignment: .leading, spacing: 8) {
                    Text("Kontext")
                        .font(.ui(12))
                        .foregroundStyle(.secondary)

                    TextField("z.B. \"E-Mails im Bereich Unternehmensberatung\"", text: $appState.textImprovementSettings.context)
                        .textFieldStyle(.roundedBorder)
                        .font(.ui(12))
                }

                DisclosureGroup(isExpanded: $showsImproverPrompt) {
                    PromptEditor(
                        text: $appState.textImprovementSettings.systemPrompt,
                        placeholder: L("z.B. \"Schreibe pr\u{00E4}gnant und ohne F\u{00FC}llw\u{00F6}rter.\""),
                        height: 64
                    )
                    .padding(.top, 6)
                } label: {
                    Text(appState.textImprovementSettings.systemPrompt.isEmpty ? "Eigene Anweisung" : "Eigene Anweisung (aktiv)")
                        .font(.ui(12))
                        .foregroundStyle(.secondary)
                }
            }

            // MARK: Blitztext $%&!
            SettingsSection(title: appState.displayName(for: .dampfAblassen)) {
                ModeSummary(appState: appState, type: .dampfAblassen)
                PressReturnAfterInsertToggle(appState: appState, type: .dampfAblassen)

                DisclosureGroup(isExpanded: $showsDampfPrompt) {
                    VStack(alignment: .leading, spacing: 6) {
                        PromptEditor(
                            text: $appState.dampfAblassenSettings.systemPrompt,
                            placeholder: L("z.B. \"Formuliere den Text sachlich und freundlich um.\""),
                            height: 110
                        )
                        if dampfPromptIsCustom {
                            Button("Standard wiederherstellen") {
                                appState.dampfAblassenSettings.systemPrompt = ModePrompts.dampfAblassenDefault
                            }
                            .buttonStyle(SubtleButtonStyle())
                        }
                    }
                    .padding(.top, 6)
                } label: {
                    Text(dampfPromptIsCustom ? "Anweisung (angepasst)" : "Anweisung (Standard)")
                        .font(.ui(12))
                        .foregroundStyle(.secondary)
                }
            }

            // MARK: Blitztext :)
            SettingsSection(title: appState.displayName(for: .emojiText)) {
                ModeSummary(appState: appState, type: .emojiText)
                PressReturnAfterInsertToggle(appState: appState, type: .emojiText)

                VStack(alignment: .leading, spacing: 8) {
                    Text("Emoji-Dichte")
                        .font(.ui(12))
                        .foregroundStyle(.secondary)

                    SegmentedToggle(
                        options: EmojiTextSettings.EmojiDensity.allCases,
                        selection: $appState.emojiTextSettings.emojiDensity,
                        label: { $0.displayName }
                    )
                }
            }

            CustomModesSection(appState: appState)

            AppModeRulesSection(appState: appState)
            }

            if pane == .dictionary {
            // MARK: Eigennamen
            SettingsSection(title: L("Eigennamen")) {

                Text("Namen und Fachbegriffe, die Blitztext genau so schreiben soll. KI-Modi \u{00FC}bernehmen sie unver\u{00E4}ndert.")
                    .font(.ui(12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                // Term chips
                if !appState.textImprovementSettings.customTerms.isEmpty {
                    FlowLayout(spacing: 5) {
                        ForEach(appState.textImprovementSettings.customTerms, id: \.self) { term in
                            HStack(spacing: 3) {
                                Text(term)
                                    .font(.ui(12))
                                Button {
                                    withAnimation(.easeOut(duration: 0.15)) {
                                        appState.textImprovementSettings.customTerms.removeAll { $0 == term }
                                    }
                                } label: {
                                    Image(systemName: "xmark")
                                        .font(.ui(7, .bold))
                                        .foregroundStyle(.tertiary)
                                }
                                .buttonStyle(SubtleButtonStyle())
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(
                                Capsule()
                                    .fill(Color(nsColor: .controlBackgroundColor))
                            )
                            .overlay(
                                Capsule()
                                    .strokeBorder(Color.primary.opacity(0.04), lineWidth: 0.5)
                            )
                        }
                    }
                }

                HStack(spacing: 6) {
                    TextField("Neuer Begriff", text: $newTerm)
                        .textFieldStyle(.roundedBorder)
                        .font(.ui(12))
                        .onSubmit { addTerm() }

                    Button { addTerm() } label: {
                        Image(systemName: "plus.circle.fill")
                            .font(.ui(16))
                            .foregroundStyle(BlitztextTheme.accent)
                    }
                    .buttonStyle(SubtleButtonStyle())
                    .disabled(newTerm.trimmingCharacters(in: .whitespaces).isEmpty)
                }

                Toggle("Eigennamen automatisch korrigieren", isOn: $appState.appSettings.correctCustomTermsEnabled)
                    .toggleStyle(.trailingSwitch)
                    .font(.ui(11.5))

                Text("Korrigiert \u{00E4}hnlich klingende Schreibweisen auf deine Eigennamen, z.\u{202F}B. \u{201E}Black Boat\u{201C} zu \u{201E}Blackboat\u{201C}. Echte W\u{00F6}rter bleiben unver\u{00E4}ndert.")
                    .font(.ui(12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            ReplacementsSection(appState: appState)

            SettingsSection(title: L("Kopieren und Einf\u{00FC}gen")) {
                Text("Nimmt das ganze W\u{00F6}rterbuch als Text mit, zum Beispiel auf das iPhone. Eine Zeile pro Eintrag, Ersetzungen als \u{201E}gesprochen -> geschrieben\u{201C}. Beim Einf\u{00FC}gen kommt nur Neues dazu, nichts wird ersetzt oder gel\u{00F6}scht.")
                    .font(.ui(12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                HStack(spacing: 8) {
                    Button("Kopieren") { copyDictionary() }
                        .disabled(appState.textImprovementSettings.customTerms.isEmpty && appState.textImprovementSettings.replacements.isEmpty)
                    Button("Einf\u{00FC}gen") { pasteDictionary() }
                }
                .font(.ui(12))

                if let transferStatus {
                    Text(transferStatus)
                        .font(.ui(12))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            SettingsSection(title: L("F\u{00FC}llw\u{00F6}rter")) {
                Toggle("\u{201E}\u{00C4}h\u{201C} und \u{201E}\u{00E4}hm\u{201C} entfernen", isOn: $appState.appSettings.removeFillerWordsEnabled)
                    .toggleStyle(.trailingSwitch)
                    .font(.ui(11.5))
            }
            }

        }
    }

    private var dampfPromptIsCustom: Bool {
        appState.dampfAblassenSettings.systemPrompt != ModePrompts.dampfAblassenDefault
    }

    private func addTerm() {
        let trimmed = newTerm.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, !appState.textImprovementSettings.customTerms.contains(trimmed) else { return }
        withAnimation(.easeOut(duration: 0.15)) {
            appState.textImprovementSettings.customTerms.append(trimmed)
        }
        newTerm = ""
    }

    /// All terms, then all replacements, as text on the clipboard.
    private func copyDictionary() {
        let text = DictionaryTransfer.format(
            terms: appState.textImprovementSettings.customTerms,
            replacements: appState.textImprovementSettings.replacements
        )
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        transferStatus = DictionaryTransfer.copyMessage(terms: appState.textImprovementSettings.customTerms, replacements: appState.textImprovementSettings.replacements)
    }

    /// Merges the clipboard text into the dictionary. One assignment, so it is saved like
    /// any other change.
    private func pasteDictionary() {
        let text = NSPasteboard.general.string(forType: .string) ?? ""
        var settings = appState.textImprovementSettings
        let result = DictionaryTransfer.merge(
            DictionaryTransfer.parse(text),
            terms: &settings.customTerms,
            replacements: &settings.replacements
        )
        withAnimation(.easeOut(duration: 0.15)) {
            appState.textImprovementSettings = settings
        }
        transferStatus = result.message
    }
}

// MARK: - Mode settings helpers

struct PressReturnAfterInsertToggle: View {
    @Bindable var appState: AppState
    let type: WorkflowType

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle("Nach dem Einfügen Enter drücken", isOn: Binding(
                get: { appState.appSettings.pressesReturn(for: type) },
                set: { appState.appSettings.setPressesReturn($0, for: type) }
            ))
            .toggleStyle(.trailingSwitch)
            .font(.ui(11.5))

            Text("Enter sendet in vielen Apps die Eingabe ab, etwa im Chat oder in der Suche.")
                .font(.ui(12))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// What a mode does and which shortcut starts it, at the top of its settings.
private struct ModeSummary: View {
    @Bindable var appState: AppState
    let type: WorkflowType

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(type.subtitle)
                .font(.ui(12))
                .foregroundStyle(.secondary)
            Spacer(minLength: 6)
            Text(appState.hotkeyLabel(for: type))
                .font(.system(size: 10.5, design: .monospaced))
                .foregroundStyle(.tertiary)
        }
    }
}

/// Multi-line instruction field with a placeholder.
struct PromptEditor: View {
    @Binding var text: String
    let placeholder: String
    let height: CGFloat

    var body: some View {
        TextEditor(text: $text)
            .font(.ui(12))
            .frame(height: height)
            .scrollContentBackground(.hidden)
            .padding(8)
            .background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.primary.opacity(0.06), lineWidth: 0.5))
            .overlay(alignment: .topLeading) {
                if text.isEmpty {
                    Text(placeholder)
                        .font(.ui(12))
                        .foregroundStyle(.quaternary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 12)
                        .allowsHitTesting(false)
                }
            }
    }
}

/// "Ersetzungen" in the dictionary: the rules, and one form to add a rule or edit one in place.
/// The written side may span several lines (a signature), so Return makes a line break and
/// Cmd+Return saves.
struct ReplacementsSection: View {
    @Bindable var appState: AppState
    @State private var spoken = ""
    @State private var written = ""
    /// The id of the rule in the form, nil while adding a new one.
    @State private var editingID: String?
    @FocusState private var focus: Field?

    private enum Field { case spoken, written }

    #if DEBUG
    /// Rule the snapshot renderer shows in the form; nil in normal use.
    static var debugEditingID: String?
    #endif

    private var rules: [TermReplacement] { appState.textImprovementSettings.replacements }

    private var draft: TermReplacement { TermReplacement.cleaned(spoken: spoken, written: written) }

    private var canSave: Bool { !draft.spoken.isEmpty && !draft.written.isEmpty }

    var body: some View {
        SettingsSection(title: L("Ersetzungen")) {
            Text("F\u{00FC}r Begriffe, die anders klingen, als sie geschrieben werden. Zum Beispiel wird aus \u{201E}n acht n\u{201C} immer \u{201E}n8n\u{201C}. Geschrieben darf auch mehrere Zeilen haben, etwa f\u{00FC}r einen Gru\u{00DF} mit Namen.")
                .font(.ui(12))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            ForEach(rules) { rule in
                row(rule)
            }

            form

            Text("Kurze K\u{00FC}rzel wie \u{201E}gs\u{201C} erkennt die Spracherkennung schlecht. Nimm lieber ein echtes Wort, etwa \u{201E}Gru\u{00DF}formel\u{201C}.")
                .font(.ui(11))
                .foregroundStyle(.tertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .onAppear {
            #if DEBUG
            if let id = Self.debugEditingID, let rule = rules.first(where: { $0.id == id }) { startEditing(rule) }
            #endif
        }
    }

    private func row(_ rule: TermReplacement) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(rule.spoken)
                .foregroundStyle(.secondary)
            Image(systemName: "arrow.right")
                .font(.ui(8, .semibold))
                .foregroundStyle(.tertiary)
            Text(rule.written)
                .fontWeight(.semibold)
                .lineLimit(6)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 6)
            Button { startEditing(rule) } label: {
                Image(systemName: "pencil")
                    .font(.ui(9, .semibold))
                    .foregroundStyle(.tertiary)
            }
            .buttonStyle(SubtleButtonStyle())
            .help("Ersetzung bearbeiten")
            Button { remove(rule) } label: {
                Image(systemName: "xmark")
                    .font(.ui(7, .bold))
                    .foregroundStyle(.tertiary)
            }
            .buttonStyle(SubtleButtonStyle())
            .help("Ersetzung entfernen")
        }
        .font(.ui(12))
        .padding(.vertical, 3)
        .padding(.horizontal, 6)
        .background(
            RoundedRectangle(cornerRadius: 6)
                .fill(editingID == rule.id ? BlitztextTheme.accent.opacity(0.10) : Color.clear)
        )
        .contentShape(Rectangle())
        .onTapGesture { startEditing(rule) }
        .padding(.horizontal, -6)
    }

    private var form: some View {
        VStack(alignment: .leading, spacing: 6) {
            if editingID != nil {
                Text("Ersetzung bearbeiten")
                    .font(.ui(11, .semibold))
                    .foregroundStyle(.secondary)
            }
            TextField("Gesprochen", text: $spoken)
                .textFieldStyle(.roundedBorder)
                .font(.ui(12))
                .focused($focus, equals: .spoken)
                .onSubmit { focus = .written }
            PromptEditor(text: $written, placeholder: L("Geschrieben"), height: 44)
                .focused($focus, equals: .written)
            HStack(spacing: 8) {
                Text("Return macht eine neue Zeile, \u{2318}Return sichert.")
                    .font(.ui(11))
                    .foregroundStyle(.tertiary)
                Spacer()
                if editingID != nil {
                    Button("Abbrechen") { resetForm() }
                        .keyboardShortcut(.cancelAction)
                }
                Button(editingID == nil ? "Hinzuf\u{00FC}gen" : "Sichern") { save() }
                    .keyboardShortcut(.return, modifiers: .command)
                    .disabled(!canSave)
            }
            .font(.ui(12))
        }
    }

    private func startEditing(_ rule: TermReplacement) {
        editingID = rule.id
        spoken = rule.spoken
        written = rule.written
        focus = .written
    }

    private func save() {
        guard canSave else { return }
        let rules = TermReplacement.saving(draft, replacing: editingID, in: rules)
        withAnimation(.easeOut(duration: 0.15)) {
            appState.textImprovementSettings.replacements = rules
        }
        resetForm()
        focus = .spoken
    }

    private func remove(_ rule: TermReplacement) {
        if editingID == rule.id { resetForm() }
        withAnimation(.easeOut(duration: 0.15)) {
            appState.textImprovementSettings.replacements.removeAll { $0.id == rule.id }
        }
    }

    private func resetForm() {
        editingID = nil
        spoken = ""
        written = ""
    }
}

// MARK: - Hotkey Recorder

struct HotkeyRecorderButton: View {
    @Bindable var appState: AppState
    let type: WorkflowType

    @State private var isRecording = false
    @State private var monitor: Any?
    @State private var globalMonitor: Any?
    @State private var needsModifierHint = false
    /// fn cannot be part of a global shortcut; macOS does not report it to Carbon hotkeys.
    @State private var fnHint = false

    private var combo: KeyCombo? {
        appState.appSettings.customHotkey(for: type)
    }

    private var registrationFailed: Bool {
        combo != nil && appState.hotkeyService.failedCustomHotkeys.contains(type)
    }

    var body: some View {
        HStack(spacing: 4) {
            Button {
                isRecording ? stopRecording() : startRecording()
            } label: {
                Text(buttonTitle)
                    .font(.system(size: 10.5, weight: .medium, design: combo == nil || isRecording ? .default : .rounded))
                    .foregroundStyle(isRecording ? BlitztextTheme.accent : (combo == nil ? .secondary : .primary))
                    .lineLimit(1)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(
                        RoundedRectangle(cornerRadius: 5)
                            .fill(isRecording ? BlitztextTheme.accent.opacity(0.12) : Color.primary.opacity(0.05))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 5)
                            .strokeBorder(registrationFailed ? BlitztextTheme.danger : Color.primary.opacity(0.08), lineWidth: 0.8)
                    )
            }
            .buttonStyle(.plain)
            .help(helpText)

            if combo != nil && !isRecording {
                Button {
                    appState.setCustomHotkey(nil, for: type)
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.ui(10.5))
                        .foregroundStyle(.tertiary)
                }
                .buttonStyle(SubtleButtonStyle())
                .help("Eigenes K\u{00FC}rzel entfernen")
            }
        }
        .onDisappear { stopRecording() }
    }

    private var buttonTitle: String {
        if isRecording {
            if fnHint { return L("fn geht nicht") }
            return needsModifierHint ? "+ \u{2303}\u{2325}\u{2318}" : L("Dr\u{00FC}cken ...")
        }
        if let combo {
            return combo.displayLabel.replacingOccurrences(of: " + ", with: "")
        }
        return L("Eigenes")
    }

    private var helpText: String {
        if registrationFailed {
            return L("Dieses K\u{00FC}rzel ist bereits von macOS oder einer anderen App belegt.")
        }
        return isRecording
            ? L("Tastenkombination mit \u{2303}, \u{2325} oder \u{2318} dr\u{00FC}cken (fn geht nicht), Escape bricht ab.")
            : L("Eigenes Tastenk\u{00FC}rzel festlegen")
    }

    private func startRecording() {
        guard monitor == nil else { return }
        isRecording = true
        needsModifierHint = false
        fnHint = false
        appState.hotkeyService.setCustomHotkeysSuspended(true)

        // A local monitor only sees keys while Blitztext is the active app. The
        // settings live in a popover of an accessory app, so make sure it is key.
        NSApp.activate(ignoringOtherApps: true)
        NSApp.windows.first { $0.isVisible && $0.canBecomeKey && $0.className.contains("Popover") }?.makeKey()

        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            handleCaptured(event)
            return nil
        }
        // Fallback when another app keeps focus anyway (needs Accessibility,
        // which Blitztext already has for pasting). The key press still reaches
        // that app, but the shortcut gets recorded.
        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { event in
            DispatchQueue.main.async { handleCaptured(event) }
        }
    }

    private func handleCaptured(_ event: NSEvent) {
        guard isRecording else { return }
        switch KeyCombo.capture(from: event) {
        case .combo(let combo):
            appState.setCustomHotkey(combo, for: type)
            stopRecording()
        case .cancelled:
            stopRecording()
        case .needsModifier:
            needsModifierHint = true
            fnHint = event.modifierFlags.contains(.function)
        }
    }

    private func stopRecording() {
        if let monitor {
            NSEvent.removeMonitor(monitor)
        }
        if let globalMonitor {
            NSEvent.removeMonitor(globalMonitor)
        }
        monitor = nil
        globalMonitor = nil
        isRecording = false
        needsModifierHint = false
        fnHint = false
        appState.hotkeyService.setCustomHotkeysSuspended(false)
    }
}

// MARK: - Flow Layout (for term tags)

struct FlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let result = arrangeSubviews(proposal: proposal, subviews: subviews)
        return result.size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let result = arrangeSubviews(proposal: proposal, subviews: subviews)
        for (index, position) in result.positions.enumerated() {
            subviews[index].place(at: CGPoint(x: bounds.minX + position.x, y: bounds.minY + position.y), proposal: .unspecified)
        }
    }

    private func arrangeSubviews(proposal: ProposedViewSize, subviews: Subviews) -> (positions: [CGPoint], size: CGSize) {
        let maxWidth = proposal.width ?? .infinity
        var positions: [CGPoint] = []
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        var maxX: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x + size.width > maxWidth && x > 0 {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            positions.append(CGPoint(x: x, y: y))
            rowHeight = max(rowHeight, size.height)
            x += size.width + spacing
            maxX = max(maxX, x)
        }

        return (positions, CGSize(width: maxX, height: y + rowHeight))
    }
}

// MARK: - Mikrofon

/// Which microphone Blitztext records with; "macOS-Standard" follows the system setting.
struct MicrophonePickerRow: View {
    @State private var selection = MicrophoneSelection.chosenDevice()?.id ?? MicrophoneSelection.preferredUID
    @State private var devices = MicrophoneSelection.inputDevices()
    @State private var status = MicrophoneSelection.status
    @State private var observer: MicrophoneSelection.Observer?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Mikrofon")
                Spacer()
                Picker("", selection: $selection) {
                    Text("macOS-Standard").tag("")
                    if !selection.isEmpty && !devices.contains(where: { $0.id == selection }) {
                        Text("\(MicrophoneSelection.displayName(preferredUID: selection, storedName: MicrophoneSelection.preferredName)) (nicht verbunden)")
                            .tag(selection)
                    }
                    ForEach(devices) { device in
                        Text(device.name).tag(device.id)
                    }
                }
                .labelsHidden()
                .controlSize(.small)
                .fixedSize()
                Button {
                    refresh()
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .buttonStyle(.borderless)
                .help("Mikrofone neu suchen")
            }
            // Public issue #55: dictation records from the device itself, the macOS input stays.
            Text("Gilt f\u{00FC}r Diktate. Blitztext nimmt direkt von diesem Mikrofon auf, die Einstellung in macOS bleibt, wie sie ist. Ist es nicht verbunden oder schlie\u{00DF}t du danach ein neues Mikrofon an, das macOS als Eingang nimmt, nimmt Blitztext den macOS-Standard. Meetings nehmen immer mit dem macOS-Standard auf.")
                .font(.ui(12))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            switch status {
            case .asChosen:
                EmptyView()
            case .chosenMissing(let name, let defaultName):
                Text(defaultName.map { "\u{201E}\(name)\u{201C} ist nicht verbunden. Diktate nehmen gerade mit dem macOS-Standard \u{201E}\($0)\u{201C} auf." }
                     ?? "\u{201E}\(name)\u{201C} ist nicht verbunden.")
                    .font(.ui(12))
                    .fixedSize(horizontal: false, vertical: true)
            case .newerDefault(let name):
                HStack(alignment: .firstTextBaseline) {
                    Text("Diktate nehmen gerade mit \u{201E}\(name)\u{201C} auf, das du nach der Wahl angeschlossen hast.")
                        .font(.ui(12))
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    if let chosen = devices.first(where: { $0.id == selection }) {
                        Button("Bei \u{201E}\(chosen.name)\u{201C} bleiben") {
                            MicrophoneSelection.choose(selection)
                            refresh()
                        }
                        .controlSize(.small)
                    }
                }
            }
        }
        .onChange(of: selection) { _, newValue in
            // Following the chosen microphone to another USB port is no new choice.
            guard newValue != MicrophoneSelection.preferredUID else { return }
            MicrophoneSelection.choose(newValue)
            refresh()
        }
        .onAppear {
            refresh()
            observer = MicrophoneSelection.Observer { refresh() }
        }
        .onDisappear { observer = nil }
        // The settings window is only hidden when closed, so reopening it fires no onAppear;
        // a choice or port change made meanwhile shows up here.
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in
            refresh()
        }
    }

    private func refresh() {
        devices = MicrophoneSelection.inputDevices()
        status = MicrophoneSelection.status
        let current = MicrophoneSelection.preferredUID
        if selection != current { selection = current }
    }
}
