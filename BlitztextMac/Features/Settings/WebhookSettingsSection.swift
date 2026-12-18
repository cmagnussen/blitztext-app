import SwiftUI

/// "Webhook" in Allgemein: finished texts as JSON to an address of the user's own, e.g. an n8n
/// workflow that files voice memos in a knowledge base. Address and token live in the Keychain
/// (`WebhookSecretStore`), not in the settings file.
struct WebhookSettingsSection: View {
    @Bindable var appState: AppState

    private enum TestState: Equatable {
        case idle
        case sending
        case ok
        case failed(String)
    }

    @State private var addressInput = ""
    @State private var tokenInput = ""
    @State private var addressProblem: String?
    @State private var testState: TestState = .idle
    /// Counts up after a save or delete, so the stored state is read again.
    @State private var revision = 0

    var body: some View {
        SettingsSection(title: "Webhook", isBeta: true) {
            Toggle("Fertige Texte an einen Webhook senden", isOn: $appState.appSettings.webhook.isEnabled)
                .toggleStyle(.trailingSwitch)

            Text("Schickt den Text als JSON an eine Adresse, die du festlegst, zum Beispiel einen n8n-Workflow. Meetings gehen nie an den Webhook.")
                .font(.ui(12))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if appState.appSettings.webhook.isEnabled {
                fields
            }
        }
    }

    @ViewBuilder
    private var fields: some View {
        let storedAddress = stored(.address)

        HStack(spacing: 8) {
            SecureField(storedAddress.map(Self.maskedAddress) ?? "https://n8n.example.com/webhook/…", text: $addressInput)
                .textFieldStyle(.roundedBorder)
                .font(.ui(11.5))
            Button("Sichern") { saveAddress() }
                .buttonStyle(SubtleButtonStyle())
                .disabled(addressInput.trimmingCharacters(in: .whitespaces).isEmpty)
        }

        if let addressProblem {
            Text(addressProblem)
                .font(.ui(12))
                .foregroundStyle(BlitztextTheme.danger)
                .fixedSize(horizontal: false, vertical: true)
        } else if let address = storedAddress, let url = try? WebhookEndpoint.validate(address).get(),
                  WebhookEndpoint.isN8nTestURL(url) {
            Label(
                "Das ist eine n8n-Test-Adresse: Sie nimmt nur etwas an, solange der Editor auf ein Test-Event wartet. Für den Alltag die Produktions-Adresse (…/webhook/…) nehmen und den Workflow aktivieren.",
                systemImage: "exclamationmark.triangle.fill"
            )
            .font(.ui(12))
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        }

        HStack(spacing: 8) {
            SecureField(stored(.token) == nil ? "Token (optional)" : "Token gespeichert ••••••••", text: $tokenInput)
                .textFieldStyle(.roundedBorder)
                .font(.ui(11.5))
            Button("Sichern") { saveToken() }
                .buttonStyle(SubtleButtonStyle())
                .disabled(tokenInput.trimmingCharacters(in: .whitespaces).isEmpty)
        }

        Text("Das Token geht als Header \(WebhookService.tokenHeader) mit. In n8n am Webhook „Header Auth“ mit diesem Namen und Wert einstellen.")
            .font(.ui(12))
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)

        if storedAddress != nil || stored(.token) != nil {
            Button("Adresse und Token entfernen") {
                WebhookSecretStore.deleteAll()
                revision += 1
                testState = .idle
            }
            .buttonStyle(.plain)
            .font(.ui(10.5, .medium))
            .foregroundStyle(BlitztextTheme.danger)
        }

        VStack(alignment: .leading, spacing: 6) {
            Text("Automatisch senden")
                .font(.ui(12))
                .foregroundStyle(.secondary)
            ForEach(WebhookSource.allCases) { source in
                Toggle(source.settingsTitle, isOn: sourceBinding(source))
                    .toggleStyle(.trailingSwitch)
            }
        }

        HStack(spacing: 8) {
            Button("Testnachricht senden") { sendTest() }
                .buttonStyle(SubtleButtonStyle())
                .disabled(testState == .sending || storedAddress == nil)
            switch testState {
            case .idle: EmptyView()
            case .sending: ProgressView().controlSize(.small)
            case .ok: Label("Angekommen", systemImage: "checkmark.circle.fill").foregroundStyle(BlitztextTheme.ready)
            case .failed: Image(systemName: "xmark.octagon.fill").foregroundStyle(BlitztextTheme.danger)
            }
        }
        .font(.ui(10.5, .medium))

        if case .failed(let message) = testState {
            Text(message)
                .font(.ui(12))
                .foregroundStyle(BlitztextTheme.danger)
                .fixedSize(horizontal: false, vertical: true)
        } else if let message = appState.lastWebhookFailure {
            Text("Letzter Versand ging nicht: \(message)")
                .font(.ui(12))
                .foregroundStyle(BlitztextTheme.danger)
                .fixedSize(horizontal: false, vertical: true)
        }

        Label {
            Text("Was du hier auswählst, verlässt deinen Mac als Klartext und geht an diese Adresse, auch wenn Spracherkennung und KI-Modi lokal laufen. Adresse und Token liegen im Schlüsselbund dieses Macs.")
                .fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: "arrow.up.forward.circle.fill")
                .foregroundStyle(BlitztextTheme.accent)
        }
        .font(.ui(12))
        .foregroundStyle(.secondary)
    }

    // MARK: - Helpers

    private func stored(_ item: WebhookSecretStore.Item) -> String? {
        _ = revision
        return WebhookSecretStore.value(for: item)
    }

    /// Only the host of the stored address, "n8n.example.com/…": the path can work as a secret.
    private static func maskedAddress(_ value: String) -> String {
        guard let host = URL(string: value)?.host, !host.isEmpty else { return "Adresse gespeichert ••••••••" }
        return "\(host)/… gespeichert"
    }

    private func sourceBinding(_ source: WebhookSource) -> Binding<Bool> {
        Binding(
            get: { appState.appSettings.webhook.sources.contains(source) },
            set: { isOn in
                if isOn {
                    appState.appSettings.webhook.sources.insert(source)
                } else {
                    appState.appSettings.webhook.sources.remove(source)
                }
            }
        )
    }

    private func saveAddress() {
        switch WebhookEndpoint.validate(addressInput) {
        case .success(let url):
            guard WebhookSecretStore.save(url.absoluteString, for: .address) else {
                addressProblem = "Die Adresse konnte nicht im Schlüsselbund gespeichert werden."
                return
            }
            addressInput = ""
            addressProblem = nil
            revision += 1
            testState = .idle
        case .failure(let problem):
            addressProblem = problem.message
        }
    }

    private func saveToken() {
        guard WebhookSecretStore.save(tokenInput, for: .token) else {
            testState = .failed("Das Token konnte nicht im Schlüsselbund gespeichert werden.")
            return
        }
        tokenInput = ""
        revision += 1
        testState = .idle
    }

    private func sendTest() {
        testState = .sending
        Task {
            do {
                try await WebhookService.send(.test(appVersion: WebhookService.appVersion))
                testState = .ok
            } catch {
                testState = .failed(error.localizedDescription)
            }
        }
    }
}
