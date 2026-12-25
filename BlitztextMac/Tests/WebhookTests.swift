import XCTest

final class WebhookTests: XCTestCase {
    private struct StoredSettings: Decodable {
        var app: AppSettings
    }

    // MARK: Sources

    func testWordForWordModesCountAsDictation() {
        XCTAssertEqual(WebhookSource(mode: .tapTalk), .dictation)
        XCTAssertEqual(WebhookSource(mode: .localTapTalk), .dictation)
    }

    func testWritingModesAndOwnModesCountAsWritingMode() {
        XCTAssertEqual(WebhookSource(mode: .textImprover), .writingMode)
        XCTAssertEqual(WebhookSource(mode: .dampfAblassen), .writingMode)
        XCTAssertEqual(WebhookSource(mode: .emojiText), .writingMode)
        XCTAssertEqual(WebhookSource(mode: .custom("custom-example")), .writingMode)
    }

    // MARK: Settings

    func testWebhookIsOffByDefaultAndSendsNothing() {
        let settings = AppSettings().webhook
        XCTAssertFalse(settings.isEnabled)
        for source in WebhookSource.allCases {
            XCTAssertFalse(settings.sendsAutomatically(source))
        }
    }

    func testOnlyChosenSourcesAreSentWhileEnabled() {
        var settings = WebhookSettings(isEnabled: true, sources: [.audioFile])
        XCTAssertTrue(settings.sendsAutomatically(.audioFile))
        XCTAssertFalse(settings.sendsAutomatically(.dictation))
        settings.isEnabled = false
        XCTAssertFalse(settings.sendsAutomatically(.audioFile))
    }

    func testOlderSettingsWithoutWebhookDecodeAsOff() throws {
        let json = #"{"app":{"hotkeyMode":"toggle"}}"#
        let decoded = try JSONDecoder().decode(StoredSettings.self, from: Data(json.utf8)).app
        XCTAssertEqual(decoded.hotkeyMode, .toggle)
        XCTAssertEqual(decoded.webhook, .default)
    }

    func testSettingsRoundTripAndSkipUnknownSources() throws {
        var settings = AppSettings()
        settings.webhook = WebhookSettings(isEnabled: true, sources: [.dictation, .audioFile])
        let decoded = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(settings))
        XCTAssertEqual(decoded.webhook, settings.webhook)

        let future = #"{"isEnabled":true,"sources":["audioFile","somethingNew"]}"#
        let fromNewerVersion = try JSONDecoder().decode(WebhookSettings.self, from: Data(future.utf8))
        XCTAssertEqual(fromNewerVersion.sources, [.audioFile])
    }

    // MARK: Address

    func testHTTPSIsAcceptedAndTrimmed() {
        let url = URL(string: "https://n8n.example.com/webhook/abc")!
        XCTAssertEqual(WebhookEndpoint.validate("https://n8n.example.com/webhook/abc"), .success(url))
        XCTAssertEqual(WebhookEndpoint.validate("  https://n8n.example.com/webhook/abc \n"), .success(url))
    }

    func testPlainHTTPOnlyToThisMac() {
        XCTAssertEqual(
            WebhookEndpoint.validate("http://localhost:5678/webhook/abc"),
            .success(URL(string: "http://localhost:5678/webhook/abc")!)
        )
        XCTAssertEqual(
            WebhookEndpoint.validate("http://127.0.0.1:5678/webhook/abc"),
            .success(URL(string: "http://127.0.0.1:5678/webhook/abc")!)
        )
        XCTAssertEqual(WebhookEndpoint.validate("http://n8n.example.com/webhook/abc"), .failure(.insecure))
    }

    func testMalformedAddresses() {
        XCTAssertEqual(WebhookEndpoint.validate(""), .failure(.empty))
        XCTAssertEqual(WebhookEndpoint.validate("n8n.example.com/webhook"), .failure(.malformed))
        XCTAssertEqual(WebhookEndpoint.validate("ftp://n8n.example.com/x"), .failure(.malformed))
        XCTAssertEqual(WebhookEndpoint.validate("https://"), .failure(.malformed))
    }

    func testRecognizesN8nTestAddresses() {
        XCTAssertTrue(WebhookEndpoint.isN8nTestURL(URL(string: "https://n8n.example.com/webhook-test/abc")!))
        XCTAssertFalse(WebhookEndpoint.isN8nTestURL(URL(string: "https://n8n.example.com/webhook/abc")!))
    }

    // MARK: Response

    func testResponseStatusIsExplained() {
        XCTAssertNil(WebhookResponse.problem(forStatus: 200))
        XCTAssertNil(WebhookResponse.problem(forStatus: 204))
        XCTAssertTrue(WebhookResponse.problem(forStatus: 401)?.contains("Token") == true)
        XCTAssertTrue(WebhookResponse.problem(forStatus: 403)?.contains("Token") == true)
        XCTAssertTrue(WebhookResponse.problem(forStatus: 404)?.contains("404") == true)
        XCTAssertTrue(WebhookResponse.problem(forStatus: 500)?.contains("500") == true)
    }

    // MARK: Payload

    func testPayloadCarriesTheTextAndWhereItCameFrom() throws {
        let id = UUID(uuidString: "11111111-2222-3333-4444-555555555555")!
        let payload = WebhookPayload(
            id: id,
            source: .audioFile,
            mode: .textImprover,
            modeName: "Blitztext+",
            createdAt: Date(timeIntervalSince1970: 0),
            text: "Hallo Welt.",
            title: "Sprachmemo.m4a",
            appVersion: "1.20.1"
        )
        let json = try JSONSerialization.jsonObject(with: payload.encodedJSON()) as? [String: Any]
        XCTAssertEqual(json?["schema"] as? String, WebhookPayload.schemaVersion)
        XCTAssertEqual(json?["id"] as? String, id.uuidString)
        XCTAssertEqual(json?["source"] as? String, "audioFile")
        XCTAssertEqual(json?["mode"] as? String, "textImprover")
        XCTAssertEqual(json?["modeName"] as? String, "Blitztext+")
        XCTAssertEqual(json?["createdAt"] as? String, "1970-01-01T00:00:00Z")
        XCTAssertEqual(json?["text"] as? String, "Hallo Welt.")
        XCTAssertEqual(json?["title"] as? String, "Sprachmemo.m4a")
        XCTAssertEqual((json?["app"] as? [String: String])?["version"], "1.20.1")
        XCTAssertEqual(json?["isTest"] as? Bool, false)
    }

    func testPayloadLeavesOutAMissingTitle() throws {
        let payload = WebhookPayload(source: .dictation, mode: .tapTalk, modeName: "Blitztext", text: "Hallo.", title: nil, appVersion: "dev")
        let json = try JSONSerialization.jsonObject(with: payload.encodedJSON()) as? [String: Any]
        XCTAssertNil(json?["title"])
    }

    func testTestMessageIsMarked() {
        XCTAssertTrue(WebhookPayload.test(appVersion: "dev").isTest)
    }
}
