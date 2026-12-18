import SwiftUI
import Observation
import AppKit
import ApplicationServices
import OSLog

private let permissionLogger = Logger(subsystem: "app.blitztext.mac", category: "Permission")

/// The two ways into the meeting page: "Starten" on the main page and "Meetings" in its header.
enum MeetingEntry {
    case start
    case archive
}

enum PopoverPage: Equatable {
    case main
    case onboarding
    case workflow
    case history
    case audioFile
    case meeting
    case whatsNew
    /// The modes the main page leaves out ("Weitere Modi").
    case moreModes
}

@Observable
@MainActor
final class AppState {
    private static let pasteRetryInitialAttempts = 22
    var activeWorkflow: (any Workflow)? {
        didSet {
            if oldValue !== activeWorkflow { onActiveWorkflowChange?() }
        }
    }
    @ObservationIgnored var onActiveWorkflowChange: (() -> Void)?
    var page: PopoverPage = .main
    /// The area the settings window shows.
    var settingsPane: SettingsPane = .general
    /// What the meeting page shows while no meeting runs: the start or the earlier meetings.
    var meetingEntry: MeetingEntry = .archive
    var isPopoverShown = false
    /// How tall the menu window may be below the menu bar icon, set before each opening.
    var popoverHeightLimit: CGFloat = PopoverHeightLimit.onMainScreen
    var menuBarStatus: MenuBarStatus = .idle {
        didSet {
            guard oldValue != menuBarStatus else { return }
            publishMenuBarStatus()
            updateDictationKeyMonitor()
        }
    }

    /// While a meeting records, the resting menu bar icon shows that instead of idle.
    func publishMenuBarStatus() {
        onMenuBarStatusChange?(menuBarStatus == .idle && meeting.isRecording ? .meeting : menuBarStatus)
    }
    /// `AXIsProcessTrusted()`: gates pasting as before. Never false because of the 27.3 reading.
    var accessibilityPermissionGranted = false
    /// From 27.3 on also tells a grant for all apps from one for chosen apps only.
    var accessibilityGrant: AccessibilityGrant = .missing
    /// "Einfügen klappt bei mir" on a partial reading. Kept while the reading stays partial.
    var partialGrantDismissed = UserDefaults.standard.bool(forKey: AppState.partialGrantDismissedKey) {
        didSet {
            guard oldValue != partialGrantDismissed, !Self.isToolRun else { return }
            UserDefaults.standard.set(partialGrantDismissed, forKey: Self.partialGrantDismissedKey)
        }
    }
    static let partialGrantDismissedKey = "partialAccessibilityGrantDismissed"
    /// macOS 27.3 or later. A variable only so snapshots can draw the 27.3 texts.
    var hasProtectionOverride = AccessibilityPermissionService.hasProtectionOverride
    @ObservationIgnored private var loggedGrantLine: String?
    var accessibilityStatus: AccessibilityGrantStatus {
        AccessibilityGrantStatus(
            hasProtectionOverride: hasProtectionOverride,
            // The paste path updates only the trust flag; it wins when the two differ.
            grant: accessibilityPermissionGranted ? (accessibilityGrant == .missing ? .full : accessibilityGrant) : .missing,
            partialDismissed: partialGrantDismissed
        )
    }
    /// Assistant, menu and setup completion: trusted, and not a partial grant the user kept.
    var accessibilityReady: Bool { accessibilityStatus.isReady }
    var microphoneDenied = false
    /// No microphone or a very quiet one, checked when the menu opens.
    var microphoneIssue: MicrophoneCheck.Issue?
    var localModelDownloadProgress: Double?
    var localModelDownloadStatusText: String?
    var localModelDownloadErrorText: String?
    /// The speech model being removed in Settings > Modelle, and the last removal error.
    var removingLocalModelName: String?
    var localModelRemovalErrorText: String?
    var onMenuBarStatusChange: ((MenuBarStatus) -> Void)?
    /// Tells the status item whether to show the "new" dot.
    var onWhatsNewChange: ((Bool) -> Void)?
    private var whatsNewTask: Task<Void, Never>?
    private var activeLaunchSource: WorkflowLaunchSource = .manual
    private(set) var allowsReturnForActiveWorkflow = false
    @ObservationIgnored private lazy var returnAfterPaste = ReturnAfterPaste(
        keyMonitorIsActive: { [weak self] in self?.hotkeyService.isDictationKeyMonitorActive == true },
        onPendingChange: { [weak self] in self?.updateDictationKeyMonitor() }
    )
    private var activePasteTarget: PasteTarget?
    /// The field in focus when the recording ended; text goes there or, if the focus moved on
    /// while the dictation was processed, to the clipboard.
    /// With the text around the cursor then, to fit the dictation to (nil without fitting).
    private var targetField: Task<(spot: FocusedFieldReader.FocusSpot, field: FocusedField?)?, Never>?
    /// The last text an AI mode inserted, with what was said, for "Wortgenau statt KI-Text".
    private(set) var lastInsertion: LastInsertion?
    /// Shown on the main page after "Wortgenau statt KI-Text" could not replace in place.
    var lastInsertionNotice: String?
    /// Why the last automatic webhook delivery failed; shown in the webhook settings.
    var lastWebhookFailure: String?
    /// Dictations whose transcription failed; the menu offers them again (`UnfinishedRecordings`).
    var unfinishedRecordings: [UnfinishedRecordings.Item] = []
    private var lastPopoverPasteTarget: PasteTarget?
    /// The field the active dictation goes into, read when it started.
    private var activeField: FocusedField?
    private var fieldReadTask: Task<Void, Never>?
    private let audioMuter = SystemAudioMuter()
    private var menuBarStatusResetTask: Task<Void, Never>?
    private var workflowCleanupTask: Task<Void, Never>?

    // Persisted settings
    var appSettings: AppSettings {
        didSet {
            GermanVariant.current = appSettings.germanVariant
            let modesChanged = oldValue.customModes != appSettings.customModes
            if modesChanged {
                CustomModeCatalog.modes = appSettings.customModes
            }
            // Snapshot runs show sample modes: no writes, no shortcuts, no model loading.
            guard !Self.isToolRun else { return }
            saveSettings()
            // Typing a mode's name or instruction needs no speech model.
            if !modesChanged {
                prewarmLocalTranscriptionIfNeeded()
            }
            if oldValue.customHotkeys != appSettings.customHotkeys || modesChanged {
                hotkeyService.updateCustomHotkeys(appSettings.resolvedCustomHotkeys)
            }
            if oldValue.usesLocalFnShortcut != appSettings.usesLocalFnShortcut {
                hotkeyService.updateSwitchedOffFnShortcuts(appSettings.switchedOffFnShortcuts)
            }
            if oldValue.historyRetention != appSettings.historyRetention {
                history.updateRetention(appSettings.historyRetention)
            }
            if oldValue.showsRecordingIndicator != appSettings.showsRecordingIndicator {
                onRecordingIndicatorSettingChange?()
            }
        }
    }
    /// Lets the recording pill react at once when its setting changes.
    var onRecordingIndicatorSettingChange: (() -> Void)?
    var transcriptionSettings: TranscriptionSettings {
        didSet { saveSettings() }
    }
    var textImprovementSettings: TextImprovementSettings {
        didSet { saveSettings() }
    }
    var dampfAblassenSettings: DampfAblassenSettings {
        didSet { saveSettings() }
    }
    var emojiTextSettings: EmojiTextSettings {
        didSet { saveSettings() }
    }

    // Hotkeys
    let hotkeyService = HotkeyService()
    let appUpdateService = AppUpdateService()
    let history: TranscriptHistoryStore
    let audioFile = AudioFileController()
    @ObservationIgnored private(set) lazy var meeting = MeetingController(store: MeetingStore(persistent: !Self.isToolRun)) { [unowned self] in
        MeetingController.Settings(
            language: self.transcriptionSettings.language,
            postProcessor: self.postProcessor,
            summarizes: self.appSettings.summarizesMeetings
        )
    }

    // Computed
    /// Ready once a local speech model is installed; transcription always runs on this Mac.
    var isConfigured: Bool {
        !LocalTranscriptionService.installedModels().isEmpty
    }

    /// The provider connected with the user's own API key, nil for on-device only.
    var aiProvider: AIProviderConfig? = AIProviderStore.config {
        didSet { AIProviderStore.config = aiProvider }
    }
    /// Bumped when a key is saved or removed; the Keychain itself is not observable.
    var aiKeyRevision = 0

    var isAIProviderReady: Bool {
        _ = aiKeyRevision
        _ = aiProvider
        return AIProviderStore.isConfigured
    }

    /// Name of the provider that AI modes use right now, nil when everything stays on this Mac.
    var providerInUse: String? {
        _ = aiKeyRevision
        guard !TextRewriter.runsLocally(engine: appSettings.rewriteEngine), isAIProviderReady else { return nil }
        return aiProvider?.provider.displayName
    }

    /// Blitztext+, $%&! and :) can run: on this Mac (Apple Intelligence) or via the provider.
    var canRewrite: Bool {
        _ = aiKeyRevision
        _ = aiProvider
        return TextRewriter.canRewrite(engine: appSettings.rewriteEngine)
    }
    /// The setup assistant opens until it is finished or put off with "Später". Granting a
    /// permission closes the popover, so showing it once is not enough.
    var shouldShowOnboarding: Bool {
        (!appSettings.hasSeenOnboarding || keepsSetupAssistantOpen) && !isSetupComplete
    }

    /// Microphone, Accessibility and the selected speech model: what dictation needs.
    var isSetupComplete: Bool {
        selectedLocalModelIsInstalled && accessibilityReady && MicrophonePermission.isAuthorized
    }

    /// Opened again from the "Einrichtung starten" card: it comes back like on the first
    /// run until it is done or closed.
    var keepsSetupAssistantOpen = false
    /// "Bedienungshilfen öffnen" was pressed; the assistant then offers the reset for a stale
    /// grant. Kept here because the assistant's view goes when System Settings closes the popover.
    var hasRequestedAccessibility = false


    var currentPhase: WorkflowPhase {
        activeWorkflow?.phase ?? .idle
    }

    /// Snapshot runs and meeting checks (debug tools): no keychain, no model loading, no
    /// settings changes.
    static var isToolRun: Bool {
        #if DEBUG
        UserDefaults.standard.string(forKey: "BlitztextSnapshotDir") != nil
            || UserDefaults.standard.string(forKey: "BlitztextMeetingCheck") != nil
        #else
        false
        #endif
    }

    /// The UI language (`UIText`), kept in the app's own defaults: settings.json is rewritten
    /// without unknown keys by older versions.
    static let uiLanguagePreference = UILanguagePreference(
        shared: .standard,
        app: .standard,
        bundleIdentifier: Bundle.main.bundleIdentifier ?? "app.blitztext.mac"
    )

    init() {
        UIText.offered = [.german, .english]
        // Before anything can start a model download: no Hugging Face token of the user's.
        HuggingFaceAccess.prepare()
        let loadedAppSettings = Self.loadAppSettings()
        self.appSettings = loadedAppSettings
        GermanVariant.current = loadedAppSettings.germanVariant
        self.transcriptionSettings = Self.loadTranscriptionSettings()
        self.textImprovementSettings = Self.loadTextImprovementSettings()
        self.dampfAblassenSettings = Self.loadDampfAblassenSettings()
        self.emojiTextSettings = Self.loadEmojiTextSettings()
        self.history = TranscriptHistoryStore(retention: loadedAppSettings.historyRetention, persistent: !Self.isToolRun)
        CustomModeCatalog.modes = loadedAppSettings.customModes
        if Self.isToolRun {
            #if DEBUG
            // Snapshots in another UI language: `-BlitztextUILanguage en`. Nothing is stored.
            UIText.language = UserDefaults.standard.string(forKey: "BlitztextUILanguage").flatMap(UILanguage.init(rawValue:)) ?? .german
            #endif
            return
        }
        // Before anything shows or seeds texts. Macs set up before the assistant existed count
        // as set up, like in `migrateToSetupAssistant`.
        Self.uiLanguagePreference.applyAtLaunch(
            isExistingInstall: appSettings.hasSeenOnboarding || (!appSettings.hasMigratedToSetupAssistant && isConfigured)
        )
        seedCustomModesIfNeeded()
        removeCustomModeOrphans()
        meeting.onPhaseChange = { [unowned self] in self.publishMenuBarStatus() }
        meeting.onEvaluationEnd = { [unowned self] result in
            // With the menu open the result is on screen already.
            guard !self.isPopoverShown else { return }
            switch result {
            case .success(let record): MeetingNotifier.finished(record)
            case .failure(let failure): MeetingNotifier.failed(failure.message)
            }
        }
        hotkeyService.updateCustomHotkeys(appSettings.resolvedCustomHotkeys)
        hotkeyService.updateSwitchedOffFnShortcuts(appSettings.switchedOffFnShortcuts)
        refreshAccessibilityPermission()
        migrateToSetupAssistant()
        KeychainService.removeLegacyServerCredentials()
        AudioRecorder.removeLeftoverRecordings()
        refreshUnfinishedRecordings()
        NotificationCenter.default.addObserver(forName: UnfinishedRecordings.didChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshUnfinishedRecordings() }
        }
        retireWhisperSmall()
        replaceWhisperOnIntel()
        replaceWithdrawnSpeechModels()
        prewarmLocalTranscriptionIfNeeded()
        upgradeParakeetIfNeeded()
        upgradeCohereNanoIfNeeded()
    }

    // MARK: - Webhook

    /// Sends a finished text to the webhook when the person switched it on for this source.
    /// Meetings never go out; delivery runs in the background and never blocks insertion.
    func sendToWebhook(_ text: String, source: WebhookSource, mode: WorkflowType, title: String? = nil) {
        guard !Self.isToolRun, appSettings.webhook.sendsAutomatically(source) else { return }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let payload = WebhookPayload(
            id: UUID(),
            source: source,
            mode: mode,
            modeName: displayName(for: mode),
            createdAt: Date(),
            text: trimmed,
            title: title,
            appVersion: WebhookService.appVersion
        )
        Task { @MainActor [weak self] in
            do {
                try await WebhookService.send(payload)
                self?.lastWebhookFailure = nil
            } catch {
                self?.lastWebhookFailure = error.localizedDescription
            }
        }
    }

    // MARK: - Custom Display Names

    func displayName(for type: WorkflowType) -> String {
        switch type {
        case .textImprover:
            let name = textImprovementSettings.customName.trimmingCharacters(in: .whitespaces)
            return name.isEmpty ? type.displayName : name
        case .dampfAblassen:
            let name = dampfAblassenSettings.customName.trimmingCharacters(in: .whitespaces)
            return name.isEmpty ? type.displayName : name
        case .emojiText:
            let name = emojiTextSettings.customName.trimmingCharacters(in: .whitespaces)
            return name.isEmpty ? type.displayName : name
        case .custom(let id):
            // Read through the observed settings so renames show up at once.
            return WorkflowType.customName(appSettings.customMode(id: id))
        case .tapTalk, .localTapTalk:
            return type.displayName
        }
    }

    func workflowSubtitle(for type: WorkflowType) -> String {
        switch type {
        case .tapTalk, .localTapTalk:
            let modelName = selectedLocalModelName
            return LocalTranscriptionService.isModelInstalled(modelName)
                ? L("Lokal: \(LocalTranscriptionModel.displayName(for: modelName)).")
                : L("Spracherkennung noch nicht geladen.")
        case .textImprover, .dampfAblassen, .emojiText:
            guard canRewrite else {
                return L("Braucht Apple Intelligence oder einen API-Key.")
            }
            return type.subtitle
        case .custom(let id):
            guard let mode = appSettings.customMode(id: id) else { return L("Diesen Modus gibt es nicht mehr.") }
            guard mode.hasInstruction else { return L("Ohne Anweisung: wortgenau.") }
            guard canRewrite else {
                return L("Braucht Apple Intelligence oder einen API-Key.")
            }
            return type.subtitle
        }
    }

    // MARK: - Own Modes

    /// Built-in modes followed by the user's own modes, for the menu, shortcuts and pickers.
    var menuModes: [WorkflowType] {
        WorkflowType.builtInMenuCases + appSettings.customModes.map { .custom($0.id) }
    }

    /// How often each mode ran on this Mac (`ModeUsage`).
    @ObservationIgnored private var modeUsage = AppState.isToolRun ? ModeUsage() : ModeUsage.load()
    /// The counts as of the last opening of the menu: rows never move while it is open.
    var menuModeUsage = ModeUsage()

    /// The modes on the main page (the most used) and those behind "Weitere Modi".
    var mainPageModes: (main: [WorkflowType], more: [WorkflowType]) {
        menuModeUsage.split(menuModes)
    }

    #if DEBUG
    /// Snapshots set the counts without touching the stored ones.
    func previewModeUsage(_ usage: ModeUsage) {
        menuModeUsage = usage
    }
    #endif

    private func recordModeUse(_ type: WorkflowType) {
        modeUsage.record(type, existing: menuModes)
        guard !Self.isToolRun else { return }
        modeUsage.save()
    }

    /// False for an own mode that was deleted.
    func modeExists(_ type: WorkflowType) -> Bool {
        guard let id = type.customModeID else { return true }
        return appSettings.customMode(id: id) != nil
    }

    /// True when the mode rewrites the transcript with a language model (as on iOS: an own
    /// mode without an instruction stays word for word).
    func needsLanguageModel(_ type: WorkflowType) -> Bool {
        switch type {
        case .tapTalk, .localTapTalk: return false
        case .textImprover, .dampfAblassen, .emojiText: return true
        case .custom(let id): return appSettings.customMode(id: id)?.hasInstruction ?? false
        }
    }

    @discardableResult
    func addCustomMode(_ mode: CustomMode) -> WorkflowType {
        appSettings.customModes.append(mode)
        return .custom(mode.id)
    }

    func updateCustomMode(_ mode: CustomMode) {
        guard let index = appSettings.customModes.firstIndex(where: { $0.id == mode.id }),
              appSettings.customModes[index] != mode else { return }
        appSettings.customModes[index] = mode
    }

    /// Takes the mode's shortcut along; its app and website rules go back to Blitztext.
    func deleteCustomMode(id: String) {
        appSettings.deleteCustomMode(id: id)
    }

    /// E-Mail and Stichpunkte once, so the most common formats are there from the start (as on
    /// iOS). Modes deleted later stay deleted.
    /// A language picked in the setup assistant: the templates seeded in the language the app
    /// started with follow it, unless they were changed.
    func relocalizeSeededModes(from old: UILanguage, to new: UILanguage) {
        let modes = CustomModeTemplate.relocalized(appSettings.customModes, from: old, to: new)
        guard modes != appSettings.customModes else { return }
        var settings = appSettings
        settings.customModes = modes
        appSettings = settings
    }

    private func seedCustomModesIfNeeded() {
        guard !appSettings.hasSeededCustomModes else { return }
        var settings = appSettings
        settings.hasSeededCustomModes = true
        settings.customModes += CustomModeTemplate.defaultSeeds.map { $0.makeMode() }
        appSettings = settings
    }

    /// Shortcuts and rules left behind by own modes that no longer exist go away at launch.
    private func removeCustomModeOrphans() {
        var settings = appSettings
        settings.removeCustomModeOrphans()
        guard settings.customHotkeys != appSettings.customHotkeys
            || settings.pressReturnAfterInsert != appSettings.pressReturnAfterInsert
            || settings.appModeRules != appSettings.appModeRules
            || settings.websiteModeRules != appSettings.websiteModeRules else { return }
        appSettings = settings
    }

    /// Badge label: the custom shortcut when set, otherwise the built-in fn shortcut. Empty for
    /// an own mode without a shortcut.
    func hotkeyLabel(for type: WorkflowType) -> String {
        if let combo = appSettings.customHotkey(for: type) { return combo.displayLabel }
        if appSettings.switchedOffFnShortcuts.contains(type) { return L("kein K\u{00FC}rzel") }
        return type.hotkeyLabel
    }

    func setCustomHotkey(_ combo: KeyCombo?, for type: WorkflowType) {
        if let combo {
            // One shortcut can only trigger one workflow.
            for (rawValue, existing) in appSettings.customHotkeys where existing.keyCode == combo.keyCode
                && existing.modifiers == combo.modifiers && rawValue != type.rawValue {
                appSettings.customHotkeys.removeValue(forKey: rawValue)
            }
            appSettings.customHotkeys[type.rawValue] = combo
        } else {
            appSettings.customHotkeys.removeValue(forKey: type.rawValue)
        }
    }

    var postProcessor: TranscriptPostProcessor {
        TranscriptPostProcessor(
            customTerms: textImprovementSettings.customTerms,
            replacements: textImprovementSettings.replacements,
            correctCustomTerms: appSettings.correctCustomTermsEnabled,
            removeFillerWords: appSettings.removeFillerWordsEnabled,
            language: transcriptionSettings.language,
            isDictionaryWord: DictionaryWordChecker.isKnownWord,
            swissSpelling: appSettings.germanVariant.isSwiss()
        )
    }

    var resolvedLocalModelName: String {
        LocalTranscriptionService.resolvedModelName(appSettings.selectedLocalTranscriptionModelName)
    }

    var selectedLocalModelDisplayName: String {
        LocalTranscriptionModel.displayName(for: selectedLocalModelName)
    }

    var selectedLocalModelName: String {
        let name = LocalTranscriptionService.normalizedModelName(appSettings.selectedLocalTranscriptionModelName)
        // Both turbo builds are one entry in the list; resolve to the build this Mac uses.
        guard LocalTranscriptionService.turboModelNames.contains(name) else { return name }
        return LocalTranscriptionService.turboModelName(selected: name)
    }

    var selectedLocalModelIsInstalled: Bool {
        LocalTranscriptionService.isModelInstalled(selectedLocalModelName)
    }

    var isDownloadingLocalModel: Bool {
        localModelDownloadProgress != nil
    }

    var localModelDownloadButtonTitle: String {
        selectedLocalModelIsInstalled
            ? L("\(LocalTranscriptionModel.displayName(for: selectedLocalModelName)) ist installiert")
            : "\(LocalTranscriptionModel.displayName(for: selectedLocalModelName)) installieren"
    }

    // MARK: - Settings

    /// The settings live in a window of their own: they outgrew the popover. The popover
    /// closes, since a transient popover loses the focus to the window anyway.
    /// - Parameter pane: The area to show; nil keeps the one shown last.
    func openSettings(_ pane: SettingsPane? = nil) {
        if let pane { settingsPane = pane }
        NotificationCenter.default.post(name: .openSettings, object: nil)
    }

    // MARK: - Workflow Management

    func startWorkflow(
        _ type: WorkflowType,
        source: WorkflowLaunchSource = .manual,
        shortcut: WorkflowType? = nil
    ) {
        guard isWorkflowAvailable(type) else {
            if source == .manual {
                openSettings(.models)
            }
            return
        }

        recordModeUse(type)
        // A replaced dictation ends without a result; its late phases are ignored.
        cancelPendingReturn()
        // An app or website rule can change the writing mode of the ordinary hotkey.
        // Submission belongs to an explicitly selected mode.
        allowsReturnForActiveWorkflow = (shortcut == nil || shortcut == type) && appSettings.pressesReturn(for: type)
        if allowsReturnForActiveWorkflow || (shortcut != nil && shortcut != type) {
            let selected = (shortcut ?? type).isBuiltIn ? (shortcut ?? type).rawValue : "custom"
            let writingMode = type.isBuiltIn ? type.rawValue : "custom"
            returnLogger.notice("Return requested: \(self.allowsReturnForActiveWorkflow, privacy: .public), selected mode: \(selected, privacy: .public), writing mode: \(writingMode, privacy: .public)")
        }
        activeWorkflow?.reset()
        menuBarStatusResetTask?.cancel()
        workflowCleanupTask?.cancel()
        activeLaunchSource = source
        activePasteTarget = capturePasteTarget(for: source)
        targetField = nil
        // A new dictation makes the offer for the previous one stale.
        lastInsertion = nil
        readActiveField()

        switch type {
        case .tapTalk:
            let workflow = TranscriptionWorkflow(
                language: transcriptionSettings.language,
                localModelName: selectedLocalModelName,
                postProcessor: postProcessor
            )
            configureWorkflowHandlers(workflow)
            activeWorkflow = workflow
            workflow.start()

        case .localTapTalk:
            let workflow = TranscriptionWorkflow(
                type: .localTapTalk,
                language: transcriptionSettings.language,
                localModelName: selectedLocalModelName,
                postProcessor: postProcessor
            )
            configureWorkflowHandlers(workflow)
            activeWorkflow = workflow
            workflow.start()

        case .textImprover:
            let workflow = TextImprovementWorkflow(
                settings: textImprovementSettings,
                language: transcriptionSettings.language,
                localModelName: selectedLocalModelName,
                rewriteEngine: appSettings.rewriteEngine,
                postProcessor: postProcessor,
                fieldContext: fieldContextForAI
            )
            configureWorkflowHandlers(workflow)
            activeWorkflow = workflow
            workflow.start()

        case .dampfAblassen:
            let workflow = DampfAblassenWorkflow(
                settings: dampfAblassenSettings,
                language: transcriptionSettings.language,
                localModelName: selectedLocalModelName,
                rewriteEngine: appSettings.rewriteEngine,
                postProcessor: postProcessor,
                fieldContext: fieldContextForAI
            )
            configureWorkflowHandlers(workflow)
            activeWorkflow = workflow
            workflow.start()

        case .emojiText:
            let workflow = EmojiTextWorkflow(
                settings: emojiTextSettings,
                language: transcriptionSettings.language,
                localModelName: selectedLocalModelName,
                rewriteEngine: appSettings.rewriteEngine,
                postProcessor: postProcessor,
                fieldContext: fieldContextForAI
            )
            configureWorkflowHandlers(workflow)
            activeWorkflow = workflow
            workflow.start()

        case .custom(let id):
            guard let mode = appSettings.customMode(id: id) else { return }
            let workflow = CustomModeWorkflow(
                mode: mode,
                protectedTerms: textImprovementSettings.protectedTerms,
                language: transcriptionSettings.language,
                localModelName: selectedLocalModelName,
                rewriteEngine: appSettings.rewriteEngine,
                postProcessor: postProcessor,
                fieldContext: fieldContextForAI
            )
            configureWorkflowHandlers(workflow)
            activeWorkflow = workflow
            workflow.start()
        }

        // An online meeting records the Mac's sound; muting it would cut the call out.
        if appSettings.muteOutputWhileRecording, activeWorkflow?.isRecording == true, !meeting.isRecordingSystemAudio {
            audioMuter.mute()
        }
        page = source.presentsWorkflowPage ? .workflow : .main
    }

    /// The mode a shortcut starts in the frontmost app. Only the Blitztext shortcut
    /// follows "Modus je App"; the other shortcuts stay explicit. A website rule wins over
    /// the rule for its browser. A rule whose AI mode cannot run falls back to plain dictation.
    func modeForShortcut(_ type: WorkflowType, frontmostApp: NSRunningApplication?) -> WorkflowType {
        guard type == .tapTalk, let app = frontmostApp else { return type }

        if !appSettings.websiteModeRules.isEmpty,
           FocusedFieldReader.isBrowser(app.bundleIdentifier),
           let host = FocusedFieldReader.webHost(pid: app.processIdentifier, bundleID: app.bundleIdentifier),
           let rule = appSettings.websiteModeRules
               .filter({ WebsiteHost.matches(host, rule: $0.host) })
               .max(by: { $0.host.count < $1.host.count }),
           isWorkflowAvailable(rule.mode) {
            return rule.mode
        }

        if let rule = appSettings.appModeRules.first(where: { $0.bundleID == app.bundleIdentifier }),
           isWorkflowAvailable(rule.mode) {
            return rule.mode
        }
        return type
    }

    func isWorkflowAvailable(_ type: WorkflowType) -> Bool {
        switch type {
        case .tapTalk, .localTapTalk:
            return selectedLocalModelIsInstalled
        case .textImprover, .dampfAblassen, .emojiText:
            return selectedLocalModelIsInstalled && canRewrite
        case .custom:
            // Like the built-in AI modes; a deleted mode cannot run.
            return modeExists(type) && selectedLocalModelIsInstalled && (!needsLanguageModel(type) || canRewrite)
        }
    }

    /// Every way of ending a recording comes here (shortcut, Escape, pill, menu). A click
    /// that arrives just after the recording ended changes nothing; Escape cancels a
    /// running transcription through `resetCurrentWorkflow()`.
    func stopCurrentWorkflow() {
        guard let workflow = activeWorkflow, workflow.isRecording else { return }
        noteTargetField()
        workflow.stop()
    }

    /// The text goes into the field that has the focus when the recording ends, so clicking
    /// into the right field while still talking is fine; only a move during the processing
    /// sends the text to the clipboard.
    private func noteTargetField() {
        guard let target = activePasteTarget else {
            targetField = nil
            return
        }
        let pid = target.processIdentifier
        let bundleID = target.bundleIdentifier
        // The text is read again here: the previous dictation or typing may have landed
        // while the user talked, which the read at the start missed.
        let readsText = appSettings.fitToSurroundingText
        targetField = Task.detached(priority: .userInitiated) {
            FocusedFieldReader.target(pid: pid, bundleID: bundleID, readsText: readsText)
        }
    }

    /// Gives the Mac its sound back, e.g. when Blitztext quits during a recording.
    func restoreAudioOutput() {
        audioMuter.restoreIfNeeded()
    }

    func resetCurrentWorkflow() {
        cancelPendingReturn()
        activeWorkflow?.reset()
        audioMuter.restoreIfNeeded()
        activeWorkflow = nil
        activePasteTarget = nil
        activeLaunchSource = .manual
        menuBarStatusResetTask?.cancel()
        workflowCleanupTask?.cancel()
        menuBarStatus = .idle
        page = .main
    }

    func cancelPendingReturn() {
        allowsReturnForActiveWorkflow = false
        returnAfterPaste.cancel()
        updateDictationKeyMonitor()
    }

    var handlesEscapeInPopover: Bool {
        switch activeWorkflow?.phase {
        case .running: true
        case .done: allowsReturnForActiveWorkflow
        default: false
        }
    }

    private func updateDictationKeyMonitor() {
        switch menuBarStatus {
        case .recording, .processing: hotkeyService.setDictationActive(true)
        case .success: hotkeyService.setDictationActive(allowsReturnForActiveWorkflow || returnAfterPaste.isPending)
        default: hotkeyService.setDictationActive(returnAfterPaste.isPending)
        }
    }

    func installSelectedLocalModel() {
        guard !isDownloadingLocalModel else { return }

        let modelName = selectedLocalModelName
        localModelDownloadProgress = 0
        localModelDownloadStatusText = L("Download startet...")
        localModelDownloadErrorText = nil

        Task {
            do {
                _ = try await LocalTranscriptionService.shared.downloadAndInstall(
                    modelName: modelName
                ) { [weak self] progress in
                    Task { @MainActor [weak self] in
                        guard let self else { return }
                        let clampedProgress = min(max(progress, 0), 1)
                        self.localModelDownloadProgress = clampedProgress
                        self.localModelDownloadStatusText = L("Download \(Int(clampedProgress * 100)) %")
                    }
                }

                appSettings.selectedLocalTranscriptionModelName = LocalTranscriptionService.normalizedModelName(modelName)
                localModelDownloadProgress = nil
                localModelDownloadStatusText = L("\(LocalTranscriptionModel.displayName(for: modelName)) ist installiert.")
                localModelDownloadErrorText = nil

                try? await LocalTranscriptionService.shared.prepare(modelName: modelName)
            } catch {
                localModelDownloadProgress = nil
                localModelDownloadStatusText = nil
                localModelDownloadErrorText = error.localizedDescription
            }
        }
    }

    // MARK: - Removing a speech model

    /// A dictation is recording or being processed, or an audio file is being transcribed.
    var isTranscribingWithLocalModel: Bool {
        if case .running = activeWorkflow?.phase { return true }
        return audioFile.isWorking
    }

    /// Why `modelName` cannot be removed right now (Settings > Modelle), nil when it can.
    func removalBlock(for modelName: String) -> SpeechModelRemoval.Block? {
        SpeechModelRemoval.block(
            removing: LocalTranscriptionService.normalizedModelName(modelName),
            parakeetModelName: ParakeetTranscriber.modelName,
            in: SpeechModelRemoval.Situation(
                parakeetInstalled: ParakeetTranscriber.isInstalled,
                isDownloading: isDownloadingLocalModel,
                isTranscribing: isTranscribingWithLocalModel,
                isRemoving: removingLocalModelName != nil
            )
        )
    }

    /// True when removing `modelName` takes the model dictation uses now.
    func isSelectedLocalModel(_ modelName: String) -> Bool {
        LocalTranscriptionService.normalizedModelName(modelName) == selectedLocalModelName
    }

    /// Removes a downloaded Whisper or Cohere model, as on the iPhone. When it is the model in
    /// use, dictation moves to Parakeet first, so a dictation started meanwhile never reaches
    /// a model that is going. Parakeet itself stays.
    func removeLocalModel(_ modelName: String) {
        let name = LocalTranscriptionService.normalizedModelName(modelName)
        guard removalBlock(for: name) == nil else { return }
        let switches = isSelectedLocalModel(name)
        if switches {
            appSettings.selectedLocalTranscriptionModelName = SpeechModelRemoval.selection(
                afterRemoving: name,
                selected: selectedLocalModelName,
                parakeetModelName: ParakeetTranscriber.modelName
            )
        }
        removingLocalModelName = name
        localModelRemovalErrorText = nil
        localModelDownloadStatusText = nil
        Task {
            do {
                try await LocalTranscriptionService.shared.removeModel(named: name)
            } catch {
                localModelRemovalErrorText = error.localizedDescription
            }
            removingLocalModelName = nil
            if switches {
                prewarmLocalTranscriptionIfNeeded()
            }
        }
    }

    func copyToClipboard(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    // MARK: - Auto-Paste

    /// Restores focus when needed, then pastes via Cmd+V.
    /// With `restoreClipboardAfterPaste` the previous clipboard comes back once the target app
    /// has read the text. Otherwise, or when pasting is impossible, the text stays on the clipboard.
    /// - Parameter onGaveUp: Called when the target app never came to the front and the text
    ///   only went to the clipboard.
    /// - Parameter workflow: The dictation the text comes from; the current one if nil.
    /// - Parameter onNotRead: Called after the notice when nothing read the pasted text in time
    ///   (`ClipboardPasteService`); the text stayed on the clipboard, not in the field.
    private func pasteAtCursor(
        _ text: String,
        target: PasteTarget? = nil,
        from workflow: (any Workflow)? = nil,
        returnMode: WorkflowType? = nil,
        onGaveUp: (() -> Void)? = nil,
        onNotRead: (() -> Void)? = nil
    ) {
        if isPopoverShown {
            NotificationCenter.default.post(name: .dismissPopover, object: nil)
        }

        // Read first, so the trust flag below stays the one this paste decided on.
        if hasProtectionOverride { updateAccessibilityGrant() }
        let trusted = AccessibilityPermissionService.isTrusted(promptIfNeeded: true)
        accessibilityPermissionGranted = trusted
        guard trusted else {
            if returnMode != nil { returnLogger.notice("Return skipped: Accessibility permission unavailable") }
            copyToClipboard(text)
            let message = AccessibilityGrantTexts.missingPasteMessage(hasProtectionOverride: hasProtectionOverride)
            menuBarStatus = .error(activeWorkflow?.type, message)
            scheduleMenuBarStatusReset(after: RecordingIndicatorNotice.errorSeconds(for: message))
            return
        }

        // 27.3 with a grant for chosen apps only: Cmd+V is still sent (in case the reading is
        // wrong), but a read no longer counts as a paste that landed. The text stays on the
        // clipboard, also after "Einfügen klappt bei mir"; without that the notice names the cause.
        let clipboard = accessibilityStatus.pasteClipboard
        if accessibilityGrant == .partial {
            permissionLogger.notice(
                "Pasting while the grant reads partial (dismissed=\(self.partialGrantDismissed, privacy: .public), keepsOnClipboard=\(clipboard.keepsTranscript, privacy: .public), warns=\(clipboard.reportsNotInsertedAtOnce, privacy: .public))"
            )
        }

        let pasting = workflow ?? activeWorkflow
        let type = pasting?.type
        let returnModeIfCurrent = returnMode.map { mode in
            { [weak self, weak pasting] () -> WorkflowType? in
                guard let self, let pasting, self.activeWorkflow === pasting,
                      self.allowsReturnForActiveWorkflow else {
                    returnLogger.notice("Return skipped: dictation cancelled or replaced")
                    return nil
                }
                return mode
            }
        }
        attemptPasteTrusted(
            text: text,
            target: target,
            returnModeIfCurrent: returnModeIfCurrent,
            attemptsRemaining: Self.pasteRetryInitialAttempts,
            clipboard: clipboard,
            onGaveUp: onGaveUp,
            onNotRead: { [weak self, weak pasting] in
                self?.showNotInserted(type, from: pasting)
                onNotRead?()
            }
        )
    }

    static var notInsertedMessage: String { AccessibilityGrantTexts.notInsertedMessage }

    /// Nothing read a paste in time, so the text is on the clipboard instead of in the field.
    /// Shown like an error, long enough to read. A newer dictation keeps its own status, and
    /// an error already on screen stays.
    private func showNotInserted(_ type: WorkflowType?, from workflow: (any Workflow)?) {
        if let activeWorkflow {
            guard activeWorkflow === workflow else { return }
            if case .running = activeWorkflow.phase { return }
        }
        if case .error = menuBarStatus { return }
        if hasProtectionOverride {
            updateAccessibilityGrant()
            permissionLogger.notice("Paste not read; grant reads \(String(describing: self.accessibilityGrant), privacy: .public)")
        }
        let message = AccessibilityGrantTexts.notInsertedMessage(accessibilityStatus)
        menuBarStatus = .error(type, message)
        scheduleMenuBarStatusReset(after: RecordingIndicatorNotice.errorSeconds(for: message))
    }

    // MARK: - History

    func pasteFromHistory(_ entry: TranscriptHistoryEntry) {
        pasteAtCursor(entry.text, target: lastPopoverPasteTarget)
    }

    /// "Lauter stellen" on the quiet-microphone notice. Without a volume Blitztext may set, the
    /// Sound settings open instead.
    func raiseMicrophoneVolume() {
        if !MicrophoneCheck.raiseInputVolume() {
            MicrophoneCheck.openSoundSettings()
        }
        microphoneIssue = MicrophoneCheck.issue
    }

    func prepareForPopoverPresentation() {
        lastPopoverPasteTarget = captureCurrentFrontmostApp()
        menuModeUsage = modeUsage
        // From 27.3 on the grant can change between full and chosen apps while Blitztext
        // runs; the menu shows the current state. Below 27.3 unchanged.
        if hasProtectionOverride { updateAccessibilityGrant() }
        microphoneDenied = MicrophonePermission.isDenied
        microphoneIssue = MicrophoneCheck.issue
        noteSetupProgress()
        history.prune()
        // A running file transcription or meeting comes before the assistant.
        let hasWorkInProgress = audioFile.isWorking || meeting.isRecording || meeting.isProcessing
        if let activeWorkflow, activeWorkflow.phase.isActive {
            page = .workflow
        } else if shouldShowOnboarding, !hasWorkInProgress {
            page = .onboarding
        } else if hasUnseenWhatsNew {
            page = .whatsNew
        } else if page == .workflow {
            page = .main
        } else if page == .onboarding {
            page = .main
        }
    }

    /// The meeting pill was clicked: the menu opens on the running meeting.
    func openMeeting() {
        NotificationCenter.default.post(name: .showPopover, object: nil)
        if activeWorkflow?.phase.isActive != true {
            meetingEntry = .start
            page = .meeting
        }
    }

    /// "Los geht's" or "Später": the assistant does not open by itself again.
    func finishSetupAssistant() {
        markOnboardingSeen()
        keepsSetupAssistantOpen = false
        page = .main
    }

    /// From the "Einrichtung starten" card on the main page.
    func openSetupAssistant() {
        keepsSetupAssistantOpen = true
        page = .onboarding
    }

    /// A finished setup counts as seen however it was reached, so "What's new" works and the
    /// assistant does not return if a permission is withdrawn later.
    func noteSetupProgress() {
        guard isSetupComplete else { return }
        markOnboardingSeen()
        keepsSetupAssistantOpen = false
    }

    /// Macs set up before the assistant existed (a model is already there) never get it as a
    /// new install; their "What's new" stays as it is.
    private func migrateToSetupAssistant() {
        guard !appSettings.hasMigratedToSetupAssistant else { return }
        appSettings.hasMigratedToSetupAssistant = true
        if isConfigured, !appSettings.hasSeenOnboarding {
            appSettings.hasSeenOnboarding = true
        }
    }

    func markOnboardingSeen() {
        guard !appSettings.hasSeenOnboarding else { return }
        appSettings.hasSeenOnboarding = true
        // The language the assistant showed stays, even if the Mac's language changes later.
        if !Self.isToolRun { Self.uiLanguagePreference.confirm() }
        // New installs get the onboarding, not the release note on top.
        markWhatsNewSeen()
    }

    // MARK: - What's new

    var hasUnseenWhatsNew: Bool {
        appSettings.hasSeenOnboarding && appSettings.lastSeenWhatsNewVersion != WhatsNew.version
    }

    func markWhatsNewSeen() {
        whatsNewTask?.cancel()
        guard appSettings.lastSeenWhatsNewVersion != WhatsNew.version else { return }
        appSettings.lastSeenWhatsNewVersion = WhatsNew.version
        onWhatsNewChange?(false)
    }

    func showWhatsNewAgain() {
        page = .whatsNew
    }

    /// People who only dictate via shortcut never open the popover. Show the note once,
    /// after the first dictation has been pasted, unless the next one already started.
    private func scheduleWhatsNewAfterDictation() {
        guard hasUnseenWhatsNew, activeLaunchSource == .hotkeyBackground, whatsNewTask == nil else { return }
        whatsNewTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2.5))
            guard let self, !Task.isCancelled else { return }
            self.whatsNewTask = nil
            guard self.hasUnseenWhatsNew, !self.isPopoverShown, !(self.activeWorkflow?.phase.isActive ?? false) else { return }
            NotificationCenter.default.post(name: .showWhatsNew, object: nil)
        }
    }

    // MARK: - Settings Persistence

    private static let settingsURL: URL = {
        try? AppSupportPaths.ensureAppSupportDirectoryExists()
        return AppSupportPaths.settingsURL
    }()

    private func saveSettings() {
        // Debug tool runs never write the settings the installed Blitztext uses.
        guard !Self.isToolRun else { return }
        let container = SettingsContainer(
            app: appSettings,
            transcription: transcriptionSettings,
            textImprovement: textImprovementSettings,
            dampfAblassen: dampfAblassenSettings,
            emojiText: emojiTextSettings
        )
        if let data = try? JSONEncoder().encode(container) {
            // Atomic like the history: a crash mid-write must not leave a truncated file,
            // because a file that does not decode silently resets every setting.
            try? data.write(to: Self.settingsURL, options: .atomic)
        }
        if appSettings.hasSeededCustomModes {
            CustomModeFile.save(appSettings.customModes, to: AppSupportPaths.customModesURL)
        }
    }

    private static func loadAppSettings() -> AppSettings {
        var settings = loadContainer()?.app ?? AppSettings()
        // An older build may have rewritten settings.json without the own modes.
        if let modes = CustomModeFile.load(from: AppSupportPaths.customModesURL) {
            settings.customModes = modes
            settings.hasSeededCustomModes = true
        }
        return settings
    }

    private static func loadTranscriptionSettings() -> TranscriptionSettings {
        loadContainer()?.transcription ?? TranscriptionSettings()
    }

    private static func loadTextImprovementSettings() -> TextImprovementSettings {
        loadContainer()?.textImprovement ?? TextImprovementSettings()
    }

    private static func loadDampfAblassenSettings() -> DampfAblassenSettings {
        loadContainer()?.dampfAblassen ?? DampfAblassenSettings()
    }

    private static func loadEmojiTextSettings() -> EmojiTextSettings {
        loadContainer()?.emojiText ?? EmojiTextSettings()
    }

    private static func loadContainer() -> SettingsContainer? {
        guard let data = try? Data(contentsOf: settingsURL) else { return nil }
        if let container = try? JSONDecoder().decode(SettingsContainer.self, from: data) {
            return container
        }
        // Keep a file this build cannot read aside, the way MeetingStore does, so it can be
        // recovered instead of being overwritten with defaults.
        keepUnreadableSettingsAside()
        return nil
    }

    private static func keepUnreadableSettingsAside() {
        let stamp = Int(Date().timeIntervalSince1970)
        let aside = settingsURL.deletingLastPathComponent()
            .appendingPathComponent("settings.unreadable-\(stamp).json")
        try? FileManager.default.moveItem(at: settingsURL, to: aside)
    }

    func refreshAccessibilityPermission() {
        #if DEBUG
        if MacSnapshots.folder != nil { return }
        #endif
        updateAccessibilityGrant()
        microphoneDenied = MicrophonePermission.isDenied
    }

    /// Reads the grant without prompting and logs the signals when they change (at launch and
    /// after any change in System Settings). The log carries no dictated text.
    private func updateAccessibilityGrant() {
        let signals = AccessibilityPermissionService.currentSignals()
        accessibilityPermissionGranted = signals.processTrusted
        let grant = AccessibilityGrantCheck.classify(signals, hasProtectionOverride: hasProtectionOverride)
        accessibilityGrant = grant
        partialGrantDismissed = AccessibilityGrantCheck.keepsDismissal(partialGrantDismissed, for: grant)
        let line = AccessibilityGrantCheck.logLine(
            grant: grant,
            signals: signals,
            dismissed: partialGrantDismissed,
            system: ProcessInfo.processInfo.operatingSystemVersionString
        )
        guard line != loggedGrantLine else { return }
        loggedGrantLine = line
        permissionLogger.notice("\(line, privacy: .public)")
    }

    /// "Einfügen klappt bei mir": the partial reading is wrong for this Mac. Clears the
    /// warning, completes the setup step, and lets a read count as a landed paste again.
    func dismissPartialGrant() {
        guard accessibilityGrant == .partial else { return }
        partialGrantDismissed = true
        permissionLogger.notice("Partial grant warning dismissed by the user")
        noteSetupProgress()
    }

    func requestAccessibilityPermission() {
        hasRequestedAccessibility = true
        if hasProtectionOverride {
            // No Accessibility dialog from 27.3 on; this lists Blitztext in the new setting.
            AccessibilityPermissionService.requestProtectionOverride()
            updateAccessibilityGrant()
        } else {
            accessibilityPermissionGranted = AccessibilityPermissionService.requestPermissionPrompt()
        }
        AccessibilityPermissionService.openSystemSettings()

        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
            self?.refreshAccessibilityPermission()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.0) { [weak self] in
            self?.refreshAccessibilityPermission()
        }
    }

    /// Clears a stale grant, then asks again so Blitztext shows up fresh in System Settings.
    func resetAccessibilityPermission() async -> Bool {
        // From 27.3 on the views show the steps by hand instead; never reset there.
        guard !hasProtectionOverride else { return false }
        guard await AccessibilityPermissionService.resetPermission() else { return false }
        requestAccessibilityPermission()
        return true
    }

    /// Whisper Small left in 1.20. Once per Mac: a Whisper Small selection moves to Parakeet
    /// Ultra and the Whisper Small folder goes. Without Parakeet on disk, the download starts on
    /// a network without a data limit; otherwise the notice and the setup assistant offer it.
    private func retireWhisperSmall() {
        guard !appSettings.hasRetiredWhisperSmall else { return }
        var state = WhisperSmallRetirement.State(
            selectedModelName: appSettings.selectedLocalTranscriptionModelName,
            isDone: false,
            showsNotice: false
        )
        WhisperSmallRetirement.apply(
            to: &state,
            replacement: ParakeetTranscriber.modelName,
            modelsDirectory: AppSupportPaths.whisperKitModelsDirectoryURL
        )
        let switched = state.selectedModelName != appSettings.selectedLocalTranscriptionModelName
        var settings = appSettings
        settings.selectedLocalTranscriptionModelName = state.selectedModelName
        settings.hasRetiredWhisperSmall = true
        settings.showsWhisperSmallNotice = state.showsNotice
        appSettings = settings

        guard switched, !ParakeetTranscriber.isInstalled else { return }
        Task { [weak self] in
            guard await UnmeteredNetwork.isAvailable(), let self,
                  self.selectedLocalModelName == ParakeetTranscriber.modelName,
                  !self.selectedLocalModelIsInstalled else { return }
            self.installSelectedLocalModel()
        }
    }

    func dismissWhisperSmallNotice() {
        appSettings.showsWhisperSmallNotice = false
    }

    /// Intel Macs only get Parakeet (Whisper crashes there, issue #30), so a Whisper choice
    /// from an earlier version moves to Parakeet; the setup assistant offers the download.
    private func replaceWhisperOnIntel() {
        guard !LocalTranscriptionService.whisperIsSupported,
              appSettings.selectedLocalTranscriptionModelName != ParakeetTranscriber.modelName else { return }
        appSettings.selectedLocalTranscriptionModelName = ParakeetTranscriber.modelName
    }

    /// Cohere Transcribe 2 (2B) was only in 1.20 previews: a Mac that chose it goes back to
    /// Parakeet Ultra. Its download goes in `AppDelegate`, only on a normal start.
    private func replaceWithdrawnSpeechModels() {
        if CohereTranscriber.withdrawnModelNames.contains(appSettings.selectedLocalTranscriptionModelName) {
            appSettings.selectedLocalTranscriptionModelName = ParakeetTranscriber.modelName
        }
    }

    /// Macs with Parakeet v3 from an earlier version get Ultra in the background, on a network
    /// without a data limit; until it is ready, dictation keeps using v3. Tried again at the
    /// next launch if it does not finish.
    private func upgradeParakeetIfNeeded() {
        ParakeetTranscriber.files.removeLegacyIfUpgraded()
        guard ParakeetTranscriber.needsUpgrade else { return }
        Task.detached(priority: .utility) {
            guard await UnmeteredNetwork.isAvailable() else { return }
            try? await ParakeetTranscriber.shared.upgrade()
        }
    }

    /// Macs with Cohere Nano from 1.20 get the re-exported files (FluidAudio #1242), in the
    /// background on a network without a data limit; only about 1.5 MB is new, the weights
    /// are copied. Until then dictation keeps the earlier files. Tried again at the next launch.
    private func upgradeCohereNanoIfNeeded() {
        guard CohereTranscriber.isSupported else { return }
        let loadNow = selectedLocalModelName == CohereSpeechModel.nano.rawValue
        Task.detached(priority: .utility) {
            CohereTranscriber.nanoInstall.removePreviousIfReplaced()
            guard CohereTranscriber.needsUpgrade(.nano), await UnmeteredNetwork.isAvailable() else { return }
            try? await CohereTranscriber.shared.upgrade(.nano, loadNow: loadNow)
        }
    }

    private func prewarmLocalTranscriptionIfNeeded() {
        guard LocalTranscriptionService.isModelInstalled(resolvedLocalModelName) else {
            return
        }

        let modelName = resolvedLocalModelName
        Task.detached(priority: .utility) {
            try? await LocalTranscriptionService.shared.prepare(modelName: modelName)
        }
    }

    private func handleWorkflowOutput(_ dictated: String) {
        var text = dictated
        // The AI modes shape their own paragraphs; word-for-word dictation gets them here.
        if appSettings.automaticParagraphs, let type = activeWorkflow?.type, type == .tapTalk || type == .localTapTalk {
            text = TranscriptParagraphService.format(text, language: transcriptionSettings.language)
        }
        if let type = activeWorkflow?.type {
            history.add(text, workflow: type)
            sendToWebhook(text, source: WebhookSource(mode: type), mode: type)
        }
        let dictation = text
        let spokenTranscript = activeWorkflow?.transcript
        let fitsText = appSettings.fitToSurroundingText
        let startRead = activeField
        let target = activePasteTarget
        let field = targetField
        let finishing = activeWorkflow
        let type = finishing?.type
        if activeLaunchSource == .hotkeyBackground {
            page = .main
        }
        Task { [weak self] in
            // An AI mode takes a few seconds; meanwhile the user may have clicked into
            // another field. Then the text goes to the clipboard, not into the wrong place.
            let atStop = await field?.value
            // Fitted to the field as it was when the recording ended, else as at the start.
            let read = fitsText ? (atStop?.field ?? startRead) : nil
            let output = read.map { InsertionFitter.fit(dictation, before: $0.textBefore, after: $0.textAfter) } ?? dictation
            let transcript = read.map { field in
                spokenTranscript.map { InsertionFitter.fit($0, before: field.textBefore, after: field.textAfter) }
            } ?? spokenTranscript
            if let start = atStop?.spot, let pid = target?.processIdentifier {
                let bundleID = target?.bundleIdentifier
                let now = await Task.detached(priority: .userInitiated) {
                    FocusedFieldReader.focusSpot(pid: pid, bundleID: bundleID, textFieldOnly: false)
                }.value
                if let now, !now.isSameField(as: start) {
                    guard let self, self.activeWorkflow === finishing else { return }
                    if self.allowsReturnForActiveWorkflow {
                        returnLogger.notice("Return skipped: focused field changed during processing")
                    }
                    self.copyToClipboard(output)
                    self.lastInsertion = nil
                    self.menuBarStatus = .copied(type)
                    self.scheduleWorkflowCleanup(for: finishing, after: 2.8)
                    return
                }
            }
            guard let self, self.activeWorkflow === finishing else { return }
            // Only the read at stop can establish that we are appending at the field end, and
            // only a multi-line field: a form, search or address field wants no trailing space.
            let fieldAtStop = fitsText && atStop?.spot.isMultiLine == true ? atStop?.field : nil
            let insertion = InsertionFitter.appendingSpaceAtFieldEnd(output, field: fieldAtStop)
            let replacement = transcript.map { InsertionFitter.appendingSpaceAtFieldEnd($0, field: fieldAtStop) }
            let insertionID = UUID()
            let returnMode = self.allowsReturnForActiveWorkflow ? type : nil
            self.pasteAtCursor(insertion, target: target, from: finishing, returnMode: returnMode, onGaveUp: { [weak self] in
                // The app did not come to the front: not "Fertig", the text waits on the
                // clipboard, and there is nothing to replace with the word-for-word text.
                guard let self else { return }
                self.lastInsertion = nil
                if self.activeWorkflow === finishing {
                    self.menuBarStatus = .copied(type)
                    self.scheduleWorkflowCleanup(for: finishing, after: 2.8)
                } else if self.activeWorkflow == nil {
                    // A busy main thread let the cleanup come first; the notice still shows.
                    self.menuBarStatus = .copied(type)
                    self.scheduleMenuBarStatusReset(after: 2.8)
                }
            }, onNotRead: { [weak self] in
                // The text never reached the field, so there is nothing to replace there.
                // A later dictation's offer stays.
                guard let self, self.lastInsertion?.id == insertionID else { return }
                self.lastInsertion = nil
            })
            // Without Accessibility nothing was inserted either (`pasteAtCursor`).
            if let replacement, let type, replacement != insertion, target != nil, self.accessibilityPermissionGranted {
                self.lastInsertion = LastInsertion(
                    id: insertionID,
                    inserted: insertion,
                    transcript: replacement,
                    mode: type,
                    target: target,
                    at: Date()
                )
                self.lastInsertionNotice = nil
            } else {
                self.lastInsertion = nil
            }
            self.scheduleWhatsNewAfterDictation()
            self.scheduleWorkflowCleanup(for: finishing, after: 1.05)
        }
    }

    /// "Wortgenau statt KI-Text": replaces the text an AI mode just inserted with what was
    /// said. Selects it in the field through Accessibility and pastes over it; where the app
    /// does not allow that, the word-for-word text goes to the clipboard.
    func insertTranscriptInstead() {
        guard let last = lastInsertion else { return }
        lastInsertion = nil
        guard let pid = last.target?.processIdentifier else {
            copyToClipboard(last.transcript)
            lastInsertionNotice = L("Ersetzen ging hier nicht. Der wortgenaue Text liegt in der Zwischenablage.")
            return
        }
        Task { [weak self] in
            let selected = await Task.detached(priority: .userInitiated) {
                FocusedFieldReader.selectBeforeCursor(last.inserted, pid: pid)
            }.value
            guard let self else { return }
            if selected {
                self.pasteAtCursor(last.transcript, target: last.target)
                self.lastInsertionNotice = nil
            } else {
                self.copyToClipboard(last.transcript)
                self.lastInsertionNotice = L("Ersetzen ging in dieser App nicht. Der wortgenaue Text liegt in der Zwischenablage.")
            }
        }
    }

    /// "Wortgenau statt KI-Text" is offered for a few minutes after an AI mode inserted text.
    var offersTranscriptInstead: Bool {
        guard let lastInsertion else { return false }
        return Date().timeIntervalSince(lastInsertion.at) < 10 * 60
    }

    private func configureWorkflowHandlers<T: Workflow>(_ workflow: T) {
        workflow.onOutput = { [weak self, weak workflow] text in
            // Only the current dictation pastes; one replaced meanwhile must not use its target.
            guard let self, let workflow, workflow === self.activeWorkflow else { return }
            self.handleWorkflowOutput(text)
        }
        workflow.onPhaseChange = { [weak self, weak workflow] phase in
            guard let self, let workflow else { return }
            self.handleWorkflowPhaseChange(phase, workflow: workflow)
        }
        workflow.onKeptTranscript = { [weak self, weak workflow] text in
            guard let self, let workflow, workflow === self.activeWorkflow else { return }
            self.keepTranscript(text)
        }
    }

    /// Before "Blitztext von diesem Mac entfernen" deletes the local data: a running meeting
    /// goes with its audio, an evaluation stops, history and meetings take no more writes for
    /// the rest of the session. The file key is retired by the cleanup itself
    /// (`KeychainService.deleteFileKey`), so a dictation keeps no recording copy afterwards.
    func closeLocalDataForCleanup() {
        meeting.stopForCleanup()
        history.closeForCleanup()
        unfinishedRecordings = []
        // A file still being converted for a meeting or the audio file page writes an
        // unencrypted copy to the temporary folder. The sweep at launch would take it, but
        // Blitztext quits after the cleanup and may not start again.
        AudioRecorder.removeLeftoverRecordings()
    }

    func refreshUnfinishedRecordings() {
        unfinishedRecordings = UnfinishedRecordings.current()
    }

    /// Transcribes a recording again on the audio file page; with text it is deleted.
    func transcribeUnfinished(_ item: UnfinishedRecordings.Item) {
        // The sweep after a dictation may have deleted it since the menu listed it.
        guard FileManager.default.fileExists(atPath: item.url.path) else {
            refreshUnfinishedRecordings()
            return
        }
        page = .audioFile
        guard let copy = UnfinishedRecordings.openedCopy(of: item) else {
            audioFile.showFailure(UnfinishedRecordings.cannotOpenMessage, title: UnfinishedRecordings.label(for: item))
            return
        }
        audioFile.transcribe(copy, appState: self, title: UnfinishedRecordings.label(for: item), kept: item.url)
    }

    func deleteUnfinished(_ item: UnfinishedRecordings.Item) {
        UnfinishedRecordings.delete(item)
        refreshUnfinishedRecordings()
    }

    /// An AI mode failed on a finished transcript (rejected key, no network): the dictation is
    /// not lost. The word-for-word text goes to the clipboard and the history, never into the
    /// field, since $%&! exists so that the raw wording does not land there.
    private func keepTranscript(_ text: String) {
        copyToClipboard(text)
        history.add(text, workflow: .tapTalk)
        lastInsertion = nil
    }

    private func handleWorkflowPhaseChange(_ phase: WorkflowPhase, workflow: any Workflow) {
        // A late phase of a replaced workflow must not end, unmute or relabel the next one.
        guard workflow === activeWorkflow else { return }
        // An `.idle` (the cleanup's reset, a cancel) sets no status of its own, so it leaves a
        // pending reset alone: an error shown after pasting must still clear once readable.
        if case .idle = phase {} else {
            menuBarStatusResetTask?.cancel()
        }
        // Sound comes back as soon as the recording ends, not after the transcription.
        if !workflow.isRecording {
            audioMuter.restoreIfNeeded()
        }

        switch phase {
        case .idle:
            // Ended without a result; whoever ended it (reset, a new dictation) sets the status.
            break

        case .running(let message):
            menuBarStatus = workflow.isRecording
                ? .recording(workflow.type)
                : .processing(workflow.type)
            // Shortcut users never see the popover; a long model preparation would look
            // like a hang. Show the hint once.
            if message == LocalTranscriptionService.slowPreparationMessage, !isPopoverShown {
                NotificationCenter.default.post(name: .showPopover, object: nil)
            }

        case .done:
            menuBarStatus = .success(workflow.type)

        case .error(let message):
            menuBarStatus = .error(workflow.type, message)
            refreshUnfinishedRecordings()
            microphoneDenied = MicrophonePermission.isDenied
            if activeLaunchSource == .hotkeyBackground {
                activeWorkflow = nil
                activePasteTarget = nil
                page = .main
            }
            // The pill shows the message until then, long enough to read it.
            scheduleMenuBarStatusReset(after: RecordingIndicatorNotice.errorSeconds(for: message))
        }
    }

    /// Resets `workflow` after `delay`, unless another dictation has replaced it by then.
    private func scheduleWorkflowCleanup(for workflow: (any Workflow)?, after delay: TimeInterval) {
        guard let workflow, workflow === activeWorkflow else { return }

        workflowCleanupTask?.cancel()
        let workflowID = ObjectIdentifier(workflow)

        workflowCleanupTask = Task { @MainActor [weak self] in
            // `try?` alone would run the cleanup at once when the task is cancelled
            // (pattern found in cmagnussen/blitztext-app PR #10).
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled, let self, let activeWorkflow = self.activeWorkflow else { return }
            guard ObjectIdentifier(activeWorkflow) == workflowID else { return }

            activeWorkflow.reset()
            self.activeWorkflow = nil
            self.allowsReturnForActiveWorkflow = false
            self.activePasteTarget = nil
            self.activeLaunchSource = .manual
            if !self.isPopoverShown {
                self.page = .main
            }
            // An error (pasting without Accessibility) ends with its own reset, once it was readable.
            if case .error = self.menuBarStatus { return }
            self.menuBarStatus = .idle
        }
    }

    private func scheduleMenuBarStatusReset(after delay: TimeInterval) {
        menuBarStatusResetTask?.cancel()
        menuBarStatusResetTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled, let self else { return }
            if self.activeWorkflow == nil || !(self.activeWorkflow?.phase.isActive ?? false) {
                self.menuBarStatus = .idle
            }
        }
    }

    /// Reads the target field in the background while recording starts. Nothing is read
    /// when neither setting needs it.
    private func readActiveField() {
        fieldReadTask?.cancel()
        activeField = nil
        guard appSettings.fitToSurroundingText || appSettings.aiSeesFieldContext,
              let target = activePasteTarget else { return }
        let pid = target.processIdentifier
        let bundleID = target.bundleIdentifier
        fieldReadTask = Task { [weak self] in
            let field = await Task.detached(priority: .userInitiated) {
                FocusedFieldReader.field(pid: pid, bundleID: bundleID)
            }.value
            guard !Task.isCancelled else { return }
            self?.activeField = field
        }
    }

    /// Text around the cursor for the AI modes, when the user allowed it.
    private var fieldContextForAI: @MainActor () -> String? {
        { [weak self] in
            guard let self, self.appSettings.aiSeesFieldContext else { return nil }
            return self.activeField?.aiContext
        }
    }

    private func capturePasteTarget(for source: WorkflowLaunchSource) -> PasteTarget? {
        switch source {
        case .manual:
            return lastPopoverPasteTarget
        case .hotkeyBackground:
            return captureCurrentFrontmostApp()
        }
    }

    private func attemptPasteTrusted(
        text: String,
        target: PasteTarget?,
        returnModeIfCurrent: (() -> WorkflowType?)?,
        attemptsRemaining: Int,
        clipboard: PasteClipboardHandling = .asSettings,
        onGaveUp: (() -> Void)? = nil,
        onNotRead: (() -> Void)? = nil
    ) {
        let ownPid = NSRunningApplication.current.processIdentifier
        let frontmostPid = NSWorkspace.shared.frontmostApplication?.processIdentifier

        if let target {
            if frontmostPid == target.processIdentifier {
                performPaste(
                    text, returnTo: target, mode: returnModeIfCurrent?(), clipboard: clipboard, onNotRead: onNotRead
                )
                return
            }

            target.application.activate(options: [])
        } else if frontmostPid != ownPid {
            if returnModeIfCurrent != nil { returnLogger.notice("Return skipped: no original paste target") }
            performPaste(text, clipboard: clipboard, onNotRead: onNotRead)
            return
        }

        guard attemptsRemaining > 0 else {
            if returnModeIfCurrent != nil { returnLogger.notice("Return skipped: target could not be activated") }
            // Target never came to the front: keep the text available for a manual paste.
            copyToClipboard(text)
            onGaveUp?()
            return
        }

        let delay: TimeInterval
        switch attemptsRemaining {
        case 16...:
            delay = 0.015
        case 8...15:
            delay = 0.025
        default:
            delay = 0.04
        }

        if frontmostPid != ownPid, returnModeIfCurrent != nil {
            returnLogger.notice("Return skipped: another app became frontmost during processing")
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            self?.attemptPasteTrusted(
                text: text,
                target: target,
                // Blitztext's own recording popover may have taken focus. A different
                // external app taking focus means this paste can no longer submit.
                returnModeIfCurrent: frontmostPid == ownPid ? returnModeIfCurrent : nil,
                attemptsRemaining: attemptsRemaining - 1,
                clipboard: clipboard,
                onGaveUp: onGaveUp,
                onNotRead: onNotRead
            )
        }
    }

    /// `onNotRead` needs the read signal of `ClipboardPasteService`; without restoring the
    /// clipboard there is none, and the text stays on the clipboard anyway.
    /// - Parameter clipboard: From 27.3 on, with a grant for chosen apps, no read counts and
    ///   the text stays on the clipboard whatever reads it or "Zwischenablage wiederherstellen"
    ///   says (`PasteClipboardHandling`). Not dismissed: no Return follows, and `onNotRead`
    ///   runs right after the shortcut. Dismissed: no notice, and Return only after the field
    ///   check, since the delivery is plain text, never a read.
    private func performPaste(
        _ text: String,
        returnTo target: PasteTarget? = nil,
        mode: WorkflowType? = nil,
        clipboard: PasteClipboardHandling = .asSettings,
        onNotRead: (() -> Void)?
    ) {
        returnAfterPaste.cancel()
        if clipboard.reportsNotInsertedAtOnce {
            if mode != nil { returnLogger.notice("Return skipped: the grant reads partial") }
            ClipboardPasteService.shared.pasteKeepingTranscript(text) { _ = Self.postPasteShortcut() }
            // Later, as after a paste nothing read: the caller sets up "Wortgenau statt
            // KI-Text" after this returns, and the notice takes it away again.
            if let onNotRead {
                Task { @MainActor in onNotRead() }
            }
            return
        }
        let restoresClipboard = clipboard.restoresPrevious(setting: appSettings.restoreClipboardAfterPaste)
        var delivery: ClipboardPasteService.Delivery?
        func sendPaste() -> Bool {
            if clipboard.keepsTranscript {
                // Nothing is restored and nothing waits for a read, so there is no "Nicht
                // eingefügt" either: as with "Zwischenablage wiederherstellen" off, only the
                // field check can confirm the paste for Return and "Wortgenau statt KI-Text".
                var posted = false
                if ClipboardPasteService.shared.pasteKeepingTranscript(text, sendPasteShortcut: {
                    posted = Self.postPasteShortcut()
                }) {
                    delivery = .writtenAsPlainText
                }
                return posted
            }
            if restoresClipboard || mode != nil {
                var posted = false
                var dispatchingPaste = false
                let whenDelivered: (@MainActor (ClipboardPasteService.Delivery) -> Void)?
                if mode != nil {
                    whenDelivered = {
                        if $0 == .writtenAsPlainText || dispatchingPaste { delivery = $0 }
                    }
                } else {
                    whenDelivered = nil
                }
                ClipboardPasteService.shared.paste(
                    text,
                    sendPasteShortcut: {
                        dispatchingPaste = true
                        posted = Self.postPasteShortcut()
                    },
                    restorePrevious: restoresClipboard,
                    whenDelivered: whenDelivered,
                    whenNotRead: { onNotRead?() }
                )
                return posted
            }
            NSPasteboard.general.clearContents()
            guard NSPasteboard.general.setString(text, forType: .string) else { return false }
            delivery = .writtenAsPlainText
            return Self.postPasteShortcut()
        }

        guard let target, let mode else {
            _ = sendPaste()
            return
        }
        guard appSettings.pressesReturn(for: mode) else {
            returnLogger.notice("Return skipped: setting turned off before paste")
            _ = sendPaste()
            return
        }
        returnAfterPaste.paste(
            text, to: target.processIdentifier, bundleID: target.bundleIdentifier,
            isEnabled: { [weak self] in self?.appSettings.pressesReturn(for: mode) == true },
            delivery: { delivery },
            sendPaste: sendPaste
        )
    }

    private static func postPasteShortcut() -> Bool {
        let source = CGEventSource(stateID: .hidSystemState)
        guard let keyDown = CGEvent(keyboardEventSource: source, virtualKey: 0x09, keyDown: true),
              let keyUp = CGEvent(keyboardEventSource: source, virtualKey: 0x09, keyDown: false) else { return false }
        keyDown.flags = .maskCommand
        keyUp.flags = .maskCommand
        keyDown.post(tap: .cghidEventTap)
        keyUp.post(tap: .cghidEventTap)
        return true
    }

    private func captureCurrentFrontmostApp() -> PasteTarget? {
        guard let app = NSWorkspace.shared.frontmostApplication else { return nil }

        let ownPid = NSRunningApplication.current.processIdentifier
        guard app.processIdentifier != ownPid else { return nil }

        return PasteTarget(
            bundleIdentifier: app.bundleIdentifier,
            processIdentifier: app.processIdentifier,
            application: app
        )
    }
}

private struct SettingsContainer: Codable {
    var app: AppSettings?
    var transcription: TranscriptionSettings
    var textImprovement: TextImprovementSettings
    var dampfAblassen: DampfAblassenSettings?
    var emojiText: EmojiTextSettings?
}

// MARK: - Notification for Popover Dismissal

extension Notification.Name {
    static let dismissPopover = Notification.Name("dismissPopover")
    static let chooseAudioFile = Notification.Name("chooseAudioFile")
    static let showWhatsNew = Notification.Name("showWhatsNew")
    static let showPopover = Notification.Name("showPopover")
    static let openSettings = Notification.Name("openSettings")
    static let chooseMeetingAudioFile = Notification.Name("chooseMeetingAudioFile")
    /// userInfo: "markdown", "fileName" and "meetingID" of the meeting result.
    static let saveMeetingMarkdown = Notification.Name("saveMeetingMarkdown")
}

struct LastInsertion {
    /// Tells this dictation's offer apart from a later one.
    let id: UUID
    let inserted: String
    let transcript: String
    let mode: WorkflowType
    fileprivate let target: PasteTarget?
    let at: Date
}

private struct PasteTarget {
    let bundleIdentifier: String?
    let processIdentifier: pid_t
    let application: NSRunningApplication
}
