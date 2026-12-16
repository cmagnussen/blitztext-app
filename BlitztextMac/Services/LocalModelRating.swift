import Foundation

/// Relative speed and accuracy (0...1) to compare local models at a glance, derived from
/// published benchmarks (October 2026), not measured by Blitztext.
///
/// Accuracy: `1 - WER / 12` with the German FLEURS word error rate, so 12 % WER is an empty
/// bar, the same scale as the iPhone (`SpeechModelRating`). Until 1.20 the bar emptied at 25 %,
/// so every model filled about three quarters of it and the gap between good models hardly
/// showed (decided 2026-12-10). Parakeet v3 5.8 % (Blitztext's run of FluidAudio's FLEURS
/// benchmark, 350 German samples on Apple M5; FluidAudio publishes 5.9 %); Whisper
/// large-v3-turbo 5.8 % (OpenAI, whisper discussion #2363) plus about 1 point for the
/// 4-bit compression (Argmax, German Common Voice 17: 12.26 % to 13.21 %).
///
/// Speed: `log10(x) / log10(200)` with x times real time on an M4 Pro, so 1x is an empty
/// bar and 200x a full one. Parakeet v3 155.6x (FluidAudio, LibriSpeech test-clean), Ultra
/// about 11 % slower in the same run as above, so about 140x; WhisperKit
/// 15.8x turbo_632MB, 10.5x 626MB (Argmax whisperkit-benchmarks). Logarithmic,
/// because a dictation of a few seconds feels instant at 100x and still quick at 10x.
///
/// Both Whisper large entries are OpenAI's large-v3-turbo (v20240930) with the same 4-bit
/// weights; the `_turbo` file adds Argmax's streaming optimizations and runs about 1.5x faster.
///
/// Cohere Transcribe 2 Nano and Parakeet Ultra: no published Core ML figures for Cohere, so
/// Blitztext measured the app's own path (Neural Engine, 862 German FLEURS clips on Apple M5): Parakeet Ultra 4.56 % at 153x real time,
/// Nano 3.84 % at 43x (`docs/benchmarks/speech-models/README.md`).
/// Parakeet Ultra uses this run too, so the three bars compare on one machine and one set;
/// v3 keeps the published figures above.
struct LocalModelRating: Equatable {
    let speed: Double
    /// German FLEURS word error rate in percent.
    let wordErrorRate: Double
    let sizeLabel: String
    /// Which languages the model handles; all of them detect the language themselves.
    var languages = L("Erkennt die Sprache selbst, rund 100 Sprachen.")
    /// Where the bars come from.
    var source = L("Richtwerte aus veröffentlichten Benchmarks, nicht auf diesem Mac gemessen.")

    /// Word error rate at which the accuracy bar is empty.
    static let emptyAccuracyWordErrorRate = 12.0

    var accuracy: Double { min(max(1 - wordErrorRate / Self.emptyAccuracyWordErrorRate, 0), 1) }
}
