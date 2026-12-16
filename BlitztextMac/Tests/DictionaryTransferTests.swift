import XCTest

final class DictionaryTransferTests: XCTestCase {
    private func rule(_ spoken: String, _ written: String) -> TermReplacement {
        TermReplacement(spoken: spoken, written: written)
    }

    // MARK: Format

    func testFormatWritesTermsFirstThenReplacements() {
        let text = DictionaryTransfer.format(
            terms: ["Blackboat", "Parakeet"],
            replacements: [rule("n acht n", "n8n"), rule("Bie Os", "bOS")]
        )
        XCTAssertEqual(text, "Blackboat\nParakeet\nn acht n -> n8n\nBie Os -> bOS")
    }

    func testFormatOfEmptyDictionaryIsEmpty() {
        XCTAssertEqual(DictionaryTransfer.format(terms: [], replacements: []), "")
    }

    func testFormatSkipsEmptyEntries() {
        let text = DictionaryTransfer.format(
            terms: ["  ", "Claude"],
            replacements: [rule("", "x"), rule("y", " "), rule("n acht n", "n8n")]
        )
        XCTAssertEqual(text, "Claude\nn acht n -> n8n")
    }

    func testRoundTripKeepsEverything() {
        let terms = ["Blackboat", "Köln", "OpenAI"]
        let rules = [rule("n acht n", "n8n"), rule("zoom call", "Zoom-Call")]
        let parsed = DictionaryTransfer.parse(DictionaryTransfer.format(terms: terms, replacements: rules))
        XCTAssertEqual(parsed.terms, terms)
        XCTAssertEqual(parsed.replacements, rules)
    }

    // MARK: Parse

    func testParseAcceptsAllSeparators() {
        let parsed = DictionaryTransfer.parse("a -> b\nc → d\ne => f\ng\th\ni->j\nk→l")
        XCTAssertEqual(parsed.terms, [])
        XCTAssertEqual(parsed.replacements, [
            rule("a", "b"), rule("c", "d"), rule("e", "f"), rule("g", "h"), rule("i", "j"), rule("k", "l"),
        ])
    }

    func testParseTrimsAndSkipsEmptyLines() {
        let parsed = DictionaryTransfer.parse("\n  Claude  \n\n \t \n   n acht n   ->   n8n  \n")
        XCTAssertEqual(parsed.terms, ["Claude"])
        XCTAssertEqual(parsed.replacements, [rule("n acht n", "n8n")])
    }

    func testParseHandlesWindowsAndOldMacLineEndings() {
        let parsed = DictionaryTransfer.parse("A\r\nB\rC -> D")
        XCTAssertEqual(parsed.terms, ["A", "B"])
        XCTAssertEqual(parsed.replacements, [rule("C", "D")])
    }

    func testParseSplitsAtTheFirstSeparatorOnly() {
        let parsed = DictionaryTransfer.parse("pfeil -> a -> b\nx => y → z")
        XCTAssertEqual(parsed.replacements, [rule("pfeil", "a -> b"), rule("x", "y → z")])
    }

    func testParseSkipsHalfTypedRules() {
        let parsed = DictionaryTransfer.parse("-> n8n\nn acht n ->\n->\nBlackboat")
        XCTAssertEqual(parsed.terms, ["Blackboat"])
        XCTAssertEqual(parsed.replacements, [])
    }

    func testParseKeepsInnerSpacesAndSingleHyphens() {
        let parsed = DictionaryTransfer.parse("E-Mail Marketing\nSpace-Bar -> Leertaste")
        XCTAssertEqual(parsed.terms, ["E-Mail Marketing"])
        XCTAssertEqual(parsed.replacements, [rule("Space-Bar", "Leertaste")])
    }

    func testParseOfEmptyTextIsEmpty() {
        XCTAssertTrue(DictionaryTransfer.parse("").isEmpty)
        XCTAssertTrue(DictionaryTransfer.parse(" \n\t\n ").isEmpty)
    }

    func testParseRejectsProseAsAWhole() {
        let sentence = DictionaryTransfer.parse("Blackboat\nHallo Paul, kannst du mir das bitte schicken?")
        XCTAssertTrue(sentence.rejectedAsProse)
        XCTAssertTrue(sentence.isEmpty)
        XCTAssertTrue(DictionaryTransfer.parse("Das war ein guter Tag.").rejectedAsProse)
        XCTAssertTrue(DictionaryTransfer.parse("eins zwei drei vier fünf sechs").rejectedAsProse)
        XCTAssertTrue(DictionaryTransfer.parse(String(repeating: "a", count: 61)).rejectedAsProse)
    }

    func testParseAcceptsShortTermsWithPunctuation() {
        let parsed = DictionaryTransfer.parse("Dr.\nAmazon Web Services Europe GmbH\nWas ist los -> Hallo, wie geht es dir heute Abend?")
        XCTAssertFalse(parsed.rejectedAsProse)
        XCTAssertEqual(parsed.terms, ["Dr.", "Amazon Web Services Europe GmbH"])
        XCTAssertEqual(parsed.replacements.count, 1)
    }

    func testMergeOfProseAddsNothingAndSaysSo() {
        var terms = ["Alt"]
        var rules: [TermReplacement] = []
        let result = DictionaryTransfer.merge(
            DictionaryTransfer.parse("Das ist ein ganzer Satz, der nicht ins Wörterbuch gehört."),
            terms: &terms,
            replacements: &rules
        )
        XCTAssertEqual(terms, ["Alt"])
        XCTAssertTrue(result.rejectedAsProse)
        XCTAssertEqual(result.message, "Das sieht nach normalem Text aus, nicht nach einem Wörterbuch. Es wurde nichts hinzugefügt.")
    }

    func testFormatLeavesOutEntriesThatWouldComeBackAsADifferentRule() {
        let terms = ["A->B", "Claude"]
        let rules = [rule("x → y", "z"), rule("n acht n", "n8n"), rule("pfeil", "a -> b")]
        let text = DictionaryTransfer.format(terms: terms, replacements: rules)
        XCTAssertEqual(text, "Claude\nn acht n -> n8n\npfeil -> a -> b")
        let parsed = DictionaryTransfer.parse(text)
        XCTAssertEqual(parsed.terms, ["Claude"])
        XCTAssertEqual(parsed.replacements, [rule("n acht n", "n8n"), rule("pfeil", "a -> b")])
        XCTAssertEqual(DictionaryTransfer.unexportableCount(terms: terms, replacements: rules), 2)
        XCTAssertEqual(
            DictionaryTransfer.copyMessage(terms: terms, replacements: rules),
            "1 Begriff und 2 Ersetzungen kopiert. 2 Einträge enthalten einen Pfeil oder Tab und wurden nicht kopiert."
        )
    }

    func testCopyMessageWithoutSkippedEntries() {
        XCTAssertEqual(
            DictionaryTransfer.copyMessage(terms: ["A", "B"], replacements: [rule("x", "y")]),
            "2 Begriffe und 1 Ersetzung kopiert."
        )
    }

    func testMergeReportsRulesKeptBecauseTheyDiffer() {
        var terms: [String] = []
        var rules = [rule("kai", "Kai")]
        let result = DictionaryTransfer.merge(
            DictionaryTransfer.parse("kai -> KI\nKAI -> Kai\nzoom call -> Zoom-Call"),
            terms: &terms,
            replacements: &rules
        )
        XCTAssertEqual(rules, [rule("kai", "Kai"), rule("zoom call", "Zoom-Call")])
        XCTAssertEqual(result.addedReplacements, 1)
        XCTAssertEqual(result.keptDifferentReplacements, 1)
        XCTAssertEqual(result.message, "1 Ersetzung hinzugefügt. 1 Ersetzung nicht übernommen, weil sie hier anders geschrieben wird.")
        var same = [rule("kai", "Kai")]
        let onlyConflict = DictionaryTransfer.merge(DictionaryTransfer.parse("kai -> KI"), terms: &terms, replacements: &same)
        XCTAssertEqual(onlyConflict.message, "Alles davon steht schon im Wörterbuch. 1 Ersetzung nicht übernommen, weil sie hier anders geschrieben wird.")
    }

    // MARK: Merge

    func testMergeAddsNewEntriesAndKeepsExistingOnes() {
        var terms = ["Blackboat"]
        var rules = [rule("n acht n", "n8n")]
        let entries = DictionaryTransfer.parse("Blackboat\nParakeet\nzoom call -> Zoom-Call\nn acht n -> N8N")
        let result = DictionaryTransfer.merge(entries, terms: &terms, replacements: &rules)
        XCTAssertEqual(result, DictionaryTransfer.MergeResult(addedTerms: 1, addedReplacements: 1, found: 4, keptDifferentReplacements: 1))
        XCTAssertEqual(terms, ["Blackboat", "Parakeet"])
        // The existing rule keeps its written side, nothing is replaced.
        XCTAssertEqual(rules, [rule("n acht n", "n8n"), rule("zoom call", "Zoom-Call")])
    }

    func testMergeComparesSpokenTextIgnoringCaseAndTermsExactly() {
        var terms = ["Claude"]
        var rules = [rule("Bie Os", "bOS")]
        let entries = DictionaryTransfer.parse("claude\nClaude\nbie os -> BOS")
        let result = DictionaryTransfer.merge(entries, terms: &terms, replacements: &rules)
        XCTAssertEqual(terms, ["Claude", "claude"])
        XCTAssertEqual(rules, [rule("Bie Os", "bOS")])
        XCTAssertEqual(result.addedTerms, 1)
        XCTAssertEqual(result.addedReplacements, 0)
    }

    func testMergeFirstEntryInTextWins() {
        var terms: [String] = []
        var rules: [TermReplacement] = []
        let entries = DictionaryTransfer.parse("A\nA\nx -> 1\nX -> 2")
        let result = DictionaryTransfer.merge(entries, terms: &terms, replacements: &rules)
        XCTAssertEqual(terms, ["A"])
        XCTAssertEqual(rules, [rule("x", "1")])
        XCTAssertEqual(result.addedTerms, 1)
        XCTAssertEqual(result.addedReplacements, 1)
    }

    func testMergeTwiceAddsNothingTheSecondTime() {
        var terms: [String] = []
        var rules: [TermReplacement] = []
        let entries = DictionaryTransfer.parse("A\nb -> c")
        _ = DictionaryTransfer.merge(entries, terms: &terms, replacements: &rules)
        let second = DictionaryTransfer.merge(entries, terms: &terms, replacements: &rules)
        XCTAssertEqual(second.addedTerms + second.addedReplacements, 0)
        XCTAssertEqual(terms, ["A"])
        XCTAssertEqual(rules, [rule("b", "c")])
    }

    func testMergeNeverRemovesAnything() {
        var terms = ["Alt", "Älter"]
        var rules = [rule("a", "b")]
        _ = DictionaryTransfer.merge(DictionaryTransfer.parse("Neu"), terms: &terms, replacements: &rules)
        XCTAssertEqual(terms, ["Alt", "Älter", "Neu"])
        XCTAssertEqual(rules, [rule("a", "b")])
    }

    // MARK: Message

    func testMessages() {
        typealias R = DictionaryTransfer.MergeResult
        XCTAssertEqual(R(addedTerms: 3, addedReplacements: 2, found: 5).message, "3 Begriffe und 2 Ersetzungen hinzugefügt.")
        XCTAssertEqual(R(addedTerms: 1, addedReplacements: 1, found: 2).message, "1 Begriff und 1 Ersetzung hinzugefügt.")
        XCTAssertEqual(R(addedTerms: 4, addedReplacements: 0, found: 9).message, "4 Begriffe hinzugefügt.")
        XCTAssertEqual(R(addedTerms: 0, addedReplacements: 1, found: 1).message, "1 Ersetzung hinzugefügt.")
        XCTAssertEqual(R(addedTerms: 0, addedReplacements: 0, found: 7).message, "Alles davon steht schon im Wörterbuch.")
        XCTAssertTrue(R().message.hasPrefix("Im Text steht kein Wörterbuch."))
    }

    // MARK: Several lines

    func testFormatWritesLineBreaksAsEscapes() {
        let text = DictionaryTransfer.format(terms: [], replacements: [rule("Grußformel", "Gute Grüße\nAnna")])
        XCTAssertEqual(text, "Grußformel -> Gute Grüße\\nAnna")
    }

    func testRoundTripKeepsLineBreaksAndBackslashes() {
        let rules = [
            rule("Grußformel", "Gute Grüße\nAnna\nBlackboat"),
            rule("Windows", "Gute Grüße\r\nAnna"),
            rule("Pfad", "C:\\new\\Ordner"),
            rule("Escape", "ein \\n bleibt Text"),
        ]
        let parsed = DictionaryTransfer.parse(DictionaryTransfer.format(terms: ["Blackboat"], replacements: rules))
        XCTAssertEqual(parsed.terms, ["Blackboat"])
        XCTAssertEqual(parsed.replacements, [
            rule("Grußformel", "Gute Grüße\nAnna\nBlackboat"),
            rule("Windows", "Gute Grüße\nAnna"),
            rule("Pfad", "C:\\new\\Ordner"),
            rule("Escape", "ein \\n bleibt Text"),
        ])
    }

    func testParseReadsTypedLineBreakEscape() {
        let parsed = DictionaryTransfer.parse("gs -> Gute Grüße\\nAnna")
        XCTAssertEqual(parsed.replacements, [rule("gs", "Gute Grüße\nAnna")])
    }

    func testParseKeepsOtherBackslashes() {
        let parsed = DictionaryTransfer.parse("smiley -> ¯\\_(ツ)_/¯\nende -> Schluss\\")
        XCTAssertEqual(parsed.replacements, [rule("smiley", "¯\\_(ツ)_/¯"), rule("ende", "Schluss\\")])
    }
}
