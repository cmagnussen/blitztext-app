import XCTest

/// Model downloads go out without the user's Hugging Face token (`HuggingFaceAccess`). No test
/// reaches the network: requests go to a stub.
final class HuggingFaceAccessTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("blitztext-test-hf-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
        StubProtocol.handler = nil
        StubProtocol.requests = []
    }

    // MARK: Environment and mirrors

    func testTokensLeaveTheEnvironmentAndMirrorsStay() {
        for name in HuggingFaceAccess.environmentVariables {
            setenv(name, "hf_from_another_tool", 1)
        }
        setenv("REGISTRY_URL", "https://models.example.internal", 1)
        defer { unsetenv("REGISTRY_URL") }
        HuggingFaceAccess.isolate()
        for name in HuggingFaceAccess.environmentVariables {
            XCTAssertNil(ProcessInfo.processInfo.environment[name], name)
        }
        XCTAssertTrue(HuggingFaceAccess.environmentVariables.contains("HF_TOKEN"))
        XCTAssertTrue(HuggingFaceAccess.environmentVariables.contains("HF_TOKEN_PATH"))
        // A mirror an administrator configured keeps working, for FluidAudio and Whisper.
        XCTAssertFalse(HuggingFaceAccess.environmentVariables.contains("REGISTRY_URL"))
        XCTAssertFalse(HuggingFaceAccess.environmentVariables.contains("MODEL_REGISTRY_URL"))
        XCTAssertFalse(HuggingFaceAccess.environmentVariables.contains("HF_ENDPOINT"))
        XCTAssertEqual(ProcessInfo.processInfo.environment["REGISTRY_URL"], "https://models.example.internal")
    }

    func testTheLibrariesGetAnEmptyToken() {
        // Empty, not nil: nil makes swift-transformers look in the environment and the
        // user's Hugging Face folder.
        XCTAssertEqual(HuggingFaceAccess.noToken, "")
    }

    func testEndpointIsHuggingFaceOrAConfiguredMirror() {
        XCTAssertEqual(HuggingFaceAccess.endpoint(environment: [:]), "https://huggingface.co")
        XCTAssertEqual(HuggingFaceAccess.endpoint(environment: ["HF_ENDPOINT": "https://hf.mirror.example/"]), "https://hf.mirror.example")
        XCTAssertEqual(HuggingFaceAccess.endpoint(environment: ["HF_ENDPOINT": "http://10.0.0.5:8080"]), "http://10.0.0.5:8080")
        XCTAssertEqual(HuggingFaceAccess.endpoint(environment: ["HF_ENDPOINT": "file:///etc"]), "https://huggingface.co")
        XCTAssertEqual(HuggingFaceAccess.endpoint(environment: ["HF_ENDPOINT": "not a url"]), "https://huggingface.co")
    }

    // MARK: Which tokenizer

    /// Every model WhisperKit can load gets the tokenizer WhisperKit would pick.
    func testTokenizerRepositoryMatchesWhisperKitsChoice() {
        let cases: [(Int, Int, String)] = [
            (51865, 384, "openai/whisper-tiny"), (51865, 512, "openai/whisper-base"),
            (51865, 768, "openai/whisper-small"), (51865, 1024, "openai/whisper-medium"),
            (51865, 1280, "openai/whisper-large-v2"),
            (51864, 384, "openai/whisper-tiny.en"), (51864, 512, "openai/whisper-base.en"),
            (51864, 768, "openai/whisper-small.en"), (51864, 1024, "openai/whisper-medium.en"),
            (51866, 1280, "openai/whisper-large-v3"),
            (51865, 999, "openai/whisper-base"), (12345, 768, "openai/whisper-base"),
        ]
        for (vocabulary, width, repository) in cases {
            XCTAssertEqual(HuggingFaceAccess.tokenizerRepository(vocabularySize: vocabulary, width: width), repository, "\(vocabulary) \(width)")
        }
    }

    // MARK: Local first, before WhisperKit's own download

    private var tokenizers: URL { folder.appendingPathComponent("tokenizers", isDirectory: true) }
    private var model: URL { folder.appendingPathComponent("openai_whisper-small_216MB", isDirectory: true) }
    private let repository = "openai/whisper-small"

    func testWhisperKitsSearchOrder() {
        let paths = HuggingFaceAccess.tokenizerSearchPaths(repository: repository, tokenizerFolder: tokenizers, modelFolder: model)
        XCTAssertEqual(paths.map(\.path), [
            tokenizers.path + "/models/openai/whisper-small",
            tokenizers.path,
            model.path,
            model.path + "/models/openai/whisper-small",
        ])
    }

    /// Offline: a usable tokenizer anywhere WhisperKit looks first (here in the model folder,
    /// without a tokenizer `config.json`) is used as it is, nothing is fetched.
    func testAUsableLocalTokenizerNeedsNoNetwork() async throws {
        try placeTokenizer(in: model)
        var checked: [URL] = []
        try await HuggingFaceAccess.ensureTokenizer(
            repository: repository, tokenizerFolder: tokenizers, modelFolder: model,
            isUsable: { checked.append($0); return true },
            fetch: { _ in XCTFail("fetched although a usable tokenizer is on disk") }
        )
        XCTAssertEqual(checked.map(\.path), [model.path])
    }

    func testAMissingTokenizerIsFetchedIntoTheFirstSearchPath() async throws {
        var fetchedInto: URL?
        try await HuggingFaceAccess.ensureTokenizer(
            repository: repository, tokenizerFolder: tokenizers, modelFolder: model,
            isUsable: { _ in true },
            fetch: { folder in fetchedInto = folder; try self.placeTokenizer(in: folder) }
        )
        XCTAssertEqual(fetchedInto?.path, tokenizers.path + "/models/openai/whisper-small")
    }

    /// The first tokenizer WhisperKit would find does not load: WhisperKit would download one
    /// itself, with the user's token. It is fetched anonymously into the first search path.
    func testAnUnusableTokenizerIsReplaced() async throws {
        try placeTokenizer(in: tokenizers)
        var fetched = 0
        try await HuggingFaceAccess.ensureTokenizer(
            repository: repository, tokenizerFolder: tokenizers, modelFolder: model,
            isUsable: { $0.path.hasSuffix("models/openai/whisper-small") },
            fetch: { folder in fetched += 1; try self.placeTokenizer(in: folder) }
        )
        XCTAssertEqual(fetched, 1)
    }

    /// No usable tokenizer and no network: Whisper does not load, rather than WhisperKit
    /// downloading one with the user's token.
    func testWithoutAUsableTokenizerLoadingStops() async throws {
        do {
            try await HuggingFaceAccess.ensureTokenizer(
                repository: repository, tokenizerFolder: tokenizers, modelFolder: model,
                isUsable: { _ in false },
                fetch: { _ in throw URLError(.notConnectedToInternet) }
            )
            XCTFail("expected an error")
        } catch HuggingFaceAccess.TokenizerError.unavailable {}

        do {
            try await HuggingFaceAccess.ensureTokenizer(
                repository: repository, tokenizerFolder: tokenizers, modelFolder: model,
                isUsable: { _ in false },
                fetch: { folder in try self.placeTokenizer(in: folder) }
            )
            XCTFail("expected an error")
        } catch HuggingFaceAccess.TokenizerError.unavailable {}
    }

    // MARK: Anonymous fetch

    func testTokenizerIsFetchedWithoutCredentials() async throws {
        StubProtocol.handler = { request in
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (response, Data(#"{"file": "\#(request.url!.lastPathComponent)"}"#.utf8))
        }
        let target = folder.appendingPathComponent("models/openai/whisper-small", isDirectory: true)
        try await HuggingFaceAccess.fetchTokenizer(repository: repository, into: target, session: stubSession())

        XCTAssertEqual(StubProtocol.requests.map { $0.url!.absoluteString }, HuggingFaceAccess.tokenizerFiles.map {
            "https://huggingface.co/openai/whisper-small/resolve/main/\($0)"
        })
        for request in StubProtocol.requests {
            XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
            XCTAssertNil(request.value(forHTTPHeaderField: "Cookie"))
        }
        for name in HuggingFaceAccess.tokenizerFiles {
            XCTAssertTrue(FileManager.default.fileExists(atPath: target.appendingPathComponent(name).path), name)
        }
    }

    func testAFailedFetchThrows() async throws {
        StubProtocol.handler = { request in
            let response = HTTPURLResponse(url: request.url!, statusCode: 401, httpVersion: nil, headerFields: nil)!
            return (response, Data(#"{"error": "unauthorized"}"#.utf8))
        }
        do {
            try await HuggingFaceAccess.fetchTokenizer(repository: repository, into: folder, session: stubSession())
            XCTFail("expected an error")
        } catch {}
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appendingPathComponent("tokenizer.json").path))
    }

    /// One deadline for all files together, not per request.
    func testTheWholeFetchHasOneDeadline() async throws {
        StubProtocol.handler = nil
        StubProtocol.hangs = true
        defer { StubProtocol.hangs = false }
        let started = Date()
        do {
            try await HuggingFaceAccess.fetchTokenizer(repository: repository, into: folder, session: stubSession(), deadline: .milliseconds(300))
            XCTFail("expected a timeout")
        } catch {
            XCTAssertEqual((error as? URLError)?.code, .timedOut)
        }
        XCTAssertLessThan(Date().timeIntervalSince(started), 5)
    }

    // MARK: Helpers

    private func placeTokenizer(in folder: URL) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: folder.appendingPathComponent("tokenizer.json"))
        try Data("{}".utf8).write(to: folder.appendingPathComponent("tokenizer_config.json"))
    }

    private func stubSession() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubProtocol.self]
        return URLSession(configuration: configuration)
    }

    private final class StubProtocol: URLProtocol {
        nonisolated(unsafe) static var handler: ((URLRequest) -> (HTTPURLResponse, Data))?
        nonisolated(unsafe) static var requests: [URLRequest] = []
        /// Never answers, like a stalled network.
        nonisolated(unsafe) static var hangs = false

        override class func canInit(with request: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

        override func startLoading() {
            Self.requests.append(request)
            if Self.hangs { return }
            guard let handler = Self.handler else {
                client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
                return
            }
            let (response, data) = handler(request)
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        }

        override func stopLoading() {}
    }
}
