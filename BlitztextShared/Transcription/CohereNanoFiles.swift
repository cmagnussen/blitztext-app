import CryptoKit
import Foundation

/// The files of Cohere Transcribe 2 Nano (Cohere Labs, Apache-2.0) in the Core ML export that
/// FluidAudio loads (INT8 encoder, FP16 static decoder, vocabulary), pinned to one commit of the
/// repository with size and SHA-256 per file. A download is accepted only file by file against
/// this list, so a changed or damaged file on the server never reaches the Neural Engine.
///
/// The files keep the layout `CohereDictation.load(from:)` expects: both `.mlmodelc` bundles
/// and `vocab.json` side by side in one folder. A new export means a new commit here, with
/// new hashes (`curl .../api/models/<repo>/tree/<commit>?recursive=true`, LFS `oid` is the
/// SHA-256; the small text files are hashed after download), and the old list moves to
/// `previousFiles` so installs of it are found and replaced (`CohereNanoInstall`).
///
/// Foundation and CryptoKit only: the apps and the unit tests compile it.
enum CohereNanoFiles {
    static let repository = "FluidInference/cohere-transcribe-2.0-nano-coreml"
    /// Commit of 2026-12-08 23:08 (model card of the `x * x` re-export, FluidAudio #1242 and
    /// PR #1243): `cohere_encoder_v3` and `cohere_decoder_cache_external_v4`, the defaults of
    /// FluidAudio 0.18.7. The earlier export squared with the FP16 `pow` op, which returns 1.0
    /// for small inputs on some Neural Engines (reported on M2 Pro, macOS 15.6) and decoded
    /// garbage there. Later commits add decoder v5 with a separate cross-attention model, which
    /// FluidAudio 0.18.7 does not load.
    static let revision = "98f452ae43451bd13c66d9a9ef697f439c5e8a61"
    /// The INT8 variant inside the repository.
    static let remoteFolder = "q8"

    struct File: Equatable, Sendable {
        /// Path inside the model folder (and inside `remoteFolder` on the server).
        let path: String
        let size: Int64
        let sha256: String
    }

    /// The word timestamp files of this commit (`cohere_alignment_head`, `alignment_tokenizer.json`)
    /// are left out: dictation does not need them, and the keyboard would hold them in memory.
    static let files: [File] = [
        File(path: "cohere_decoder_cache_external_v4.mlmodelc/analytics/coremldata.bin", size: 243,
             sha256: "a41164899ccfa5303fe62d87796f4bf5df43bb415d72abc46f7b88c8b9d0cb08"),
        File(path: "cohere_decoder_cache_external_v4.mlmodelc/coremldata.bin", size: 1127,
             sha256: "00c43be36ed504cc3a3b32c1e7b16e8ed41c9d8e55fdcf4a16f7def5a191cbba"),
        File(path: "cohere_decoder_cache_external_v4.mlmodelc/metadata.json", size: 8703,
             sha256: "75d4b5b4eaa8b5f590ec34092cb14fbf9b48de09f726930c09ddceb14c357008"),
        File(path: "cohere_decoder_cache_external_v4.mlmodelc/model.mil", size: 193_766,
             sha256: "e01bc229146924fb5a8f5aa72f104dfd263ebe360189cc4a99815296ce29d386"),
        File(path: "cohere_decoder_cache_external_v4.mlmodelc/weights/weight.bin", size: 167_981_120,
             sha256: "466109cd7329c4c821a9dcd6fe100280aa07a64c7f2882a40788243d6403417f"),
        File(path: "cohere_encoder_v3.mlmodelc/analytics/coremldata.bin", size: 243,
             sha256: "c467108ec9242bedfdc18019cd433fd7af1aeaeee579b1ca7282f7cb78cc0287"),
        File(path: "cohere_encoder_v3.mlmodelc/coremldata.bin", size: 758,
             sha256: "a8a91233101c67e7cf5b20651960075b78cb84ddfefe5ddcbf2ff364c1505192"),
        File(path: "cohere_encoder_v3.mlmodelc/metadata.json", size: 3600,
             sha256: "35483b73da322692e7900ed793e8aa8430a89da6bc436f021fee4d32a2e4a5ab"),
        File(path: "cohere_encoder_v3.mlmodelc/model.mil", size: 1_276_775,
             sha256: "f3e39a468d1056b3aaab655dc1d4a56fc51052c50f5ca75c647e4e72e7b1461a"),
        File(path: "cohere_encoder_v3.mlmodelc/weights/weight.bin", size: 359_977_728,
             sha256: "6c7432dab450c7ada136c3b7efaceaac68cbddfba32c0cf664b07e79c8229475"),
        File(path: "vocab.json", size: 322_131,
             sha256: "43439bf10b6818ed8df748a119abd0c8bd8d4d783baf5fa470d3a16903311076"),
    ]

    /// The export Blitztext installed before (commit e662d2c9 of 2026-12-07, Mac 1.20 and
    /// iOS 1.2.4): `cohere_encoder` and `cohere_decoder_cache_external_v3`. FluidAudio still
    /// loads it, so it keeps working until `files` is on disk. Its two weight files are
    /// byte for byte the ones in `files`; only the graphs changed.
    static let previousRevision = "e662d2c9cf781c4a6303f023d99999e8acfcbe87"
    static let previousFiles: [File] = [
        File(path: "cohere_decoder_cache_external_v3.mlmodelc/analytics/coremldata.bin", size: 243,
             sha256: "59e1059c7766ca10b1bb9117628781d57bbce5109e99dd43a8bef008ddcc62ad"),
        File(path: "cohere_decoder_cache_external_v3.mlmodelc/coremldata.bin", size: 1127,
             sha256: "4aee9019bf9be03b38543480feb7a76e01a415762bd96474f8f2f591705dd277"),
        File(path: "cohere_decoder_cache_external_v3.mlmodelc/metadata.json", size: 8727,
             sha256: "2b0cea92a591f7870656c67c443da500fd7fcaae1cdb9988f09d077533e8cf45"),
        File(path: "cohere_decoder_cache_external_v3.mlmodelc/model.mil", size: 198_499,
             sha256: "664cb97f69c9385d15f3fec2d14dea3fb67bd0d69fed42cbcc83d88182a34d4f"),
        File(path: "cohere_decoder_cache_external_v3.mlmodelc/weights/weight.bin", size: 167_981_120,
             sha256: "466109cd7329c4c821a9dcd6fe100280aa07a64c7f2882a40788243d6403417f"),
        File(path: "cohere_encoder.mlmodelc/analytics/coremldata.bin", size: 243,
             sha256: "c150fc09c261bf8463ba41155267c03c19dbf2be7312077f32c618e26aee574d"),
        File(path: "cohere_encoder.mlmodelc/coremldata.bin", size: 540,
             sha256: "576fc238202d7677759121887a2fc97c904a330cafc08d40dbf77b4d83608769"),
        File(path: "cohere_encoder.mlmodelc/metadata.json", size: 2869,
             sha256: "f8514a5765b65fcb6851df62365d1d93b1f2399b587834039532d6e4bf3ee5de"),
        File(path: "cohere_encoder.mlmodelc/model.mil", size: 1_301_280,
             sha256: "2b6bcd7b39131ff3b87268781fdcaa14a8c13cef2fd6cb8b48500e23be20c5b8"),
        File(path: "cohere_encoder.mlmodelc/weights/weight.bin", size: 359_977_728,
             sha256: "6c7432dab450c7ada136c3b7efaceaac68cbddfba32c0cf664b07e79c8229475"),
        File(path: "vocab.json", size: 322_131,
             sha256: "43439bf10b6818ed8df748a119abd0c8bd8d4d783baf5fa470d3a16903311076"),
    ]

    /// The file of the previous export with the same bytes as `file`, if there is one: a
    /// replacement copies it from the installed model instead of downloading it again.
    static func previousFile(sameAs file: File) -> File? {
        previousFiles.first { $0.size == file.size && $0.sha256 == file.sha256 }
    }

    /// About 530 MB.
    static var totalBytes: Int64 { files.reduce(0) { $0 + $1.size } }

    /// Path of `file` on the server, relative to the repository at `revision`.
    static func remotePath(of file: File) -> String {
        "\(remoteFolder)/\(file.path)"
    }

    /// Every listed file is in `directory` with its size. Cheap, no hashing: used to tell whether
    /// the model is installed. Hashes are checked once, when a file is downloaded.
    static func hasAllFiles(in directory: URL) -> Bool {
        hasAll(files, in: directory)
    }

    /// Every file of `list` is in `directory` with its size.
    static func hasAll(_ list: [File], in directory: URL) -> Bool {
        list.allSatisfy { size(of: directory.appendingPathComponent($0.path)) == $0.size }
    }

    /// The file at `url` has the size and the SHA-256 of `file`.
    static func matches(_ url: URL, _ file: File) -> Bool {
        guard size(of: url) == file.size else { return false }
        return (try? sha256(of: url)) == file.sha256
    }

    /// Size in bytes, nil if the file is missing.
    static func size(of url: URL) -> Int64? {
        ((try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? NSNumber)?.int64Value
    }

    /// Lower-case hex SHA-256 of the file, read in 4 MB pieces.
    static func sha256(of url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256Hasher()
        while let chunk = try handle.read(upToCount: 4 * 1_048_576), !chunk.isEmpty {
            hasher.update(chunk)
        }
        return hasher.finish()
    }
}

/// SHA-256 over data that arrives in pieces (a download), as lower-case hex.
struct SHA256Hasher {
    private var inner = SHA256()

    mutating func update(_ data: Data) {
        inner.update(data: data)
    }

    func finish() -> String {
        inner.finalize().map { String(format: "%02x", $0) }.joined()
    }
}
