import Foundation

/// When Parakeet gets the language hint. In FluidAudio a hint does not choose a language, it
/// limits the output to one script: with "de" every Cyrillic or Greek token is swapped for the
/// best Latin candidate among the top 64, often `<unk>`. Russian or Ukrainian speech came out
/// as `<unk>`, digits and Latin fragments (iPhone feedback to 1.2.3, Parakeet Ultra supports
/// both languages).
///
/// What the hint is good for is Latin-script speech that drifts into a few Cyrillic or Greek
/// letters (short clips, Polish or Czech). So Parakeet decodes without the hint first, and
/// only a result that is mostly Latin but holds Cyrillic or Greek letters is decoded again with
/// the hint. A result that is mostly Cyrillic or Greek stays. A result with only Latin letters
/// is the same with or without a Latin hint, because the filter only acts when the model picks
/// a token outside the Latin script: German dictations come out as before, in one decode.
///
/// No FluidAudio here, so the plain keyboard and the tests can compile this file.
enum ParakeetScriptHint {
    enum Script: Equatable {
        case latin
        case cyrillic
        case greek
    }

    /// The script of a letter, nil for digits, punctuation and letters of other scripts.
    static func script(of scalar: Unicode.Scalar) -> Script? {
        guard scalar.properties.isAlphabetic else { return nil }
        switch scalar.value {
        case 0x0041...0x005A, 0x0061...0x007A,  // ASCII letters
             0x00C0...0x024F,  // Latin-1 letters, Latin Extended-A and -B
             0x1E00...0x1EFF:  // Latin Extended Additional
            return .latin
        case 0x0400...0x052F,  // Cyrillic, Cyrillic Supplement
             0x1C80...0x1C8F, 0x2DE0...0x2DFF, 0xA640...0xA69F:  // Cyrillic Extended
            return .cyrillic
        case 0x0370...0x03FF,  // Greek and Coptic
             0x1F00...0x1FFF:  // Greek Extended
            return .greek
        default:
            return nil
        }
    }

    /// Whether a transcript decoded without the hint needs a second decode with a Latin hint:
    /// more Latin letters than Cyrillic and Greek ones, and at least one of those.
    static func needsHintedDecode(_ text: String) -> Bool {
        var latin = 0
        var other = 0
        for scalar in text.unicodeScalars {
            switch script(of: scalar) {
            case .latin: latin += 1
            case .cyrillic, .greek: other += 1
            case nil: break
            }
        }
        return other > 0 && latin > other
    }

    /// Runs `decode` without the hint and, if `needsHintedDecode` says so, once more with it.
    /// A hint outside the Latin script was chosen on purpose and goes straight to the model, as
    /// before; without a hint there is one decode.
    /// - Parameters:
    ///   - hint: the configured language hint, nil for none.
    ///   - hintIsLatin: whether the hint limits the output to the Latin script.
    ///   - text: the transcript of a result, for the script check.
    ///   - decode: one full decode with the given hint. Each call must start from a fresh
    ///     decoder state.
    static func decode<Hint, Result>(
        hint: Hint?,
        hintIsLatin: Bool,
        text: (Result) -> String,
        decode: (Hint?) async throws -> Result
    ) async throws -> Result {
        guard let hint else { return try await decode(nil) }
        guard hintIsLatin else { return try await decode(hint) }
        let unhinted = try await decode(nil)
        guard needsHintedDecode(text(unhinted)) else { return unhinted }
        return try await decode(hint)
    }
}
