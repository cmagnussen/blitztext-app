import SwiftUI

struct MenuBarView: View {
    @Bindable var appState: AppState

    static let width: CGFloat = 420

    var body: some View {
        VStack(spacing: 0) {
            switch appState.page {
            case .main:
                mainPage
            case .onboarding:
                SetupAssistantView(appState: appState)
            case .workflow:
                workflowPage
            case .history:
                historyPage
            case .audioFile:
                AudioFileView(appState: appState)
            case .meeting:
                MeetingView(appState: appState)
            case .whatsNew:
                WhatsNewView(appState: appState)
            }
        }
        .frame(width: Self.width)
        .background {
            BlitztextSurface.windowBackground
        }
        .tint(BlitztextTheme.accent)
        .animation(.easeInOut(duration: 0.2), value: appState.page)
    }

    // MARK: - Main Page

    @State private var copiedLast = false

    @State private var headerHeight: CGFloat = 0
    @State private var footerHeight: CGFloat = 0

    /// Room for the middle of the main page. The popover never grows past the screen:
    /// taller, macOS cut off its top with the header and the settings, and nothing could
    /// scroll there (several "Aufnahme ohne Text" plus many modes on a laptop screen).
    private var mainContentMaxHeight: CGFloat {
        let screen = NSApp.keyWindow?.screen ?? NSScreen.main
        let visible = screen?.visibleFrame.height ?? 800
        // The popover's arrow and its distance to the menu bar and to the bottom edge.
        let popoverMargin: CGFloat = 40
        return max(240, visible - headerHeight - footerHeight - popoverMargin)
    }

    private var mainPage: some View {
        VStack(spacing: 0) {
            miniHeader
                .padding(.horizontal, 16)
                .padding(.top, 14)
                .padding(.bottom, 12)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { headerHeight = $0 }

            FittingScrollView(maxHeight: mainContentMaxHeight) {
                mainContent
            }

            footerBar
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { footerHeight = $0 }
        }
    }

    private var mainContent: some View {
            VStack(alignment: .leading, spacing: 16) {
                if !appState.isConfigured {
                    setupHero
                }

                if BlitztextInstallLocationService.shouldOfferMoveToApplications {
                    NoticeRow(
                        icon: "externaldrive.badge.plus",
                        title: String(localized: "Nach /Applications verschieben"),
                        detail: String(localized: "So startet Blitztext zuverl\u{00E4}ssig mit dem Mac und bekommt Updates."),
                        actionTitle: String(localized: "Pr\u{00FC}fen"),
                        action: { appState.openSettings(.general) }
                    )
                }

                if !appState.accessibilityPermissionGranted {
                    NoticeRow(
                        icon: "hand.raised.fill",
                        title: String(localized: "Einf\u{00FC}gen braucht Bedienungshilfen"),
                        detail: String(localized: "Nach Updates kann macOS die Freigabe neu verlangen."),
                        actionTitle: String(localized: "\u{00D6}ffnen"),
                        action: { appState.requestAccessibilityPermission() }
                    )
                }

                if appState.microphoneDenied {
                    NoticeRow(
                        icon: "mic.slash.fill",
                        title: String(localized: "Aufnehmen braucht das Mikrofon"),
                        detail: String(localized: "Blitztext ist in den Systemeinstellungen f\u{00FC}r das Mikrofon nicht erlaubt."),
                        tint: BlitztextTheme.danger,
                        actionTitle: String(localized: "\u{00D6}ffnen"),
                        action: {
                            MicrophonePermission.openSystemSettings()
                            // Back from System Settings, the notice follows the new state.
                            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { appState.refreshAccessibilityPermission() }
                        }
                    )
                }

                if appState.offersTranscriptInstead, let last = appState.lastInsertion {
                    NoticeRow(
                        icon: "arrow.uturn.backward",
                        title: String(localized: "Wortgenau statt \(appState.displayName(for: last.mode))"),
                        detail: String(localized: "Ersetzt den eben eingef\u{00FC}gten Text durch dein w\u{00F6}rtliches Diktat."),
                        actionTitle: String(localized: "Ersetzen"),
                        action: { appState.insertTranscriptInstead() }
                    )
                }

                ForEach(appState.unfinishedRecordings) { item in
                    NoticeRow(
                        icon: "waveform.badge.exclamationmark",
                        title: String(localized: "Aufnahme ohne Text"),
                        detail: UnfinishedRecordings.label(for: item) + String(localized: " Bleibt 24 Stunden gesichert."),
                        actionTitle: String(localized: "Transkribieren"),
                        action: { appState.transcribeUnfinished(item) },
                        secondaryTitle: String(localized: "L\u{00F6}schen"),
                        secondaryAction: { appState.deleteUnfinished(item) }
                    )
                }

                if let notice = appState.lastInsertionNotice {
                    NoticeRow(
                        icon: "doc.on.clipboard",
                        title: notice,
                        actionTitle: String(localized: "OK"),
                        action: { appState.lastInsertionNotice = nil }
                    )
                }

                switch appState.microphoneIssue {
                case .noInput:
                    NoticeRow(
                        icon: "mic.slash",
                        title: String(localized: "Kein Mikrofon gefunden"),
                        detail: String(localized: "Bei zugeklapptem MacBook ein Headset oder externes Mikrofon anschlie\u{00DF}en."),
                        tint: BlitztextTheme.danger,
                        actionTitle: String(localized: "Ton"),
                        action: { MicrophoneCheck.openSoundSettings() }
                    )
                case .quiet(let percent):
                    NoticeRow(
                        icon: "speaker.wave.1",
                        title: String(localized: "Mikrofon sehr leise eingestellt (\(percent) %)"),
                        detail: String(localized: "Dann gehen W\u{00F6}rter verloren. \u{201E}Lauter stellen\u{201C} setzt den Eingang auf \(Int(MicrophoneCheck.raisedVolume * 100)) %."),
                        actionTitle: String(localized: "Lauter stellen"),
                        action: { appState.raiseMicrophoneVolume() },
                        secondaryTitle: String(localized: "Ton"),
                        secondaryAction: { MicrophoneCheck.openSoundSettings() }
                    )
                case nil:
                    EmptyView()
                }

                // One shape for everything: a title and a card. The modes come last, their
                // number varies.
                section("Diktieren") { dictationCard }

                if let entry = appState.history.entries.first {
                    section("Letzter Text") { lastMessage(entry) }
                }

                section("Meeting") { meetingCard }

                section("Modi") {
                    modeList
                        .glassPanel()
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 16)
    }

    /// Up to this many modes show at once; with more own modes the list scrolls, so the
    /// window stays on the screen.
    private static let visibleModeRows = 8
    private static let modeRowHeight: CGFloat = 37

    private func section<Content: View>(_ title: LocalizedStringKey, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeader(title: title)
            content()
        }
    }

    @ViewBuilder
    private var modeList: some View {
        let modes = appState.menuModes
        let list = VStack(spacing: 0) {
            ForEach(Array(modes.enumerated()), id: \.element) { index, type in
                if index > 0 {
                    Divider().opacity(0.5).padding(.leading, 54).padding(.trailing, 12)
                }
                WorkflowRowView(
                    type: type,
                    enabled: appState.isWorkflowAvailable(type),
                    customName: appState.displayName(for: type),
                    subtitle: appState.workflowSubtitle(for: type),
                    hotkeyLabel: appState.hotkeyLabel(for: type),
                    compact: true
                ) {
                    appState.startWorkflow(type)
                }
            }
        }
        .padding(.vertical, 4)

        if modes.count > Self.visibleModeRows {
            // Half a row more than fits shows that there is more below.
            ScrollView {
                list
            }
            .frame(height: (CGFloat(Self.visibleModeRows) + 0.5) * Self.modeRowHeight)
        } else {
            list
        }
    }

    private var miniHeader: some View {
        HStack(alignment: .center, spacing: 8) {
            BrandRow()

            Spacer(minLength: 0)

            Button {
                appState.meetingEntry = .archive
                appState.page = .meeting
            } label: {
                Label("Meetings", systemImage: "list.bullet")
                    .lineLimit(1)
                    .fixedSize()
            }
            .buttonStyle(.glassAction)
            .help("Fr\u{00FC}here Meetings mit Transkript und Zusammenfassung")

            Button {
                appState.openSettings()
            } label: {
                Image(systemName: "gearshape")
                    .font(.ui(13))
                    .foregroundStyle(.primary)
                    .frame(width: 30, height: 30)
                    .background(Circle().fill(BlitztextTheme.card))
                    .shadow(color: BlitztextTheme.cardShadow, radius: 2, y: 1)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .keyboardShortcut(",", modifiers: .command)
            .help("Einstellungen")
            .accessibilityLabel("Einstellungen")
        }
    }

    private var setupHero: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Einrichtung n\u{00F6}tig")
                .font(.ui(17, .bold))
            Text("Der Assistent f\u{00FC}hrt durch Mikrofon, Einf\u{00FC}gen und Spracherkennung. Blitztext transkribiert direkt auf diesem Mac.")
                .font(.ui(12.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button {
                appState.openSetupAssistant()
            } label: {
                Label("Einrichtung starten", systemImage: "checklist")
            }
            .buttonStyle(.filledAction)
            .padding(.top, 2)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassPanel()
    }

    /// The speech bubble of the iOS app, the shortcut to use, the model and where the
    /// text is processed.
    /// A meeting starts from the main page, as a dictation does, and the first choice is where
    /// it takes place: in the room (microphone) or online (microphone and the Mac's sound).
    /// While one is recorded or evaluated, the card says so and leads there.
    private var meetingCard: some View {
        let meeting = appState.meeting
        let isBusy = meeting.isRecording || meeting.isProcessing
        return VStack(alignment: .leading, spacing: 10) {
            if isBusy {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(meeting.isRecording ? LocalizedStringKey("Meeting wird aufgenommen") : LocalizedStringKey("Meeting wird ausgewertet"))
                            .font(.ui(13, .semibold))
                        Text("L\u{00E4}uft weiter, auch wenn das Men\u{00FC} zu ist.")
                            .font(.ui(11.5))
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 4)
                    Button("\u{00D6}ffnen") {
                        appState.meetingEntry = .start
                        appState.page = .meeting
                    }
                    .buttonStyle(.filledAction)
                    .fixedSize()
                }
            } else {
                Text("Transkript mit Personen und Zusammenfassung.")
                    .font(.ui(11.5))
                    .foregroundStyle(.secondary)
                HStack(spacing: 8) {
                    Button {
                        prepareMeeting(online: false)
                    } label: {
                        Label(MeetingController.canRecordSystemAudio ? LocalizedStringKey("Im Raum") : LocalizedStringKey("Aufnehmen"), systemImage: "person.3.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.filledAction)
                    .help("Ein Gespr\u{00E4}ch vor Ort: Blitztext nimmt das Mikrofon auf.")

                    if MeetingController.canRecordSystemAudio {
                        Button {
                            prepareMeeting(online: true)
                        } label: {
                            Label("Online", systemImage: "video.fill")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.filledAction)
                        .help("Ein Call: Blitztext nimmt dein Mikrofon und den Ton des Macs auf.")
                    }
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassPanel()
    }

    /// Opens "Neues Meeting" for a meeting in the room or online; nothing is recorded yet.
    private func prepareMeeting(online: Bool) {
        UserDefaults.standard.set(online, forKey: "BlitztextMeetingSystemAudio")
        appState.meetingEntry = .start
        appState.page = .meeting
    }

    private var dictationCard: some View {
        let modelOptions = LocalTranscriptionService.modelOptions(selected: appState.selectedLocalModelName)
        let selectedModelInstalled = appState.selectedLocalModelIsInstalled

        return VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center, spacing: 14) {
                Button {
                    appState.startWorkflow(.tapTalk)
                } label: {
                    Image(systemName: "mic.fill")
                        .font(.ui(20, .semibold))
                        .foregroundStyle(BlitztextTheme.onAccent)
                        .frame(width: 52, height: 52)
                        .background(SpeechBubbleShape().fill(WorkflowType.tapTalk.tint))
                        .padding(.bottom, 6)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .disabled(!appState.isWorkflowAvailable(.tapTalk))
                .help("Blitztext jetzt starten")
                .accessibilityLabel("Aufnahme starten")

                VStack(alignment: .leading, spacing: 3) {
                    Text(dictationTitle)
                        .font(.ui(14, .semibold))
                        .fixedSize(horizontal: false, vertical: true)
                    Text(modePanelSubtitle(selectedModelInstalled: selectedModelInstalled))
                        .font(.ui(11.5))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 0)
            }

            HStack(spacing: 8) {
                Text("Modell")
                    .font(.ui(12))
                    .foregroundStyle(.secondary)

                Picker("", selection: Binding(
                    get: { appState.selectedLocalModelName },
                    set: { appState.appSettings.selectedLocalTranscriptionModelName = $0 }
                )) {
                    ForEach(modelOptions) { model in
                        Text(model.pickerLabel)
                            .tag(model.id)
                    }
                }
                .labelsHidden()
                .frame(maxWidth: .infinity)
                .controlSize(.small)
                .disabled(appState.isDownloadingLocalModel)
            }

            if let progress = appState.localModelDownloadProgress {
                VStack(alignment: .leading, spacing: 4) {
                    ProgressView(value: progress)
                        .tint(BlitztextTheme.accent)
                    Text(appState.localModelDownloadStatusText ?? String(localized: "Modell wird geladen ..."))
                        .font(.ui(11))
                        .foregroundStyle(.secondary)
                }
            } else if !selectedModelInstalled {
                Button {
                    appState.installSelectedLocalModel()
                } label: {
                    Label(appState.localModelDownloadButtonTitle, systemImage: "arrow.down")
                }
                .buttonStyle(.filledAction)
            }

            if let errorText = appState.localModelDownloadErrorText {
                NoticeRow(icon: "xmark.circle.fill", title: errorText, tint: BlitztextTheme.danger)
            }

            HStack(spacing: 6) {
                Image(systemName: statusIsLocal ? "lock.fill" : "arrow.up.forward.circle.fill")
                    .font(.ui(10.5, .semibold))
                    .foregroundStyle(statusIsLocal ? BlitztextTheme.ready : BlitztextTheme.accent)
                Text(aiStatusText)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .font(.ui(11.5))
        }
        .padding(16)
        .glassPanel()
    }

    private var dictationTitle: String {
        let hotkey = appState.hotkeyLabel(for: .tapTalk)
        switch appState.appSettings.hotkeyMode {
        case .hold: return String(localized: "\(hotkey) halten und sprechen")
        default: return String(localized: "\(hotkey) dr\u{00FC}cken und sprechen")
        }
    }

    private var statusIsLocal: Bool {
        TextRewriter.runsLocally(engine: appState.appSettings.rewriteEngine) || !appState.isAIProviderReady
    }

    /// Where the speech and the AI modes run right now.
    private var aiStatusText: String {
        let engine = appState.appSettings.rewriteEngine
        if TextRewriter.runsLocally(engine: engine) {
            return String(localized: "Sprache und KI-Modi bleiben auf diesem Mac.")
        }
        if appState.isAIProviderReady, let provider = appState.aiProvider?.provider {
            return String(localized: "Sprache bleibt auf diesem Mac, KI-Modi \u{00FC}ber \(provider.displayName).")
        }
        return String(localized: "Sprache bleibt auf diesem Mac. KI-Modi brauchen Apple Intelligence oder einen API-Key.")
    }

    private func modePanelSubtitle(selectedModelInstalled: Bool) -> String {
        if appState.isDownloadingLocalModel {
            return appState.localModelDownloadStatusText ?? String(localized: "Lokales Modell wird geladen.")
        }
        if selectedModelInstalled {
            return String(localized: "Der Text landet direkt am Cursor.")
        }
        return String(localized: "\(appState.selectedLocalModelDisplayName) ist noch nicht installiert.")
    }

    /// The last result as a sent message, like on iOS. A click copies it.
    /// The last text as a card like the others; a click copies it.
    private func lastMessage(_ entry: TranscriptHistoryEntry) -> some View {
        Button {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(entry.text, forType: .string)
            withAnimation(.easeOut(duration: 0.15)) { copiedLast = true }
            Task {
                try? await Task.sleep(for: .seconds(1.6))
                withAnimation(.easeOut(duration: 0.15)) { copiedLast = false }
            }
        } label: {
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(entry.text)
                        .font(.ui(12.5))
                        .foregroundStyle(.primary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                    Group {
                        if copiedLast {
                            Text("Kopiert")
                        } else {
                            // Mode name may be a custom name: never a localization key.
                            Text(verbatim: "\(appState.displayName(for: entry.workflow)), \(Self.relativeTime(entry.createdAt))")
                        }
                    }
                        .font(.ui(11))
                        .foregroundStyle(copiedLast ? BlitztextTheme.ready : Color.secondary)
                }
                Spacer(minLength: 4)
                Image(systemName: copiedLast ? "checkmark" : "doc.on.doc")
                    .font(.ui(12))
                    .foregroundStyle(copiedLast ? BlitztextTheme.ready : Color.secondary)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .glassPanel()
        .help("Kopieren")
        .accessibilityLabel("Letzter Text: \(entry.text)")
    }

    private static let relativeFormatter: RelativeDateTimeFormatter = {
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = Locale(identifier: Bundle.main.preferredLocalizations.first ?? "de")
        formatter.unitsStyle = .full
        return formatter
    }()

    private static func relativeTime(_ date: Date) -> String {
        relativeFormatter.localizedString(for: date, relativeTo: Date())
    }

    private var footerBar: some View {
        HStack(spacing: 8) {
            Text(versionText)
                .font(.ui(11))
                .foregroundStyle(.tertiary)
                .lineLimit(1)

            Spacer()

            Button {
                NotificationCenter.default.post(name: .chooseAudioFile, object: nil)
            } label: {
                Label("Audiodatei", systemImage: "waveform.badge.plus")
                    .lineLimit(1)
                    .fixedSize()
            }
            .buttonStyle(.glassAction)
            .help("Sprachmemo oder WhatsApp-Sprachnachricht transkribieren. Du kannst Dateien auch auf das Blitztext-Symbol im Finder ziehen.")

            Button {
                appState.page = .history
            } label: {
                Label("Verlauf", systemImage: "clock")
                    .lineLimit(1)
                    .fixedSize()
            }
            .buttonStyle(.glassAction)

            Button {
                NSApplication.shared.terminate(nil)
            } label: {
                Text("Beenden")
                    .font(.ui(12))
                    .foregroundStyle(.secondary)
                    .fixedSize()
            }
            .buttonStyle(.subtle)
            .keyboardShortcut("q", modifiers: .command)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .overlay(alignment: .top) {
            Divider().opacity(0.6)
        }
    }

    private var versionText: String {
        let info = Bundle.main.infoDictionary ?? [:]
        let version = (info["CFBundleShortVersionString"] as? String) ?? "?"
        let build = (info["CFBundleVersion"] as? String) ?? "?"
        var suffix = Bundle.main.bundleURL.path.hasPrefix("/Applications/") ? "" : ", Dev"
        #if DEBUG
        if MacSnapshots.folder != nil { suffix = "" }
        #endif
        return "v\(version) (\(build))\(suffix)"
    }

    // MARK: - Onboarding

    // MARK: - History Page

    private var historyPage: some View {
        VStack(spacing: 0) {
            PageHeader(title: String(localized: "Verlauf"), onBack: { appState.page = .main })

            Divider().opacity(0.16)

            HistoryListView(appState: appState)
        }
        .frame(height: 520)
    }

    // MARK: - Workflow Page

    private var workflowPage: some View {
        VStack(spacing: 0) {
            if let workflow = appState.activeWorkflow {
                PageHeader(title: appState.displayName(for: workflow.type), onBack: { appState.resetCurrentWorkflow() }) {
                    Image(systemName: workflow.type.icon)
                        .font(.ui(12))
                        .foregroundStyle(.secondary)
                        .padding(.trailing, 4)
                }

                Divider().opacity(0.16)

                WorkflowActiveView(workflow: workflow, onStop: { appState.stopCurrentWorkflow() })
            }
        }
    }
}

// MARK: - Active Workflow

/// Recording, processing, result and error of the running mode; the same for all modes.
struct WorkflowActiveView: View {
    let workflow: any Workflow
    /// Ends the recording through the app state, which notes the field the text goes into.
    let onStop: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            switch workflow.phase {
            case .idle, .running:
                if workflow.isRecording {
                    recordingView
                } else {
                    processingView(message: runningMessage, tint: workflow.type.tint)
                }

            case .done(let text):
                autoPasteView(text: text, tint: workflow.type.tint)

            case .error(let message):
                errorView(message: message) {
                    workflow.reset()
                    workflow.start()
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 16)
    }

    /// Plain dictation only shows its message when the model prepares slowly; the AI
    /// modes say which step runs.
    private var runningMessage: String {
        guard case .running(let message) = workflow.phase, !message.isEmpty else {
            return String(localized: "Wird transkribiert \u{2026}")
        }
        switch workflow.type {
        case .tapTalk, .localTapTalk:
            return message == LocalTranscriptionService.slowPreparationMessage ? message : String(localized: "Wird transkribiert \u{2026}")
        default:
            return message
        }
    }

    private var recordingView: some View {
        VStack(spacing: 18) {
            WaveformView(audioLevel: workflow.audioLevel, isRecording: true, accentColor: workflow.type.tint)
                .frame(height: 44)
                .padding(.horizontal, 24)
                .padding(.top, 20)

            Button {
                onStop()
            } label: {
                Image(systemName: "stop.fill")
                    .font(.ui(17, .semibold))
                    .foregroundStyle(BlitztextTheme.onAccent)
                    .frame(width: 52, height: 52)
                    .background(SpeechBubbleShape().fill(workflow.type.tint))
                    .padding(.bottom, 6)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Aufnahme stoppen")

            Text("Aufnahme l\u{00E4}uft. Zum Stoppen klicken.")
                .font(.ui(11.5))
                .foregroundStyle(.secondary)
                .padding(.bottom, 8)
        }
    }
}

// MARK: - Shared Result / Error Views

private func processingView(message: String, tint: Color) -> some View {
    VStack(spacing: 14) {
        TypingIndicator(color: tint, dotColor: BlitztextTheme.onAccent, size: 44)
            .padding(.top, 24)
            .padding(.bottom, 6)
        Text(message)
            .font(.ui(12))
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 12)
            .padding(.bottom, 20)
    }
}

private func autoPasteView(text: String, tint: Color) -> some View {
    VStack(spacing: 12) {
        Image(systemName: "checkmark")
            .font(.ui(17, .bold))
            .foregroundStyle(BlitztextTheme.onAccent)
            .frame(width: 44, height: 44)
            .background(SpeechBubbleShape().fill(tint))
            .padding(.top, 20)
            .padding(.bottom, 6)

        Text("Eingef\u{00FC}gt")
            .font(.ui(14, .semibold))
            .foregroundStyle(.primary)

        Text(text)
            .font(.ui(12))
            .foregroundStyle(.primary)
            .lineLimit(4)
            .multilineTextAlignment(.leading)
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(MessageBubbleShape(radius: 16).fill(tint.opacity(0.14)))
            .padding(.leading, 32)
            .frame(maxWidth: .infinity, alignment: .trailing)
            .padding(.bottom, 8)
    }
}

private func errorView(message: String, onRetry: @escaping () -> Void) -> some View {
    VStack(spacing: 12) {
        Image(systemName: "exclamationmark")
            .font(.ui(17, .bold))
            .foregroundStyle(BlitztextTheme.danger)
            .frame(width: 44, height: 44)
            .background(SpeechBubbleShape().fill(BlitztextTheme.danger.opacity(0.14)))
            .padding(.top, 16)
            .padding(.bottom, 6)

        Text(message)
            .font(.ui(12))
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .lineLimit(nil)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 8)

        Button(action: onRetry) {
            Text("Nochmal versuchen")
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.filledAction)
        .padding(.top, 4)
    }
}

/// Shows its content at its own height and scrolls only when that is taller than
/// `maxHeight`, so a popover sized by its content stays on the screen.
private struct FittingScrollView<Content: View>: View {
    let maxHeight: CGFloat
    @ViewBuilder let content: Content

    @State private var contentHeight: CGFloat = 0

    var body: some View {
        if contentHeight > maxHeight {
            ScrollView(.vertical) {
                measured
            }
            .frame(height: maxHeight)
        } else {
            measured
        }
    }

    private var measured: some View {
        content
            .fixedSize(horizontal: false, vertical: true)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentHeight = $0 }
    }
}
