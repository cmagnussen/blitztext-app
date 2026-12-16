import Foundation

/// Downloads the pinned files of Cohere Transcribe 2 Nano (`CohereNanoFiles`) into a
/// `CohereNanoInstall`, for both apps: each file into the staging folder, accepted only with
/// its size and SHA-256, and only a complete, verified model moves into place. A file the
/// previous export has with the same bytes (the weights) is copied from the installed
/// previous model instead (on APFS a clone, no extra space) and checked like a download.
///
/// Anonymous: plain URLSession, no token, no cookie (`HuggingFaceAccess`). The registry
/// address is FluidAudio's (`ModelRegistry.baseURL`), so a mirror set for the other models
/// applies here too; the caller passes it, so this file needs Foundation only.
enum CohereNanoDownload {
    enum Failure: LocalizedError, Equatable {
        case fileMismatch(String)
        case httpStatus(Int)

        var errorDescription: String? {
            switch self {
            case .fileMismatch(let name):
                L("Eine Modelldatei kam nicht so an wie erwartet (\(name)). Bitte erneut laden.")
            case .httpStatus(let code):
                L("Der Server hat den Download abgelehnt (HTTP \(code)).")
            }
        }
    }

    /// Fetches what is missing and moves the model into place. Does nothing when the pinned
    /// export is complete. `progress` goes from 0 to 1 over the bytes of all files.
    static func run(
        into install: CohereNanoInstall,
        registry: String,
        progress: @escaping @Sendable (Double) -> Void
    ) async throws {
        guard install.installed != .current else { return }
        let fileManager = FileManager.default
        let staging = install.stagingDirectory
        try fileManager.createDirectory(at: staging, withIntermediateDirectories: true)
        let total = CohereNanoFiles.totalBytes
        var done: Int64 = 0
        for file in CohereNanoFiles.files {
            try Task.checkCancellation()
            let target = staging.appendingPathComponent(file.path)
            // Kept from an interrupted download: only a file that still matches counts.
            var existing = CohereNanoFiles.size(of: target) ?? 0
            if existing == file.size, CohereNanoFiles.matches(target, file) {
                done += file.size
                progress(Double(done) / Double(total))
                continue
            }
            // The same bytes in the previous install: a copy instead of a download.
            if existing == 0, let source = install.previousCopy(of: file) {
                try? fileManager.removeItem(at: target)
                try fileManager.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                if (try? fileManager.copyItem(at: source, to: target)) != nil, CohereNanoFiles.matches(target, file) {
                    done += file.size
                    progress(Double(done) / Double(total))
                    continue
                }
                try? fileManager.removeItem(at: target)
                existing = 0
            }
            // A shorter file is an interrupted download of this file: it goes on from there. The
            // hash at the end covers the kept bytes too, so a damaged start is caught and the
            // file is fetched again from the beginning next time.
            let resumeAt: Int64 = existing < file.size ? existing : 0
            if resumeAt == 0 { try? fileManager.removeItem(at: target) }
            try fileManager.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            let base = done
            let received: PinnedFileDownload.Received
            do {
                received = try await PinnedFileDownload.fetch(
                    from: url(of: file, registry: registry),
                    to: target,
                    expected: file,
                    resumingAt: resumeAt
                ) { bytes in
                    progress(Double(base + bytes) / Double(total))
                }
            } catch let error as Failure {
                // The server refused, answered a range other than asked, or sent too much: this
                // file starts over next time. A network error keeps the bytes for a retry.
                try? fileManager.removeItem(at: target)
                throw error
            }
            guard received.size == file.size, received.sha256 == file.sha256 else {
                try? fileManager.removeItem(at: target)
                throw Failure.fileMismatch((file.path as NSString).lastPathComponent)
            }
            done += file.size
        }
        // Into place in one step; only now `installed` is `.current`.
        try install.installStaged()
    }

    /// `<registry>/<repo>/resolve/<commit>/q8/<path>`.
    static func url(of file: CohereNanoFiles.File, registry: String) -> URL {
        let path = CohereNanoFiles.remotePath(of: file)
            .split(separator: "/")
            .map { $0.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? String($0) }
            .joined(separator: "/")
        return URL(string: "\(registry)/\(CohereNanoFiles.repository)/resolve/\(CohereNanoFiles.revision)/\(path)")!
    }
}

/// Downloads one file to disk while hashing it, so a 360 MB weight file is read only once.
/// Plain URLSession, no token or cookie, follows redirects to the content host.
final class PinnedFileDownload: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    struct Received: Equatable {
        let size: Int64
        let sha256: String
    }

    private let target: URL
    private let expectedSize: Int64
    /// Bytes already in `target` from an interrupted download; the request asks for the rest.
    private let resumeOffset: Int64
    private let onBytes: @Sendable (Int64) -> Void
    private var handle: FileHandle?
    private var hasher = SHA256Hasher()
    private var received: Int64 = 0
    private var failure: Error?
    private var continuation: CheckedContinuation<Received, Error>?

    private init(target: URL, expectedSize: Int64, resumeOffset: Int64, onBytes: @escaping @Sendable (Int64) -> Void) {
        self.target = target
        self.expectedSize = expectedSize
        self.resumeOffset = resumeOffset
        self.onBytes = onBytes
    }

    /// Downloads `url` into `target` and returns the size and SHA-256 of the whole file.
    /// With `resumingAt` > 0 the first that many bytes are already in `target`: they are hashed
    /// from disk and only the rest is requested (HTTP range). A server that sends the whole file
    /// instead replaces them; one that sends another range fails with its status.
    static func fetch(
        from url: URL,
        to target: URL,
        expected: CohereNanoFiles.File,
        resumingAt offset: Int64 = 0,
        onBytes: @escaping @Sendable (Int64) -> Void
    ) async throws -> Received {
        let download = PinnedFileDownload(target: target, expectedSize: expected.size, resumeOffset: offset, onBytes: onBytes)
        if offset > 0 {
            try download.hashKeptBytes()
        }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.urlCache = nil
        configuration.timeoutIntervalForRequest = 60
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1
        let session = URLSession(configuration: configuration, delegate: download, delegateQueue: queue)
        defer { session.finishTasksAndInvalidate() }
        let task = session.dataTask(with: download.prepared(URLRequest(url: url)))
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                queue.addOperation {
                    download.continuation = continuation
                    task.resume()
                }
            }
        } onCancel: {
            task.cancel()
        }
    }

    func urlSession(
        _ session: URLSession,
        dataTask: URLSessionDataTask,
        didReceive response: URLResponse,
        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
    ) {
        let status = (response as? HTTPURLResponse)?.statusCode ?? 200
        let contentRange = (response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Range")
        if !(200..<300).contains(status) {
            failure = CohereNanoDownload.Failure.httpStatus(status)
            completionHandler(.cancel)
            return
        }
        let continues = resumeOffset > 0 && status == 206
        if continues, contentRange?.hasPrefix("bytes \(resumeOffset)-") != true {
            // Not the rest of the file: never glue it to the kept bytes.
            failure = CohereNanoDownload.Failure.httpStatus(status)
            completionHandler(.cancel)
            return
        }
        if resumeOffset == 0, status == 206 {
            failure = CohereNanoDownload.Failure.httpStatus(status)
            completionHandler(.cancel)
            return
        }
        do {
            if continues {
                handle = try FileHandle(forWritingTo: target)
                try handle?.seekToEnd()
            } else {
                // The whole file (also when the server ignored the range): from the start.
                hasher = SHA256Hasher()
                received = 0
                FileManager.default.createFile(atPath: target.path, contents: nil)
                handle = try FileHandle(forWritingTo: target)
            }
            completionHandler(.allow)
        } catch {
            failure = error
            completionHandler(.cancel)
        }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard failure == nil, let handle else { return }
        do {
            received += Int64(data.count)
            // More than the pinned size can never match: stop instead of filling the disk.
            guard received <= expectedSize else {
                failure = CohereNanoDownload.Failure.fileMismatch(target.lastPathComponent)
                dataTask.cancel()
                return
            }
            try handle.write(contentsOf: data)
            hasher.update(data)
            onBytes(received)
        } catch {
            failure = error
            dataTask.cancel()
        }
    }

    /// The request with the client name and, when continuing, the range of the missing bytes.
    private func prepared(_ request: URLRequest) -> URLRequest {
        var request = request
        request.setValue("Blitztext", forHTTPHeaderField: "User-Agent")
        if resumeOffset > 0 {
            request.setValue("bytes=\(resumeOffset)-", forHTTPHeaderField: "Range")
        }
        return request
    }

    /// The bytes kept from an interrupted download go into the hash first.
    private func hashKeptBytes() throws {
        let handle = try FileHandle(forReadingFrom: target)
        defer { try? handle.close() }
        var left = resumeOffset
        while left > 0, let chunk = try handle.read(upToCount: Int(min(left, 4 * 1_048_576))), !chunk.isEmpty {
            hasher.update(chunk)
            left -= Int64(chunk.count)
        }
        guard left == 0 else { throw CohereNanoDownload.Failure.fileMismatch(target.lastPathComponent) }
        received = resumeOffset
    }

    /// The registry answers with a redirect to its file host; the range goes along.
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        completionHandler(prepared(request))
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        try? handle?.close()
        handle = nil
        let continuation = continuation
        self.continuation = nil
        if let failure = failure ?? error {
            continuation?.resume(throwing: failure)
        } else {
            continuation?.resume(returning: Received(size: received, sha256: hasher.finish()))
        }
    }
}
