import Foundation

/// Brings the text of Cohere Transcribe 2 Nano into the form the rest of the pipeline expects
/// from Parakeet, before the usual steps run (`TranscriptPostProcessor`: fillers, dictionary,
/// spoken numbers and times, Swiss spelling).
///
/// Nano formats numbers itself, in its own style: "12.000 Euro" where Blitztext writes
/// "12000 Euro" (and Swiss spelling "12’000 Euro"), "5%" where Blitztext writes "5 Prozent",
/// and clock times as words ("vierzehn Uhr dreißig") where Parakeet writes "14 Uhr 30", which
/// `SpokenTime` turns into "14:30 Uhr". This undoes exactly these three differences, only for
/// German, and leaves everything else as Nano wrote it (digits Nano chose stay digits).
///
/// Plain string code, Foundation only, so the unit tests compile it.
enum CohereOutput {
    /// Nano's raw text in Blitztext's conventions. `language` is the app's setting; "auto"
    /// resolves per text like every other language-dependent step.
    static func appStyle(_ text: String, language: String) -> String {
        let resolved = TranscriptPostProcessor.resolvedLanguage(language, for: text)
        guard resolved.lowercased().hasPrefix("de") else { return text }
        var result = thousandsWithoutDots(text)
        result = signsAsWords(result)
        result = clockTimesInDigits(result)
        return result
    }

    /// "12.000" -> "12000", "1.000.000" -> "1000000", "12.000,50" -> "12000,50". Only groups of
    /// exactly three digits after a first group of one to three, and not inside a longer dotted
    /// chain ("1.5.2026", "2.10.3"), glued to a letter, slash, colon or percent sign (versions,
    /// addresses, links) or right after a word that names a version or a section
    /// ("Version 1.002", "iOS 1.100", "Kapitel 1.010").
    static func thousandsWithoutDots(_ text: String) -> String {
        replacing(#"(?<![\d.,’'/:%\p{L}])\d{1,3}(?:\.\d{3})+(?![\d\p{L}%/]|\.\d)"#, in: text) { match, before, _ in
            guard !versionWords.contains(lastWord(of: before)) else { return match }
            return match.replacingOccurrences(of: ".", with: "")
        }
    }

    /// Words after which a dotted number is a version or a section number, not a thousand.
    private static let versionWords: Set<String> = [
        "version", "versionen", "release", "build", "update", "patch", "v", "ios", "ipados", "macos",
        "watchos", "android", "windows", "firmware", "kapitel", "abschnitt", "absatz", "ziffer", "§",
    ]

    /// "5%" and "5 %" -> "5 Prozent", "20 €" -> "20 Euro": a sign right after a number, and only
    /// where a word would end (not "2026%20Q4" in a link, where "%20" encodes a space).
    static func signsAsWords(_ text: String) -> String {
        var result = text.replacingOccurrences(of: #"(?<![%/\p{L}])(\d+(?:,\d+)?) ?%(?![\p{L}\d%/])"#,
                                               with: "$1 Prozent", options: .regularExpression)
        result = result.replacingOccurrences(of: #"(\d) ?€"#, with: "$1 Euro", options: .regularExpression)
        return result
    }

    /// "vierzehn Uhr dreißig" -> "14 Uhr 30": an hour (0 to 23) and minutes (1 to 59) as words
    /// around "Uhr". A full hour alone ("um zehn Uhr") stays, as it does for Parakeet. The number
    /// after "Uhr" counts as minutes only where the sentence can end there: before punctuation,
    /// at the end, or before a word that goes on with the time ("bis", "da", "los"). Otherwise it
    /// can count something: "um zehn Uhr drei weitere Personen" stays as said.
    static func clockTimesInDigits(_ text: String) -> String {
        replacing(#"(?<![\p{L}\d])(\p{L}+) Uhr (\p{L}+)(?![\p{L}\d])"#, in: text) { match, _, after in
            let parts = match.components(separatedBy: " Uhr ")
            guard parts.count == 2,
                  let hour = germanNumber(parts[0]), hour <= 23,
                  let minute = germanNumber(parts[1]), (1...59).contains(minute),
                  endsTime(before: after)
            else { return match }
            return "\(hour) Uhr \(minute)"
        }
    }

    /// Words after a clock time that do not take a number ("um vierzehn Uhr dreißig da").
    private static let wordsAfterTime: Set<String> = [
        "bis", "und", "oder", "da", "dort", "hier", "los", "ab", "an", "am", "im", "in", "auf", "zu",
        "zum", "zur", "bei", "beim", "mit", "vor", "nach", "statt", "sein", "ist", "sind", "war", "waren",
        "wird", "werden", "geht", "gehts", "passt", "klappt", "fertig", "heute", "morgen", "abends",
        "morgens", "mittags", "nachmittags", "vormittags", "nachts", "uhr", "aber", "dann", "also",
        "wieder", "schon", "noch", "bitte", "ok", "okay", "treffen", "anfangen", "beginnen", "starten",
        "losgehen", "kommen", "gehen", "anrufen", "telefonieren", "erreichbar", "frei",
    ]

    /// Whether the text after a time (`rest`) lets the number before it be minutes.
    private static func endsTime(before rest: Substring) -> Bool {
        let trimmed = rest.drop(while: { $0 == " " })
        guard let first = trimmed.first else { return true }
        guard first.isLetter else { return !first.isNumber }
        let word = trimmed.prefix(while: \.isLetter).lowercased()
        return wordsAfterTime.contains(word)
    }

    // MARK: - Number words 0 to 59

    private static let small: [String: Int] = [
        "null": 0, "eins": 1, "ein": 1, "zwei": 2, "zwo": 2, "drei": 3, "vier": 4, "fünf": 5,
        "sechs": 6, "sieben": 7, "acht": 8, "neun": 9, "zehn": 10, "elf": 11, "zwölf": 12,
        "dreizehn": 13, "vierzehn": 14, "fünfzehn": 15, "sechzehn": 16, "siebzehn": 17,
        "achtzehn": 18, "neunzehn": 19,
    ]
    private static let tens: [String: Int] = [
        "zwanzig": 20, "dreißig": 30, "dreissig": 30, "vierzig": 40, "fünfzig": 50,
    ]
    /// The first part of "einundzwanzig" to "neunundfünfzig".
    private static let unitsBeforeTens: [String: Int] = [
        "ein": 1, "zwei": 2, "drei": 3, "vier": 4, "fünf": 5, "sechs": 6, "sieben": 7, "acht": 8, "neun": 9,
    ]

    /// 0 to 59 written as one German word, nil for anything else.
    static func germanNumber(_ word: String) -> Int? {
        let word = word.lowercased()
        if let value = small[word] ?? tens[word] { return value }
        guard let range = word.range(of: "und"),
              let unit = unitsBeforeTens[String(word[..<range.lowerBound])],
              let ten = tens[String(word[range.upperBound...])]
        else { return nil }
        return ten + unit
    }

    // MARK: - Helper

    /// Replaces every match of `pattern` with `transform(match, text before, text after)`.
    private static func replacing(
        _ pattern: String,
        in text: String,
        with transform: (String, Substring, Substring) -> String
    ) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return text }
        var result = text
        // From the end, so earlier ranges stay valid; context comes from the original text.
        for match in regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).reversed() {
            guard let original = Range(match.range, in: text), let range = Range(match.range, in: result) else { continue }
            let replacement = transform(String(text[original]), text[..<original.lowerBound], text[original.upperBound...])
            result.replaceSubrange(range, with: replacement)
        }
        return result
    }

    /// The last word of `text` in lower case ("Version " -> "version", "§ " -> "§").
    private static func lastWord(of text: Substring) -> String {
        let trimmed = text.reversed().drop(while: { $0 == " " })
        let word = trimmed.prefix(while: { $0.isLetter || $0 == "§" || $0 == "." })
        return String(word.reversed()).trimmingCharacters(in: CharacterSet(charactersIn: ".")).lowercased()
    }
}
