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
            case .moreModes:
                moreModesPage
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
    /// The limit is the room below the menu bar icon on the screen the popover opens on.
    private var mainContentMaxHeight: CGFloat {
        max(160, appState.popoverHeightLimit - headerHeight - footerHeight)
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
                        title: L("Nach /Applications verschieben"),
                        detail: L("So startet Blitztext zuverl\u{00E4}ssig mit dem Mac und bekommt Updates."),
                        actionTitle: L("Pr\u{00FC}fen"),
                        action: { appState.openSettings(.general) }
                    )
                }

                if !appState.accessibilityPermissionGranted {
                    NoticeRow(
                        icon: "hand.raised.fill",
                        title: AccessibilityGrantTexts.menuTitle(appState.accessibilityStatus),
                        detail: AccessibilityGrantTexts.menuDetail(appState.accessibilityStatus),
                        actionTitle: L("\u{00D6}ffnen"),
                        action: { appState.requestAccessibilityPermission() }
                    )
                } else if appState.accessibilityStatus.showsPartial {
                    // 27.3 or later, granted for chosen apps only. One click hides it if
                    // pasting works after all.
                    NoticeRow(
                        icon: "hand.raised.fill",
                        title: AccessibilityGrantTexts.menuTitle(appState.accessibilityStatus),
                        detail: AccessibilityGrantTexts.menuDetail(appState.accessibilityStatus),
                        actionTitle: L("\u{00D6}ffnen"),
                        action: { appState.requestAccessibilityPermission() },
                        secondaryTitle: AccessibilityGrantTexts.dismissPartialShort,
                        secondaryAction: { appState.dismissPartialGrant() }
                    )
                }

                if appState.microphoneDenied {
                    NoticeRow(
                        icon: "mic.slash.fill",
                        title: L("Aufnehmen braucht das Mikrofon"),
                        detail: L("Blitztext ist in den Systemeinstellungen f\u{00FC}r das Mikrofon nicht erlaubt."),
                        tint: BlitztextTheme.danger,
                        actionTitle: L("\u{00D6}ffnen"),
                        action: {
                            MicrophonePermission.openSystemSettings()
                            // Back from System Settings, the notice follows the new state.
                            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { appState.refreshAccessibilityPermission() }
                        }
                    )
                }

                if appState.appSettings.showsWhisperSmallNotice {
                    whisperSmallNotice
                }

                if appState.offersTranscriptInstead, let last = appState.lastInsertion {
                    NoticeRow(
                        icon: "arrow.uturn.backward",
                        title: L("Wortgenau statt \(appState.displayName(for: last.mode))"),
                        detail: L("Ersetzt den eben eingef\u{00FC}gten Text durch dein w\u{00F6}rtliches Diktat."),
                        actionTitle: L("Ersetzen"),
                        action: { appState.insertTranscriptInstead() }
                    )
                }

                ForEach(appState.unfinishedRecordings) { item in
                    NoticeRow(
                        icon: "waveform.badge.exclamationmark",
                        title: L("Aufnahme ohne Text"),
                        detail: UnfinishedRecordings.label(for: item) + " " + L("Bleibt 24 Stunden gesichert."),
                        actionTitle: L("Transkribieren"),
                        action: { appState.transcribeUnfinished(item) },
                        secondaryTitle: L("L\u{00F6}schen"),
                        secondaryAction: { appState.deleteUnfinished(item) }
                    )
                }

                if let notice = appState.lastInsertionNotice {
                    NoticeRow(
                        icon: "doc.on.clipboard",
                        title: notice,
                        actionTitle: "OK",
                        action: { appState.lastInsertionNotice = nil }
                    )
                }

                switch appState.microphoneIssue {
                case .noInput:
                    NoticeRow(
                        icon: "mic.slash",
                        title: L("Kein Mikrofon gefunden"),
                        detail: L("Bei zugeklapptem MacBook ein Headset oder externes Mikrofon anschlie\u{00DF}en."),
                        tint: BlitztextTheme.danger,
                        actionTitle: L("Ton"),
                        action: { MicrophoneCheck.openSoundSettings() }
                    )
                case .quiet(let percent):
                    NoticeRow(
                        icon: "speaker.wave.1",
                        title: L("Mikrofon sehr leise eingestellt (\(percent) %)"),
                        detail: L("Dann gehen W\u{00F6}rter verloren. \u{201E}Lauter stellen\u{201C} setzt den Eingang auf \(Int(MicrophoneCheck.raisedVolume * 100)) %."),
                        actionTitle: L("Lauter stellen"),
                        action: { appState.raiseMicrophoneVolume() },
                        secondaryTitle: L("Ton"),
                        secondaryAction: { MicrophoneCheck.openSoundSettings() }
                    )
                case nil:
                    EmptyView()
                }

                // One shape for everything: a title and a card. The modes come last, their
                // number varies.
                section(L("Diktieren")) { dictationCard }

                if let entry = appState.history.entries.first {
                    section(L("Letzter Text")) { lastMessage(entry) }
                }

                section("Meeting") { meetingCard }

                section(L("Modi")) {
                    modeList
                        .glassPanel()
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 16)
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeader(title: title)
            content()
        }
    }

    /// The most used modes and a row to the others: the window keeps its height however
    /// many own modes there are (`ModeUsage.split`).
    private var modeList: some View {
        let modes = appState.mainPageModes
        return VStack(spacing: 0) {
            modeRows(modes.main)
            if !modes.more.isEmpty {
                modeDivider
                MoreModesRow(count: modes.more.count) {
                    appState.page = .moreModes
                }
            }
        }
        .padding(.vertical, 4)
    }

    private var modeDivider: some View {
        Divider().opacity(0.5).padding(.leading, 54).padding(.trailing, 12)
    }

    private func modeRows(_ modes: [WorkflowType]) -> some View {
        ForEach(Array(modes.enumerated()), id: \.element) { index, type in
            if index > 0 {
                modeDivider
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

    /// Once after the update that removed Whisper Small, for people who dictated with it.
    private var whisperSmallNotice: some View {
        let base = L("Whisper Small gibt es nicht mehr. Blitztext erkennt jetzt mit Parakeet Ultra, genauer und schneller.")
        let missing = !appState.selectedLocalModelIsInstalled && !appState.isDownloadingLocalModel
        let detail: String
        if let progress = appState.localModelDownloadProgress {
            detail = base.appendingSentence(L("Parakeet Ultra wird geladen (\(Int(progress * 100)) %)."))
        } else if missing {
            detail = base.appendingSentence(L("Parakeet Ultra ist noch nicht geladen."))
        } else {
            detail = base
        }
        return NoticeRow(
            icon: "waveform",
            title: L("Parakeet Ultra statt Whisper Small"),
            detail: detail,
            actionTitle: missing ? L("Laden") : "OK",
            action: {
                if missing {
                    appState.installSelectedLocalModel()
                } else {
                    appState.dismissWhisperSmallNotice()
                }
            },
            secondaryTitle: missing ? L("Sp\u{00E4}ter") : nil,
            secondaryAction: missing ? { appState.dismissWhisperSmallNotice() } : nil
        )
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
                        Text(meeting.isRecording ? "Meeting wird aufgenommen" : "Meeting wird ausgewertet")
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
                        Label(MeetingController.canRecordSystemAudio ? "Im Raum" : "Aufnehmen", systemImage: "person.3.fill")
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

            SpeechModelMenu(
                options: modelOptions,
                selected: appState.selectedLocalModelName,
                disabled: appState.isDownloadingLocalModel
            ) { appState.appSettings.selectedLocalTranscriptionModelName = $0 }

            if let progress = appState.localModelDownloadProgress {
                VStack(alignment: .leading, spacing: 4) {
                    ProgressView(value: progress)
                        .tint(BlitztextTheme.accent)
                    Text(appState.localModelDownloadStatusText ?? L("Modell wird geladen ..."))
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
        case .hold: return L("\(hotkey) halten und sprechen")
        default: return L("\(hotkey) dr\u{00FC}cken und sprechen")
        }
    }

    private var statusIsLocal: Bool {
        TextRewriter.runsLocally(engine: appState.appSettings.rewriteEngine) || !appState.isAIProviderReady
    }

    /// Where the speech and the AI modes run right now.
    private var aiStatusText: String {
        let engine = appState.appSettings.rewriteEngine
        if TextRewriter.runsLocally(engine: engine) {
            return L("Sprache und KI-Modi bleiben auf diesem Mac.")
        }
        if appState.isAIProviderReady, let provider = appState.aiProvider?.provider {
            return L("Sprache bleibt auf diesem Mac, KI-Modi \u{00FC}ber \(provider.displayName).")
        }
        return L("Sprache bleibt auf diesem Mac. KI-Modi brauchen Apple Intelligence oder einen API-Key.")
    }

    private func modePanelSubtitle(selectedModelInstalled: Bool) -> String {
        if appState.isDownloadingLocalModel {
            return appState.localModelDownloadStatusText ?? L("Lokales Modell wird geladen.")
        }
        if selectedModelInstalled {
            return L("Der Text landet direkt am Cursor.")
        }
        return L("\(appState.selectedLocalModelDisplayName) ist noch nicht installiert.")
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
                    Text(copiedLast ? "Kopiert" : "\(appState.displayName(for: entry.workflow)), \(Self.relativeTime(entry.createdAt))")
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

    /// In the UI language, so it changes with the language picker.
    private static var relativeFormatter: RelativeDateTimeFormatter {
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = UIText.locale
        formatter.unitsStyle = .full
        return formatter
    }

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
            .help("Sprachmemo oder WhatsApp-Sprachnachricht transkribieren. Du kannst Dateien auch auf das Blitztext-Symbol im Finder ziehen. Aufnahmen mit mehreren Personen wertet \u{201E}Meetings\u{201C} aus.")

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
            PageHeader(title: L("Verlauf"), onBack: { appState.page = .main })

            Divider().opacity(0.16)

            HistoryListView(appState: appState)
        }
        .frame(height: 520)
    }

    // MARK: - More Modes Page

    /// The modes the main page leaves out, in the order of the settings. A page of its own
    /// like "Verlauf", so the main page never changes its height.
    private var moreModesPage: some View {
        VStack(spacing: 0) {
            PageHeader(title: L("Weitere Modi"), onBack: { appState.page = .main })

            Divider().opacity(0.16)

            FittingScrollView(maxHeight: max(160, appState.popoverHeightLimit - 60)) {
                VStack(spacing: 0) {
                    modeRows(appState.mainPageModes.more)
                }
                .padding(.vertical, 4)
                .glassPanel()
                .padding(16)
            }
        }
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

// MARK: - More Modes Row

/// The last row of the mode list: leads to the modes the main page leaves out.
struct MoreModesRow: View {
    let count: Int
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(alignment: .center, spacing: 12) {
                Image(systemName: "ellipsis")
                    .font(.ui(12, .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 26, height: 26)
                    .background(Circle().fill(BlitztextTheme.inset))

                Text("Weitere Modi")
                    .font(.ui(13.5, .semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)

                Spacer(minLength: 6)

                Text("\(count)")
                    .font(.ui(12.5))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()

                Image(systemName: "chevron.right")
                    .font(.ui(11, .semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(isHovered ? Color.primary.opacity(0.05) : Color.clear)
            )
            .padding(.horizontal, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(count == 1 ? "Ein weiterer Modus" : "\(count) weitere Modi")
        .accessibilityLabel("Weitere Modi, \(count)")
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.12)) {
                isHovered = hovering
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
            return L("Wird transkribiert \u{2026}")
        }
        switch workflow.type {
        case .tapTalk, .localTapTalk:
            return message == LocalTranscriptionService.slowPreparationMessage ? message : L("Wird transkribiert \u{2026}")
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

/// The speech model choice on the main page: the chosen model, and on a click every model
/// with bars for accuracy and speed and a star on the one recommended for this Mac. A plain
/// pop-up menu cannot draw bars, so the list opens inside the card.
struct SpeechModelMenu: View {
    let options: [LocalTranscriptionModel]
    let selected: String
    var disabled = false
    let select: (String) -> Void

    /// Snapshots draw the list open.
    static var debugStartsOpen = false
    @State private var isOpen = SpeechModelMenu.debugStartsOpen

    private static let barWidth: CGFloat = 46

    private var selectedModel: LocalTranscriptionModel? {
        options.first { $0.id == LocalTranscriptionService.normalizedModelName(selected) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                withAnimation(.easeInOut(duration: 0.15)) { isOpen.toggle() }
            } label: {
                HStack(spacing: 8) {
                    Text("Modell")
                        .font(.ui(12))
                        .foregroundStyle(.secondary)
                    Text(selectedModel?.displayName ?? LocalTranscriptionModel.displayName(for: selected))
                        .font(.ui(12, .medium))
                        .lineLimit(1)
                    if selectedModel?.isRecommended == true {
                        recommendationStar
                    }
                    Spacer(minLength: 4)
                    Image(systemName: isOpen ? "chevron.up" : "chevron.down")
                        .font(.ui(10, .semibold))
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(BlitztextTheme.inset, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(disabled)
            .accessibilityLabel("Modell: \(selectedModel?.displayName ?? selected)")
            .accessibilityHint(isOpen ? "Liste schlie\u{00DF}en" : "Alle Modelle zeigen")

            if isOpen && !disabled {
                list
            }
        }
    }

    private var list: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 10) {
                Spacer(minLength: 0)
                columnTitle(L("Genauigkeit"))
                columnTitle(L("Tempo"))
            }
            .padding(.horizontal, 8)

            ForEach(options) { model in
                row(model)
            }

            if options.contains(where: { $0.id != ParakeetTranscriber.modelName }) {
                Text(SpeechModelRecommendation.meetingNote)
                    .font(.ui(10.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 8)
                    .padding(.top, 6)
            }
        }
    }

    private func columnTitle(_ title: String) -> some View {
        Text(title)
            .font(.ui(9.5))
            .foregroundStyle(.secondary)
            .frame(width: Self.barWidth, alignment: .leading)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
    }

    private func row(_ model: LocalTranscriptionModel) -> some View {
        let isSelected = model.id == LocalTranscriptionService.normalizedModelName(selected)
        let rating = model.rating
        return Button {
            select(model.id)
            withAnimation(.easeInOut(duration: 0.15)) { isOpen = false }
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "checkmark")
                    .font(.ui(10, .bold))
                    .foregroundStyle(BlitztextTheme.accent)
                    .opacity(isSelected ? 1 : 0)
                    .frame(width: 12)
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 5) {
                        Text(model.displayName)
                            .font(.ui(12, isSelected ? .semibold : .regular))
                            .lineLimit(1)
                        if model.isRecommended {
                            recommendationStar
                        }
                    }
                    if let note = note(for: model) {
                        Text(note)
                            .font(.ui(10))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 4)
                bar(rating?.accuracy)
                bar(rating?.speed)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(isSelected ? BlitztextTheme.tonal : .clear, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText(model, rating: rating))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func note(for model: LocalTranscriptionModel) -> String? {
        switch (model.isRecommended, model.isInstalled) {
        case (true, true): return SpeechModelRecommendation.label
        case (true, false): return L("\(SpeechModelRecommendation.label), nicht installiert")
        case (false, false): return L("Nicht installiert")
        case (false, true): return nil
        }
    }

    private var recommendationStar: some View {
        Image(systemName: "star.fill")
            .font(.ui(9.5))
            .foregroundStyle(BlitztextTheme.accent)
            .help(SpeechModelRecommendation.label)
            .accessibilityLabel(SpeechModelRecommendation.label)
    }

    @ViewBuilder
    private func bar(_ value: Double?) -> some View {
        ZStack(alignment: .leading) {
            Capsule().fill(BlitztextTheme.inset)
            if let value {
                Capsule()
                    .fill(BlitztextTheme.accent)
                    .frame(width: Self.barWidth * min(max(value, 0), 1))
            }
        }
        .frame(width: Self.barWidth, height: 4)
    }

    private func accessibilityText(_ model: LocalTranscriptionModel, rating: LocalModelRating?) -> String {
        var parts = [model.displayName]
        if let note = note(for: model) { parts.append(note) }
        if let rating {
            parts.append(L("Genauigkeit \(Int((rating.accuracy * 10).rounded())) von 10"))
            parts.append(L("Tempo \(Int((rating.speed * 10).rounded())) von 10"))
        }
        return parts.joined(separator: ", ")
    }
}
