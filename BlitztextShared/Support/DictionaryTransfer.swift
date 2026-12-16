import Foundation

// Shared by the macOS and iOS app: moves the dictionary between devices as plain text
// through the clipboard (Universal Clipboard, Notes, a message, AirDrop of text).
//
// Format: one term per line, then one line per replacement as "spoken -> written". A written
// side over several lines keeps its line breaks as "\n" (and a backslash as "\\"), so every
// entry stays on one line. Older app versions read "\n" as text.
// Nothing here touches settings or the clipboard; the views call `merge` on a copy of
// the settings and assign it, so a change is saved exactly like a manual edit.

enum DictionaryTransfer {
    struct Entries: Equatable {
        var terms: [String] = []
        var replacements: [TermReplacement] = []
        /// The text has term lines that read like sentences (for example a dictation left on the
        /// clipboard). Nothing was taken from it, so it cannot fill the dictionary with prose.
        var rejectedAsProse = false

        var isEmpty: Bool { terms.isEmpty && replacements.isEmpty }
    }

    /// What `merge` added, and what it found.
    struct MergeResult: Equatable {
        /// Terms and replacements that were not in the dictionary yet.
        var addedTerms = 0
        var addedReplacements = 0
        /// Entries read from the text, new or not.
        var found = 0
        /// Pasted rules that were left out because a rule with the same spoken text but a
        /// different written side already exists (the existing one stays).
        var keptDifferentReplacements = 0
        var rejectedAsProse = false

        /// "1 Begriff", "3 Begriffe".
        static func terms(_ count: Int) -> String {
            count == 1 ? L("1 Begriff") : L("\(count) Begriffe")
        }

        /// "1 Ersetzung", "3 Ersetzungen".
        static func replacements(_ count: Int) -> String {
            count == 1 ? L("1 Ersetzung") : L("\(count) Ersetzungen")
        }

        /// The line shown after an import.
        var message: String {
            if rejectedAsProse {
                return L("Das sieht nach normalem Text aus, nicht nach einem Wörterbuch. Es wurde nichts hinzugefügt.")
            }
            if found == 0 {
                return L("Im Text steht kein Wörterbuch. Erwartet wird ein Begriff pro Zeile, Ersetzungen als „gesprochen -> geschrieben“.")
            }
            var sentence: String
            if addedTerms == 0, addedReplacements == 0 {
                sentence = L("Alles davon steht schon im Wörterbuch.")
            } else {
                let terms = Self.terms(addedTerms)
                let rules = Self.replacements(addedReplacements)
                switch (addedTerms, addedReplacements) {
                case (_, 0): sentence = L("\(terms) hinzugefügt.")
                case (0, _): sentence = L("\(rules) hinzugefügt.")
                default: sentence = L("\(terms) und \(rules) hinzugefügt.")
                }
            }
            if keptDifferentReplacements > 0 {
                let rules = Self.replacements(keptDifferentReplacements)
                sentence += " " + L("\(rules) nicht übernommen, weil sie hier anders geschrieben wird.")
            }
            return sentence
        }
    }

    /// Separators between spoken and written side. The first one in a line counts, so the
    /// written side may contain another arrow.
    private static let separators = ["→", "->", "=>", "\t"]

    static let exportSeparator = " -> "

    /// A term is a name or a short phrase. Longer lines, or several words ending in a
    /// sentence mark, are prose.
    private static let maxTermWords = 5
    private static let maxTermLength = 60

    /// All terms first, then all replacements. Empty entries are left out.
    static func format(terms: [String], replacements: [TermReplacement]) -> String {
        var lines = terms
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && firstSeparator(in: $0) == nil }
        for rule in replacements {
            let spoken = rule.spoken.trimmingCharacters(in: .whitespacesAndNewlines)
            let written = rule.written.trimmingCharacters(in: .whitespacesAndNewlines)
            if spoken.isEmpty || written.isEmpty || firstSeparator(in: spoken) != nil { continue }
            lines.append(spoken + exportSeparator + escapeWritten(written))
        }
        return lines.joined(separator: "\n")
    }

    /// Entries `format` leaves out: a term or a spoken side that contains a separator would
    /// come back as a different rule on the other device, because the text has no escaping.
    static func unexportableCount(terms: [String], replacements: [TermReplacement]) -> Int {
        terms.filter { firstSeparator(in: $0.trimmingCharacters(in: .whitespacesAndNewlines)) != nil }.count
            + replacements.filter { firstSeparator(in: $0.spoken.trimmingCharacters(in: .whitespacesAndNewlines)) != nil }.count
    }

    /// The line shown after "Kopieren".
    static func copyMessage(terms: [String], replacements: [TermReplacement]) -> String {
        let skipped = unexportableCount(terms: terms, replacements: replacements)
        let termCount = terms.count - terms.filter { firstSeparator(in: $0.trimmingCharacters(in: .whitespacesAndNewlines)) != nil }.count
        let ruleCount = replacements.count - replacements.filter { firstSeparator(in: $0.spoken.trimmingCharacters(in: .whitespacesAndNewlines)) != nil }.count
        var message = L("\(MergeResult.terms(termCount)) und \(MergeResult.replacements(ruleCount)) kopiert.")
        if skipped > 0 {
            message += " " + (skipped == 1
                ? L("1 Eintrag enthält einen Pfeil oder Tab und wurde nicht kopiert.")
                : L("\(skipped) Einträge enthalten einen Pfeil oder Tab und wurden nicht kopiert."))
        }
        return message
    }

    /// Reads a pasted text. A line with a separator and text on both sides is a replacement,
    /// any other non-empty line is a term. A line with a separator but one empty side is
    /// skipped, so a half-typed rule never becomes a term with an arrow in it. If any term
    /// line reads like a sentence, the whole text is rejected (`rejectedAsProse`).
    static func parse(_ text: String) -> Entries {
        var entries = Entries()
        for rawLine in text.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty { continue }
            guard let split = firstSeparator(in: line) else {
                if looksLikeProse(line) { return Entries(rejectedAsProse: true) }
                entries.terms.append(line)
                continue
            }
            let spoken = line[..<split.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines)
            let written = line[split.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines)
            if spoken.isEmpty || written.isEmpty { continue }
            entries.replacements.append(TermReplacement(spoken: spoken, written: unescapeWritten(written)))
        }
        return entries
    }

    /// Adds what is new and keeps everything else as it is: nothing is replaced or removed.
    /// A term is new when no identical term exists (case-sensitive, like the manual field); a
    /// replacement is new when no rule has the same spoken text ignoring case, so an existing
    /// rule keeps its written side. Inside one text the first entry wins.
    static func merge(
        _ entries: Entries,
        terms: inout [String],
        replacements: inout [TermReplacement]
    ) -> MergeResult {
        var result = MergeResult(
            found: entries.terms.count + entries.replacements.count,
            rejectedAsProse: entries.rejectedAsProse
        )
        var knownTerms = Set(terms)
        for term in entries.terms where knownTerms.insert(term).inserted {
            terms.append(term)
            result.addedTerms += 1
        }
        var knownWritten = Dictionary(replacements.map { ($0.id, $0.written) }, uniquingKeysWith: { first, _ in first })
        for rule in entries.replacements {
            if let existing = knownWritten[rule.id] {
                if existing != rule.written { result.keptDifferentReplacements += 1 }
                continue
            }
            knownWritten[rule.id] = rule.written
            replacements.append(rule)
            result.addedReplacements += 1
        }
        return result
    }

    /// Line breaks become "\n", a backslash "\\", so a written side over several lines fits on
    /// one line and comes back unchanged.
    static func escapeWritten(_ written: String) -> String {
        var result = ""
        for character in written {
            switch character {
            case "\\": result += "\\\\"
            case _ where character.isNewline: result += "\\n"
            default: result.append(character)
            }
        }
        return result
    }

    /// Reverses `escapeWritten`. Any other backslash stays as it is, so older texts with a
    /// lone backslash read as before.
    static func unescapeWritten(_ text: String) -> String {
        var result = ""
        var iterator = text.makeIterator()
        while let character = iterator.next() {
            guard character == "\\" else {
                result.append(character)
                continue
            }
            switch iterator.next() {
            case "n": result += "\n"
            case "\\": result += "\\"
            case let next?: result += "\\" + String(next)
            case nil: result += "\\"
            }
        }
        return result
    }

    private static func looksLikeProse(_ line: String) -> Bool {
        let words = line.split(whereSeparator: \.isWhitespace).count
        if words > maxTermWords || line.count > maxTermLength { return true }
        return words > 1 && ".!?:;".contains(line.last ?? " ")
    }

    private static func firstSeparator(in line: String) -> Range<String.Index>? {
        separators
            .compactMap { line.range(of: $0) }
            .min { $0.lowerBound < $1.lowerBound }
    }
}
