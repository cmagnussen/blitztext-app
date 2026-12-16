import SwiftUI

/// The speech models on this Mac with their size, under Settings > Modelle > Spracherkennung.
/// Whisper and Cohere Nano can be removed ("Entfernen" as on the iPhone), Parakeet stays.
/// Removing asks inline first, like "Blitztext von diesem Mac entfernen".
struct InstalledSpeechModelsView: View {
    @Bindable var appState: AppState
    /// The model whose removal waits for a confirmation.
    @State private var confirming: String?
    /// Bytes on disk per model id, measured off the main thread.
    @State private var sizes: [String: Int64] = [:]

    private var models: [LocalTranscriptionModel] {
        LocalTranscriptionService.installedModels()
    }

    var body: some View {
        let models = models
        if !models.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("Auf diesem Mac")
                    .font(.ui(12, .semibold))
                    .foregroundStyle(.secondary)

                ForEach(models) { model in
                    row(model, sameNameAsAnother: models.filter { $0.displayName == model.displayName }.count > 1)
                }

                if let error = appState.localModelRemovalErrorText {
                    Text(error)
                        .font(.ui(12))
                        .foregroundStyle(BlitztextTheme.danger)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .task(id: models.map(\.id)) {
                sizes = await Self.measure(models)
            }
        }
    }

    @ViewBuilder
    private func row(_ model: LocalTranscriptionModel, sameNameAsAnother: Bool) -> some View {
        let block = appState.removalBlock(for: model.id)
        let removing = appState.removingLocalModelName == model.id
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(label(model, sameNameAsAnother: sameNameAsAnother))
                        .font(.ui(12, .medium))
                    Text(detail(model))
                        .font(.ui(11))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if removing {
                    ProgressView()
                        .controlSize(.small)
                } else if block != .isDefault, confirming != model.id {
                    Button("Entfernen \u{2026}") {
                        confirming = model.id
                    }
                    .buttonStyle(SubtleButtonStyle())
                    .disabled(block != nil)
                    .help(block?.message(parakeet: ParakeetTranscriber.displayName) ?? "")
                }
            }

            if confirming == model.id, !removing {
                Text(SpeechModelRemoval.confirmation(
                    displayName: model.displayName,
                    bytes: sizes[model.id],
                    isSelected: appState.isSelectedLocalModel(model.id),
                    parakeet: ParakeetTranscriber.displayName
                ))
                .font(.ui(12))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

                HStack(spacing: 8) {
                    Button("Abbrechen") {
                        confirming = nil
                    }
                    .buttonStyle(SubtleButtonStyle())

                    Button("\(model.displayName) entfernen") {
                        confirming = nil
                        appState.removeLocalModel(model.id)
                    }
                    .buttonStyle(SubtleButtonStyle())
                    .foregroundStyle(BlitztextTheme.danger)
                    .disabled(block != nil)
                }
            }

            if let block, block != .isDefault, confirming == model.id || block == .needsParakeet {
                Text(block.message(parakeet: ParakeetTranscriber.displayName))
                    .font(.ui(11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .onChange(of: block) { _, newBlock in
            // A dictation or download that starts meanwhile closes the question.
            if newBlock != nil, confirming == model.id { confirming = nil }
        }
    }

    /// Both builds of Whisper Large v3 Turbo share one name; on a Mac with both, the one
    /// dictation does not use gets a note.
    private func label(_ model: LocalTranscriptionModel, sameNameAsAnother: Bool) -> String {
        guard sameNameAsAnother, model.id != appState.selectedLocalModelName,
              LocalTranscriptionService.turboModelNames.contains(model.id) else { return model.displayName }
        return "\(model.displayName) (zweiter Build)"
    }

    private func detail(_ model: LocalTranscriptionModel) -> String {
        var parts: [String] = []
        if let bytes = sizes[model.id] {
            parts.append(SpeechModelRemoval.formattedSize(bytes))
        }
        if appState.isSelectedLocalModel(model.id) {
            parts.append(L("in Gebrauch"))
        }
        if model.isParakeet {
            parts.append(L("Standardmodell"))
        }
        return parts.isEmpty ? " " : parts.joined(separator: ", ")
    }

    private static func measure(_ models: [LocalTranscriptionModel]) async -> [String: Int64] {
        await Task.detached(priority: .utility) {
            var result: [String: Int64] = [:]
            for model in models {
                let folders = model.isParakeet ? [model.url] : LocalTranscriptionService.removableFolders(for: model.id)
                if let bytes = SpeechModelRemoval.size(of: folders) {
                    result[model.id] = bytes
                }
            }
            return result
        }.value
    }
}
