import Foundation
import Security

enum WebhookError: LocalizedError {
    case endpoint(WebhookEndpoint.Problem)
    case rejected(String)
    case network(String)

    var errorDescription: String? {
        switch self {
        case .endpoint(let problem): return problem.message
        case .rejected(let message): return message
        case .network(let message): return "Webhook nicht erreichbar: \(message)"
        }
    }
}

/// Sends finished texts as JSON to the user's own webhook, e.g. an n8n workflow. What happens
/// there (filing, analysis) is up to that workflow. Off by default; nothing goes out unless the
/// user turned on the webhook and the kind of result (`WebhookSettings`).
enum WebhookService {
    /// A header the receiving end can check, in n8n with "Header Auth".
    static let tokenHeader = "X-Blitztext-Token"

    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.waitsForConnectivity = false
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.timeoutIntervalForRequest = 30
        configuration.timeoutIntervalForResource = 60
        return URLSession(configuration: configuration)
    }()

    static var appVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
    }

    static func send(_ payload: WebhookPayload) async throws {
        let url: URL
        switch WebhookEndpoint.validate(WebhookSecretStore.value(for: .address) ?? "") {
        case .success(let valid): url = valid
        case .failure(let problem): throw WebhookError.endpoint(problem)
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
        request.setValue("Blitztext/\(appVersion)", forHTTPHeaderField: "User-Agent")
        if let token = WebhookSecretStore.value(for: .token) {
            request.setValue(token, forHTTPHeaderField: tokenHeader)
        }
        request.httpBody = try payload.encodedJSON()

        let response: URLResponse
        do {
            (_, response) = try await session.data(for: request)
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch {
            throw WebhookError.network(error.localizedDescription)
        }
        guard let http = response as? HTTPURLResponse else {
            throw WebhookError.network("keine HTTP-Antwort")
        }
        if let problem = WebhookResponse.problem(forStatus: http.statusCode) {
            throw WebhookError.rejected(problem)
        }
    }
}

/// The webhook's address and token in the system Keychain, like the API keys (`APIKeyStore`).
/// Available after the first unlock, so a dictation finishing in the background can send.
enum WebhookSecretStore {
    enum Item: String, CaseIterable {
        case address
        case token
    }

    private static let service = "app.blitztext.webhook"

    static func value(for item: Item) -> String? {
        var query = baseQuery(item)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data,
              let value = String(data: data, encoding: .utf8),
              !value.isEmpty
        else { return nil }
        return value
    }

    /// Replaces the stored value in place; an empty value removes it.
    @discardableResult
    static func save(_ value: String, for item: Item) -> Bool {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            delete(item)
            return true
        }
        let data = Data(trimmed.utf8)
        let update = [kSecValueData as String: data]
        let status = SecItemUpdate(baseQuery(item) as CFDictionary, update as CFDictionary)
        guard status == errSecItemNotFound else { return status == errSecSuccess }
        var entry = baseQuery(item)
        entry[kSecValueData as String] = data
        entry[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        return SecItemAdd(entry as CFDictionary, nil) == errSecSuccess
    }

    static func delete(_ item: Item) {
        SecItemDelete(baseQuery(item) as CFDictionary)
    }

    static func deleteAll() {
        Item.allCases.forEach(delete)
    }

    private static func baseQuery(_ item: Item) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: item.rawValue,
        ]
    }
}
