import Foundation

// MARK: - Sources

/// Which kind of result may go to the webhook, chosen one by one: a voice memo may belong in a
/// knowledge base while a quick dictation into a chat does not. Meetings never go to the
/// webhook, as they never go to a provider on the internet.
/// Foundation only, so the tests compile it.
enum WebhookSource: String, Codable, CaseIterable, Identifiable {
    /// Blitztext and Blitztext Lokal: the text word for word.
    case dictation
    /// Blitztext+, $%&!, :) and own modes.
    case writingMode
    /// "Audiodatei auswerten": voice memos and voice messages.
    case audioFile

    var id: String { rawValue }

    init(mode: WorkflowType) {
        switch mode {
        case .tapTalk, .localTapTalk: self = .dictation
        case .textImprover, .dampfAblassen, .emojiText, .custom: self = .writingMode
        }
    }

    /// The switch in the settings.
    var settingsTitle: String {
        switch self {
        case .dictation: return "Diktate (Blitztext, Blitztext Lokal)"
        case .writingMode: return "KI-Modi (Blitztext+, $%&!, :) und eigene Modi)"
        case .audioFile: return "Audiodateien und Sprachnachrichten"
        }
    }
}

// MARK: - Settings

/// Whether and for what the webhook is used. Its address and token are not stored here but in
/// the Keychain (`WebhookSecretStore`): an n8n webhook address is a secret of its own.
struct WebhookSettings: Codable, Equatable {
    var isEnabled: Bool
    var sources: Set<WebhookSource>

    static let `default` = WebhookSettings(isEnabled: false, sources: [.audioFile])

    init(isEnabled: Bool, sources: Set<WebhookSource>) {
        self.isEnabled = isEnabled
        self.sources = sources
    }

    func sendsAutomatically(_ source: WebhookSource) -> Bool {
        isEnabled && sources.contains(source)
    }

    private enum CodingKeys: String, CodingKey {
        case isEnabled
        case sources
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        isEnabled = try container.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? Self.default.isEnabled
        // Read as strings: a source from a newer version must not break the settings.
        if let raw = try container.decodeIfPresent([String].self, forKey: .sources) {
            sources = Set(raw.compactMap(WebhookSource.init(rawValue:)))
        } else {
            sources = Self.default.sources
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(isEnabled, forKey: .isEnabled)
        // Sorted, so the settings file looks the same after every save.
        try container.encode(sources.map(\.rawValue).sorted(), forKey: .sources)
    }
}

// MARK: - Address

enum WebhookEndpoint {
    enum Problem: Error, Equatable {
        case empty
        case malformed
        case insecure

        var message: String {
            switch self {
            case .empty: return "Keine Webhook-Adresse hinterlegt."
            case .malformed: return "Das ist keine gültige Webhook-Adresse (https://…)."
            case .insecure: return "Unverschlüsseltes http geht nur an diesen Mac (localhost). Bitte https verwenden."
            }
        }
    }

    private static let loopbackHosts: Set<String> = ["localhost", "127.0.0.1", "::1", "[::1]"]

    /// Texts are private: over the network only encrypted, plain http only to this Mac.
    static func validate(_ raw: String) -> Result<URL, Problem> {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .failure(.empty) }
        guard let components = URLComponents(string: trimmed),
              let scheme = components.scheme?.lowercased(),
              let host = components.host?.lowercased(), !host.isEmpty,
              let url = components.url
        else { return .failure(.malformed) }
        switch scheme {
        case "https":
            return .success(url)
        case "http":
            return loopbackHosts.contains(host) ? .success(url) : .failure(.insecure)
        default:
            return .failure(.malformed)
        }
    }

    /// n8n test addresses take requests only while the editor waits for a test event.
    static func isN8nTestURL(_ url: URL) -> Bool {
        url.path.contains("/webhook-test/")
    }
}

// MARK: - Response

enum WebhookResponse {
    /// A readable message for the HTTP status, nil on success.
    static func problem(forStatus status: Int) -> String? {
        switch status {
        case 200..<300:
            return nil
        case 401, 403:
            return "Zugriff verweigert (HTTP \(status)). Token in Blitztext und beim Webhook prüfen."
        case 404:
            return "Webhook nicht gefunden (HTTP 404). Ist der Workflow aktiv? n8n-Test-Adressen gehen nur, solange der Editor wartet."
        case 500..<600:
            return "Der Webhook hat mit einem Fehler geantwortet (HTTP \(status))."
        default:
            return "Unerwartete Antwort vom Webhook (HTTP \(status))."
        }
    }
}

// MARK: - Payload

/// What Blitztext sends. The field names are a contract with the user's workflows: only add
/// fields, never rename them; otherwise count up `schemaVersion`.
struct WebhookPayload: Encodable, Equatable {
    static let schemaVersion = "blitztext.text.v1"

    struct AppInfo: Encodable, Equatable {
        let name: String
        let version: String
    }

    let schema: String
    let id: String
    let source: WebhookSource
    /// The mode's raw value, e.g. "tapTalk", "textImprover" or "custom-<UUID>".
    let mode: String
    /// The mode's name as the menu shows it.
    let modeName: String
    let createdAt: Date
    let text: String
    /// For audio files: the file's name. Missing for dictations.
    let title: String?
    let app: AppInfo
    let isTest: Bool

    init(
        id: UUID = UUID(),
        source: WebhookSource,
        mode: WorkflowType,
        modeName: String,
        createdAt: Date = Date(),
        text: String,
        title: String?,
        appVersion: String,
        isTest: Bool = false
    ) {
        self.schema = Self.schemaVersion
        self.id = id.uuidString
        self.source = source
        self.mode = mode.rawValue
        self.modeName = modeName
        self.createdAt = createdAt
        self.text = text
        self.title = title
        self.app = AppInfo(name: "Blitztext", version: appVersion)
        self.isTest = isTest
    }

    /// From the settings: the workflow can tell it by `isTest` and drop it.
    static func test(appVersion: String) -> WebhookPayload {
        WebhookPayload(
            source: .audioFile,
            mode: .tapTalk,
            modeName: "Blitztext",
            text: "Testnachricht von Blitztext. Wenn du das siehst, kommt der Webhook an.",
            title: "blitztext-test.m4a",
            appVersion: appVersion,
            isTest: true
        )
    }

    func encodedJSON() throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(self)
    }
}
