import Foundation

/// Writes spoken German numbers as digits, but only where that is safe. Speech recognition
/// sometimes puts down what was said ("zwölftausendfünfhundert Franken"), and the Swiss
/// spelling can only group digits ("12’500 Franken"). Plain string code, German only,
/// Foundation only, so the Mac tests compile it.
///
/// What becomes digits:
/// - compound number words with hundert or tausend ("dreihundertzwanzig" -> "320",
///   "zwölftausendfünfhundert" -> "12500", "neunzehnhundertneunundachtzig" -> "1989"), also
///   when the recognizer split them at a magnitude ("zwölf tausend fünfhundert");
/// - Million and Milliarde with their multiplier. An exact multiple keeps the word, because
///   that is how it is read and written: "zwei Millionen" -> "2 Millionen", "eine Milliarde"
///   -> "1 Milliarde", "zweihundert Millionen" -> "200 Millionen". With anything after it, the
///   digits are written in full: "zwei Millionen dreihunderttausend" -> "2300000";
/// - any number word directly before a unit or currency ("zwanzig Euro" -> "20 Euro",
///   "fünf Prozent" -> "5 Prozent", "ein Kilometer" -> "1 Kilometer"), also after a currency
///   code or sign ("CHF zwanzig" -> "CHF 20");
/// - decimals with a unit or a Million after them ("drei Komma fünf Prozent" ->
///   "3,5 Prozent", "zwei Komma fünf Millionen" -> "2,5 Millionen");
/// - a number next to a converted one in a range ("zwanzig bis dreissig Euro" ->
///   "20 bis 30 Euro", "zwischen fünf und zehn Prozent" -> "zwischen 5 und 10 Prozent").
///
/// What stays: small numbers on their own ("zwei Personen", "zehn Minuten", "eins", "ein
/// Haus"), a lone "hundert" or "tausend" without a unit ("tausend Dank"), ordinals and
/// adverbs ("zweihundertste", "zweimal", "hunderte"), "Zeiten" ("zwölf Uhr"), anything glued
/// to a hyphen, slash, at sign or dot ("Zwanzig-Euro-Schein", addresses), and "zwei Euro
/// fünfzig" or "ein Meter achtzig", where the number after the unit belongs to it. The
/// Swiss grouping (12’500) is not done here but by `SwissSpelling`, which runs afterwards.
enum SpokenNumbers {
    static func format(_ text: String, language: String) -> String {
        guard language.lowercased().hasPrefix("de") else { return text }
        var scanner = Scanner(text: decimalsInDigits(text))
        return scanner.run()
    }

    /// "3, 5 Prozent" and "3 Komma 5 Prozent" (a recognizer that writes the digits but not the
    /// decimal comma) -> "3,5 Prozent". One digit after the comma, a unit right behind it,
    /// and not the item of a list ("3, 5, 7 Prozent").
    private static let digitDecimal: NSRegularExpression = {
        let units = unitWords.sorted { $0.count > $1.count }.joined(separator: "|")
        return try! NSRegularExpression(
            pattern: #"(?<![\d.,’'\p{L}/@-])(?<!\d, )(\d{1,3})(?:, Komma,? | Komma,? |, )(\d)(?=(?: ?%| (?:"# + units + #"))(?![\p{L}\d-]))"#,
            options: .caseInsensitive
        )
    }()

    private static func decimalsInDigits(_ text: String) -> String {
        digitDecimal.stringByReplacingMatches(
            in: text, range: NSRange(location: 0, length: (text as NSString).length), withTemplate: "$1,$2"
        )
    }

    // MARK: - Vocabulary

    private static let units: [(String, Int)] = [
        ("ein", 1), ("zwei", 2), ("drei", 3), ("vier", 4), ("fünf", 5),
        ("sechs", 6), ("sieben", 7), ("acht", 8), ("neun", 9),
    ]
    private static let teens: [String: Int] = [
        "zehn": 10, "elf": 11, "zwölf": 12, "dreizehn": 13, "vierzehn": 14, "fünfzehn": 15,
        "sechzehn": 16, "siebzehn": 17, "achtzehn": 18, "neunzehn": 19,
    ]
    private static let tens: [(String, Int)] = [
        ("zwanzig", 20), ("dreißig", 30), ("dreissig", 30), ("vierzig", 40), ("fünfzig", 50),
        ("sechzig", 60), ("siebzig", 70), ("achtzig", 80), ("neunzig", 90),
    ]

    /// 1 to 99 as one word: "fünf", "zwölf", "zwanzig", "einundzwanzig". "ein" is only here
    /// because "einhundert" and "einundzwanzig" need it; alone it stays an article.
    private static let below100: [String: Int] = {
        var table: [String: Int] = ["eins": 1]
        for (word, value) in units { table[word] = value }
        for (word, value) in teens { table[word] = value }
        for (word, value) in tens { table[word] = value }
        for (unit, u) in units {
            for (ten, t) in tens { table[unit + "und" + ten] = u + t }
        }
        return table
    }()

    /// Digits after "Komma".
    private static let digitWords: [String: Character] = [
        "null": "0", "eins": "1", "zwei": "2", "drei": "3", "vier": "4",
        "fünf": "5", "sechs": "6", "sieben": "7", "acht": "8", "neun": "9",
    ]

    private static let articles: Set<String> = ["ein", "eine", "einen"]
    /// Before Million and Milliarde, where "mit einer Million" is a count as well.
    private static let scaleArticles: Set<String> = ["ein", "eine", "einen", "einem", "einer"]

    /// Words after which a number is a measure or an amount. Times ("Uhr", "Minuten"),
    /// counts ("Personen", "Stück", "Mal") and the like are not on it: "zwei Personen" stays.
    private static let unitWords: Set<String> = [
        "euro", "cent", "cents", "franken", "rappen", "dollar", "dollars", "chf", "eur", "usd", "gbp",
        "prozent", "prozentpunkt", "prozentpunkte", "prozentpunkten", "promille",
        "kilometer", "kilometern", "meter", "metern", "zentimeter", "zentimetern", "millimeter",
        "millimetern", "dezimeter", "quadratmeter", "quadratmetern", "kubikmeter", "kubikmetern",
        "hektar", "km", "cm", "mm",
        "kilogramm", "gramm", "kilo", "kilos", "milligramm", "tonnen", "kg",
        "liter", "litern", "milliliter", "millilitern", "ml",
        "grad", "watt", "kilowatt", "megawatt", "kilowattstunden", "hertz", "megahertz", "gigahertz",
        "kilobyte", "megabyte", "gigabyte", "terabyte", "mb", "gb", "tb",
    ]

    // MARK: - Number words

    private struct Compound {
        var value: Int
        var hasMagnitude: Bool
        /// "hundert" or "tausend" alone, without a multiplier.
        var isBare: Bool
    }

    /// 1 to 999, or with `years` up to 9999 ("neunzehnhundert").
    private static func hundreds(_ word: String, years: Bool) -> Int? {
        if word.isEmpty { return nil }
        if let value = below100[word] { return value }
        guard let marker = word.range(of: "hundert") else { return nil }
        let left = String(word[..<marker.lowerBound])
        let right = String(word[marker.upperBound...])
        var multiplier = 1
        if !left.isEmpty {
            guard let m = below100[left], m <= (years ? 99 : 9) else { return nil }
            multiplier = m
        }
        var rest = 0
        if !right.isEmpty {
            guard !right.contains("hundert"), let r = below100[right] else { return nil }
            rest = r
        }
        return multiplier * 100 + rest
    }

    /// A whole word that is a number below a million. Nil for anything else, so "hunderte",
    /// "tausendfach", "zweihundertste" and "dreitausender" never match.
    private static func compound(_ word: String) -> Compound? {
        if let value = below100[word] { return Compound(value: value, hasMagnitude: false, isBare: false) }
        if let marker = word.range(of: "tausend") {
            let left = String(word[..<marker.lowerBound])
            let right = String(word[marker.upperBound...])
            guard !right.contains("tausend") else { return nil }
            var multiplier = 1
            if !left.isEmpty {
                guard let m = hundreds(left, years: false) else { return nil }
                multiplier = m
            }
            var rest = 0
            if !right.isEmpty {
                guard let r = hundreds(right, years: false) else { return nil }
                rest = r
            }
            return Compound(value: multiplier * 1000 + rest, hasMagnitude: true, isBare: left.isEmpty && right.isEmpty)
        }
        if word.contains("hundert") {
            guard let value = hundreds(word, years: true) else { return nil }
            return Compound(value: value, hasMagnitude: true, isBare: word == "hundert")
        }
        return nil
    }

    // MARK: - Scanning

    private struct Token {
        var range: NSRange
        var word: String
    }

    /// A run of number words and what it is worth.
    private struct Group {
        var value: Int
        var last: Int
        var hasMagnitude: Bool
        var isBare: Bool
        var isArticle: Bool
    }

    private struct Phrase {
        var first: Int
        var last: Int
        var replacement: String
        var converts: Bool
        /// A decimal we could not read: nothing in it is converted.
        var isBlocked = false
    }

    private struct Scanner {
        let text: String
        let ns: NSString
        let tokens: [Token]

        init(text: String) {
            self.text = text
            ns = text as NSString
            let words = try! NSRegularExpression(pattern: #"[\p{L}\p{M}]+"#)
            tokens = words.matches(in: text, range: NSRange(location: 0, length: (text as NSString).length)).map {
                Token(
                    range: $0.range,
                    word: (text as NSString).substring(with: $0.range).precomposedStringWithCanonicalMapping.lowercased()
                )
            }
        }

        // MARK: Run

        mutating func run() -> String {
            guard !tokens.isEmpty else { return text }
            var phrases: [Phrase] = []
            var i = 0
            while i < tokens.count {
                if let phrase = phrase(at: i) {
                    phrases.append(phrase)
                    i = phrase.last + 1
                } else {
                    i += 1
                }
            }
            guard !phrases.isEmpty else { return text }
            // A number next to a converted one in a range is written the same way.
            for k in stride(from: phrases.count - 2, through: 0, by: -1) {
                guard !phrases[k].converts, !phrases[k].isBlocked, phrases[k + 1].converts else { continue }
                if isRange(between: phrases[k], and: phrases[k + 1]) { phrases[k].converts = true }
            }
            var result = text
            for p in phrases.reversed() where p.converts {
                let range = NSRange(location: tokens[p.first].range.location,
                                    length: NSMaxRange(tokens[p.last].range) - tokens[p.first].range.location)
                guard stands(alone: range), let swiftRange = Range(range, in: result) else { continue }
                result.replaceSubrange(swiftRange, with: p.replacement)
            }
            return result
        }

        /// "zwanzig bis dreissig Euro", "zwischen fünf und zehn Prozent".
        private func isRange(between left: Phrase, and right: Phrase) -> Bool {
            guard !right.isBlocked, left.last + 2 == right.first, joined(left.last), joined(left.last + 1) else {
                return false
            }
            switch tokens[left.last + 1].word {
            case "bis": return true
            case "und":
                return left.first > 0 && joined(left.first - 1) && tokens[left.first - 1].word == "zwischen"
            default: return false
            }
        }

        // MARK: Phrases

        private func phrase(at i: Int) -> Phrase? {
            if let decimal = decimalPhrase(at: i) { return decimal }
            return wholePhrase(at: i)
        }

        /// "drei Komma fünf Prozent" -> "3,5 Prozent". Only with a unit or a Million after
        /// it; anything else ("drei Komma fünfzig") is left exactly as it was said.
        ///
        /// Parakeet writes the spoken "Komma" as a punctuation comma: "Drei, fünf Prozent."
        /// That shape counts as well, but only when a single digit word follows the comma and
        /// a unit directly after it, and never inside a list ("drei, fünf, sieben Prozent").
        private func decimalPhrase(at i: Int) -> Phrase? {
            guard let whole = group(at: i, maxValue: 999_999), !whole.isArticle,
                  whole.last + 1 < tokens.count
            else { return nil }
            let after = whole.last + 1
            let gap = gapText(whole.last)
            var first = after
            if tokens[after].word == "komma", gap == " " || gap == ", " {
                // "Komma" spoken, with or without a comma around it.
                // Nothing after it ("dreihundert Komma"): not ours either.
                guard after + 1 < tokens.count else {
                    return Phrase(first: i, last: after, replacement: "", converts: false, isBlocked: true)
                }
                guard gapText(after) == " " || gapText(after) == ", " else { return nil }
                first = after + 1
            } else if gap == ", ", whole.value <= 999,
                      SpokenNumbers.digitWords[tokens[after].word] != nil, !continuesList(at: i) {
                // "Drei, fünf Prozent": the comma is the "Komma".
                guard let digit = SpokenNumbers.digitWords[tokens[after].word],
                      unitFollows(after: after) || symbolFollows(after: after)
                else { return nil }
                return phrase(i, after, "\(whole.value),\(digit)")
            } else {
                return nil
            }
            var digits = ""
            var j = first
            while j < tokens.count, j == first || joined(j - 1), let digit = SpokenNumbers.digitWords[tokens[j].word] {
                digits.append(digit)
                j += 1
            }
            func blocked(through end: Int) -> Phrase {
                Phrase(first: i, last: end, replacement: "", converts: false, isBlocked: true)
            }
            guard !digits.isEmpty else {
                // "Komma" followed by another number ("drei Komma fünfzig"): not ours.
                if let other = group(at: first, maxValue: 999_999) { return blocked(through: other.last) }
                return blocked(through: whole.last + 1)
            }
            let number = "\(whole.value),\(digits)"
            if j < tokens.count, joined(j - 1) {
                let word = tokens[j].word
                if word == "millionen" || word == "million" { return phrase(i, j, number + " Millionen") }
                if word == "milliarden" || word == "milliarde" { return phrase(i, j, number + " Milliarden") }
            }
            if unitFollows(after: j - 1) || symbolFollows(after: j - 1) {
                return phrase(i, j - 1, number)
            }
            return blocked(through: j - 1)
        }

        /// The number at token `i` is the next item of a list: "drei, fünf, sieben Prozent",
        /// "3, 5, 7 Prozent".
        private func continuesList(at i: Int) -> Bool {
            let start = tokens[i].range.location
            guard start >= 2, ns.substring(with: NSRange(location: start - 2, length: 2)) == ", " else { return false }
            if start >= 3, isDigit(ns.character(at: start - 3)) { return true }
            guard i > 0, NSMaxRange(tokens[i - 1].range) == start - 2 else { return false }
            let word = tokens[i - 1].word
            return SpokenNumbers.compound(word) != nil || SpokenNumbers.articles.contains(word) || word == "null"
        }

        /// The text between token `k` and `k + 1`.
        private func gapText(_ k: Int) -> String {
            let end = NSMaxRange(tokens[k].range)
            return ns.substring(with: NSRange(location: end, length: tokens[k + 1].range.location - end))
        }

        private func phrase(_ first: Int, _ last: Int, _ replacement: String) -> Phrase {
            Phrase(first: first, last: last, replacement: replacement, converts: true)
        }

        private func wholePhrase(at i: Int) -> Phrase? {
            // Million and Milliarde with their multiplier, then what is left.
            var index = i
            var total = 0
            var scales: [(count: Int, word: String)] = []
            for (single, plural, factor) in [("Milliarde", "Milliarden", 1_000_000_000), ("Million", "Millionen", 1_000_000)] {
                guard index < tokens.count,
                      let multiplier = group(at: index, maxValue: 999, articles: SpokenNumbers.scaleArticles),
                      multiplier.value >= 1, multiplier.last + 1 < tokens.count, joined(multiplier.last),
                      tokens[multiplier.last + 1].word == (multiplier.value == 1 ? single : plural).lowercased()
                else { continue }
                total += multiplier.value * factor
                scales.append((multiplier.value, multiplier.value == 1 ? single : plural))
                index = multiplier.last + 2
            }
            if !scales.isEmpty {
                var last = index - 1
                var exact = true
                if index < tokens.count, joined(index - 1),
                   let rest = group(at: index, maxValue: 999_999), rest.hasMagnitude, !rest.isArticle {
                    total += rest.value
                    last = rest.last
                    exact = false
                }
                let replacement = exact && scales.count == 1
                    ? "\(scales[0].count) \(scales[0].word)"
                    : String(total)
                return Phrase(first: i, last: last, replacement: replacement, converts: true)
            }
            guard let number = group(at: i, maxValue: 999_999) else { return nil }
            let alone = number.hasMagnitude && !number.isBare
            let measured = unitFollows(after: number.last) || symbolFollows(after: number.last)
                || (!number.isArticle && currencyPrecedes(i))
            // "ein" and "eine" are articles unless a unit follows; a bare "hundert" or
            // "tausend" is often a manner of speaking ("tausend Dank").
            let converts = number.isArticle ? measured : (alone || measured)
            return Phrase(first: i, last: number.last, replacement: String(number.value), converts: converts)
        }

        /// The longest run of number words from `i`: one word, or words split at a magnitude.
        private func group(
            at i: Int, maxValue: Int, articles: Set<String> = SpokenNumbers.articles
        ) -> Group? {
            guard i < tokens.count else { return nil }
            let first = tokens[i].word
            if first == "null" {
                return Group(value: 0, last: i, hasMagnitude: false, isBare: false, isArticle: false)
            }
            var current = first
            var parsed: Compound
            if let c = SpokenNumbers.compound(first) {
                parsed = c
            } else if articles.contains(first) {
                return Group(value: 1, last: i, hasMagnitude: false, isBare: false, isArticle: true)
            } else {
                return nil
            }
            var last = i
            while last + 1 < tokens.count, joined(last), let next = SpokenNumbers.compound(tokens[last + 1].word) {
                let word = tokens[last + 1].word
                let endsOnMagnitude = current.hasSuffix("hundert") || current.hasSuffix("tausend")
                let startsOnMagnitude = word.hasPrefix("hundert") || word.hasPrefix("tausend")
                // Split at a magnitude only: "drei hundert", "zwölftausend fünfhundert", but
                // never "fünf zehn" or "zwei drei".
                let boundary = endsOnMagnitude
                    ? (startsOnMagnitude || next.hasMagnitude || next.value >= 10)
                    : startsOnMagnitude
                guard boundary, let together = SpokenNumbers.compound(current + word) else { break }
                current += word
                parsed = together
                last += 1
            }
            guard parsed.value <= maxValue else { return nil }
            return Group(
                value: parsed.value, last: last, hasMagnitude: parsed.hasMagnitude, isBare: parsed.isBare,
                isArticle: last == i && first == "ein"
            )
        }

        // MARK: Units

        /// A unit follows token `k` as the next word, not part of a longer compound, and
        /// no number of its own follows it ("zwei Euro fünfzig", "ein Meter achtzig").
        private func unitFollows(after k: Int) -> Bool {
            let u = k + 1
            guard u < tokens.count, joined(k), SpokenNumbers.unitWords.contains(tokens[u].word) else { return false }
            let end = NSMaxRange(tokens[u].range)
            if end + 1 < ns.length, ns.character(at: end) == 0x2D, isLetter(ns.character(at: end + 1)) {
                return false
            }
            if u + 1 < tokens.count, joined(u),
               let next = group(at: u + 1, maxValue: 999_999), !next.isArticle {
                return false
            }
            return true
        }

        /// "zwanzig %", "dreissig €".
        private func symbolFollows(after k: Int) -> Bool {
            var position = NSMaxRange(tokens[k].range)
            if position < ns.length, ns.character(at: position) == 0x20 { position += 1 }
            guard position < ns.length else { return false }
            return ["%", "€", "$", "£"].contains(ns.substring(with: NSRange(location: position, length: 1)))
        }

        private static let currencyBefore = try! NSRegularExpression(
            pattern: #"(?:^|[\s(„"«])(?:CHF|EUR|USD|GBP|SFr\.|Fr\.|€|\$|£) ?$"#
        )

        /// "CHF zwanzig", "€ zwanzig".
        private func currencyPrecedes(_ i: Int) -> Bool {
            let location = tokens[i].range.location
            let prefix = ns.substring(with: NSRange(location: max(0, location - 8), length: min(8, location)))
            return Self.currencyBefore.firstMatch(in: prefix, range: NSRange(prefix.startIndex..., in: prefix)) != nil
        }

        // MARK: Boundaries

        /// Token k and k + 1 are separated by one space.
        private func joined(_ k: Int) -> Bool {
            guard k >= 0, k + 1 < tokens.count else { return false }
            let end = NSMaxRange(tokens[k].range)
            return tokens[k + 1].range.location == end + 1 && ns.character(at: end) == 0x20
        }

        private func isLetter(_ unit: unichar) -> Bool {
            guard let scalar = Unicode.Scalar(unit) else { return false }
            return CharacterSet.letters.contains(scalar)
        }

        private func isDigit(_ unit: unichar) -> Bool { unit >= 0x30 && unit <= 0x39 }

        /// Not glued to a hyphen, slash, at sign, dot or digit: "Zwanzig-Euro-Schein",
        /// "tausend@firma.de", "www.zwanzig.de", "tausend/zwanzig".
        private func stands(alone range: NSRange) -> Bool {
            if range.location > 0 {
                let before = ns.character(at: range.location - 1)
                if isDigit(before) || isLetter(before) { return false }
                if let scalar = Unicode.Scalar(before), "-@._/\\#'\u{2019}".unicodeScalars.contains(scalar) { return false }
            }
            let end = NSMaxRange(range)
            if end < ns.length {
                let after = ns.character(at: end)
                if isDigit(after) { return false }
                if let scalar = Unicode.Scalar(after), "-@_/\\".unicodeScalars.contains(scalar) { return false }
                if after == 0x2E, end + 1 < ns.length {
                    let next = ns.character(at: end + 1)
                    if isLetter(next) || isDigit(next) { return false }
                }
            }
            return true
        }
    }
}
