import SwiftUI
import Observation
import AppKit
import ApplicationServices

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
    var menuBarStatus: MenuBarStatus = .idle {
        didSet {
            guard oldValue != menuBarStatus else { return }
            publishMenuBarStatus()
            switch menuBarStatus {
            case .recording, .processing: hotkeyService.setDictationActive(true)
            default: hotkeyService.setDictationActive(false)
            }
        }
    }

    /// While a meeting records, the resting menu bar icon shows that instead of idle.
    func publishMenuBarStatus() {
        onMenuBarStatusChange?(menuBarStatus == .idle && meeting.isRecording ? .meeting : menuBarStatus)
    }
    var accessibilityPermissionGranted = false
    var microphoneDenied = false
    /// No microphone or a very quiet one, checked when the menu opens.
    var microphoneIssue: MicrophoneCheck.Issue?
    var localModelDownloadProgress: Double?
    var localModelDownloadStatusText: String?
    var localModelDownloadErrorText: String?
    var onMenuBarStatusChange: ((MenuBarStatus) -> Void)?
    /// Tells the status item whether to show the "new" dot.
    var onWhatsNewChange: ((Bool) -> Void)?
    private var whatsNewTask: Task<Void, Never>?
    private var activeLaunchSource: WorkflowLaunchSource = .manual
    private var activePasteTarget: PasteTarget?
    /// The field in focus when the recording ended; text goes there or, if the focus moved on
    /// while the dictation was processed, to the clipboard.
    /// With the text around the cursor then, to fit the dictation to (nil without fitting).
    private var targetField: Task<(spot: FocusedFieldReader.FocusSpot, field: FocusedField?)?, Never>?
    /// The last text an AI mode inserted, with what was said, for "Wortgenau statt KI-Text".
    private(set) var lastInsertion: LastInsertion?
    /// Shown on the main page after "Wortgenau statt KI-Text" could not replace in place.
    var lastInsertionNotice: String?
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
        selectedLocalModelIsInstalled && accessibilityPermissionGranted && MicrophonePermission.isAuthorized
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

    init() {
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
        if Self.isToolRun { return }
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
        refreshAccessibilityPermission()
        migrateToSetupAssistant()
        KeychainService.removeLegacyServerCredentials()
        AudioRecorder.removeLeftoverRecordings()
        refreshUnfinishedRecordings()
        NotificationCenter.default.addObserver(forName: UnfinishedRecordings.didChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshUnfinishedRecordings() }
        }
        preferParakeetIfNothingInstalled()
        replaceWhisperOnIntel()
        autoSelectFastLocalModelIfNeeded()
        prewarmLocalTranscriptionIfNeeded()
        upgradeParakeetIfNeeded()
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
                ? String(localized: "Lokal: \(LocalTranscriptionModel.displayName(for: modelName)).")
                : String(localized: "Spracherkennung noch nicht geladen.")
        case .textImprover, .dampfAblassen, .emojiText:
            guard canRewrite else {
                return String(localized: "Braucht Apple Intelligence oder einen API-Key.")
            }
            return type.subtitle
        case .custom(let id):
            guard let mode = appSettings.customMode(id: id) else { return String(localized: "Diesen Modus gibt es nicht mehr.") }
            guard mode.hasInstruction else { return String(localized: "Ohne Anweisung: wortgenau.") }
            guard canRewrite else {
                return String(localized: "Braucht Apple Intelligence oder einen API-Key.")
            }
            return type.subtitle
        }
    }

    // MARK: - Own Modes

    /// Built-in modes followed by the user's own modes, for the menu, shortcuts and pickers.
    var menuModes: [WorkflowType] {
        WorkflowType.builtInMenuCases + appSettings.customModes.map { .custom($0.id) }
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
            || settings.appModeRules != appSettings.appModeRules
            || settings.websiteModeRules != appSettings.websiteModeRules else { return }
        appSettings = settings
    }

    /// Badge label: the custom shortcut when set, otherwise the built-in fn shortcut. Empty for
    /// an own mode without a shortcut.
    func hotkeyLabel(for type: WorkflowType) -> String {
        appSettings.customHotkey(for: type)?.displayLabel ?? type.hotkeyLabel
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
            ? String(localized: "\(LocalTranscriptionModel.displayName(for: selectedLocalModelName)) ist installiert")
            : String(localized: "\(LocalTranscriptionModel.displayName(for: selectedLocalModelName)) installieren")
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

    func startWorkflow(_ type: WorkflowType, source: WorkflowLaunchSource = .manual) {
        guard isWorkflowAvailable(type) else {
            if source == .manual {
                openSettings(.models)
            }
            return
        }

        // A replaced dictation ends without a result; its late phases are ignored.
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

    func installSelectedLocalModel() {
        guard !isDownloadingLocalModel else { return }

        let modelName = selectedLocalModelName
        localModelDownloadProgress = 0
        localModelDownloadStatusText = String(localized: "Download startet...")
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
                        self.localModelDownloadStatusText = String(localized: "Download \(Int(clampedProgress * 100)) %")
                    }
                }

                appSettings.selectedLocalTranscriptionModelName = LocalTranscriptionService.normalizedModelName(modelName)
                localModelDownloadProgress = nil
                localModelDownloadStatusText = String(localized: "\(LocalTranscriptionModel.displayName(for: modelName)) ist installiert.")
                localModelDownloadErrorText = nil

                try? await LocalTranscriptionService.shared.prepare(modelName: modelName)
            } catch {
                localModelDownloadProgress = nil
                localModelDownloadStatusText = nil
                localModelDownloadErrorText = error.localizedDescription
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
    private func pasteAtCursor(_ text: String, target: PasteTarget? = nil, onGaveUp: (() -> Void)? = nil) {
        if isPopoverShown {
            NotificationCenter.default.post(name: .dismissPopover, object: nil)
        }

        let trusted = AccessibilityPermissionService.isTrusted(promptIfNeeded: true)
        accessibilityPermissionGranted = trusted
        guard trusted else {
            copyToClipboard(text)
            let message = String(localized: "Einf\u{00FC}gen braucht die Bedienungshilfen. Der Text liegt in der Zwischenablage.")
            menuBarStatus = .error(activeWorkflow?.type, message)
            scheduleMenuBarStatusReset(after: RecordingIndicatorNotice.errorSeconds(for: message))
            return
        }

        attemptPasteTrusted(
            text: text,
            target: target,
            attemptsRemaining: Self.pasteRetryInitialAttempts,
            onGaveUp: onGaveUp
        )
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

    /// A dictation, file transcription or meeting that a restart would lose.
    var hasWorkInProgress: Bool {
        audioFile.isWorking || meeting.isRecording || meeting.isProcessing || activeWorkflow?.phase.isActive == true
    }

    /// What a relaunch would cut off: work in progress or a model download (speech or language model).
    var hasWorkOrDownloadInProgress: Bool {
        hasWorkInProgress || isDownloadingLocalModel
            || LocalModelVariant.all.contains { if case .downloading = LocalModelStore.shared.state(of: $0) { true } else { false } }
    }

    func prepareForPopoverPresentation() {
        lastPopoverPasteTarget = captureCurrentFrontmostApp()
        microphoneDenied = MicrophonePermission.isDenied
        microphoneIssue = MicrophoneCheck.issue
        noteSetupProgress()
        history.prune()
        // A running file transcription or meeting comes before the assistant.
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
        accessibilityPermissionGranted = AccessibilityPermissionService.currentStatus()
        microphoneDenied = MicrophonePermission.isDenied
    }

    func requestAccessibilityPermission() {
        hasRequestedAccessibility = true
        accessibilityPermissionGranted = AccessibilityPermissionService.requestPermissionPrompt()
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
        guard await AccessibilityPermissionService.resetPermission() else { return false }
        requestAccessibilityPermission()
        return true
    }

    /// Up to 1.13 a new Mac started with Whisper Small selected. Parakeet Ultra is the better
    /// choice; switch while nothing has been downloaded yet.
    private func preferParakeetIfNothingInstalled() {
        // Once only, so a later deliberate choice of Whisper Small is kept.
        guard !appSettings.hasCheckedParakeetDefault else { return }
        appSettings.hasCheckedParakeetDefault = true
        guard LocalTranscriptionService.installedModels().isEmpty,
              appSettings.selectedLocalTranscriptionModelName == LocalTranscriptionService.recommendedFastModelName else {
            return
        }
        appSettings.selectedLocalTranscriptionModelName = ParakeetTranscriber.modelName
    }

    /// Intel Macs only get Parakeet (Whisper crashes there, issue #30), so a Whisper choice
    /// from an earlier version moves to Parakeet; the setup assistant offers the download.
    private func replaceWhisperOnIntel() {
        guard !LocalTranscriptionService.whisperIsSupported,
              appSettings.selectedLocalTranscriptionModelName != ParakeetTranscriber.modelName else { return }
        appSettings.selectedLocalTranscriptionModelName = ParakeetTranscriber.modelName
    }

    private func autoSelectFastLocalModelIfNeeded() {
        guard !appSettings.hasAutoSelectedFastLocalModel,
              LocalTranscriptionService.shouldAutoSelectRecommendedFastModel(
                currentModelName: appSettings.selectedLocalTranscriptionModelName
              ) else {
            return
        }

        appSettings.selectedLocalTranscriptionModelName = LocalTranscriptionService.recommendedFastModelName
        appSettings.hasAutoSelectedFastLocalModel = true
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
                    guard let self else { return }
                    self.copyToClipboard(output)
                    self.lastInsertion = nil
                    // A dictation started meanwhile keeps its own status and is not reset.
                    if self.activeWorkflow === finishing {
                        self.menuBarStatus = .copied(type)
                        self.scheduleWorkflowCleanup(for: finishing, after: 2.8)
                    }
                    return
                }
            }
            guard let self else { return }
            self.pasteAtCursor(output, target: target) { [weak self] in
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
            }
            // Without Accessibility nothing was inserted either (`pasteAtCursor`).
            if let transcript, let type, transcript != output, target != nil, self.accessibilityPermissionGranted {
                self.lastInsertion = LastInsertion(inserted: output, transcript: transcript, mode: type, target: target, at: Date())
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
            lastInsertionNotice = String(localized: "Ersetzen ging hier nicht. Der wortgenaue Text liegt in der Zwischenablage.")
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
                self.lastInsertionNotice = String(localized: "Ersetzen ging in dieser App nicht. Der wortgenaue Text liegt in der Zwischenablage.")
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
        attemptsRemaining: Int,
        onGaveUp: (() -> Void)? = nil
    ) {
        let ownPid = NSRunningApplication.current.processIdentifier
        let frontmostPid = NSWorkspace.shared.frontmostApplication?.processIdentifier

        if let target {
            if frontmostPid == target.processIdentifier {
                performPaste(text)
                return
            }

            target.application.activate(options: [])
        } else if frontmostPid != ownPid {
            performPaste(text)
            return
        }

        guard attemptsRemaining > 0 else {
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

        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            self?.attemptPasteTrusted(
                text: text,
                target: target,
                attemptsRemaining: attemptsRemaining - 1,
                onGaveUp: onGaveUp
            )
        }
    }

    private func performPaste(_ text: String) {
        if appSettings.restoreClipboardAfterPaste {
            ClipboardPasteService.shared.paste(text) {
                Self.postPasteShortcut()
            }
        } else {
            copyToClipboard(text)
            Self.postPasteShortcut()
        }
    }

    private static func postPasteShortcut() {
        let source = CGEventSource(stateID: .hidSystemState)
        let keyDown = CGEvent(keyboardEventSource: source, virtualKey: 0x09, keyDown: true)
        keyDown?.flags = .maskCommand
        let keyUp = CGEvent(keyboardEventSource: source, virtualKey: 0x09, keyDown: false)
        keyUp?.flags = .maskCommand
        keyDown?.post(tap: .cghidEventTap)
        keyUp?.post(tap: .cghidEventTap)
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
}

struct LastInsertion {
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
