import XCTest

final class TranscriptPostProcessorTests: XCTestCase {
    func testSharedCases() throws {
        try assertTextFixtures("TranscriptPostProcessor")
    }

    func testClassifierCorpus() throws {
        try assertTextFixtures("Language")
    }

    // MARK: Replacements over several lines

    func testSignatureReplacementKeepsLineBreakWithEveryStep() {
        let processor = TranscriptPostProcessor(
            replacements: [TermReplacement(spoken: "Grußformel", written: "Gute Grüße\nAnna")],
            swissSpelling: true
        )
        XCTAssertEqual(
            processor.process("Ich melde mich morgen. Grußformel."),
            "Ich melde mich morgen. Gute Grüsse\nAnna"
        )
    }

    func testFinalPeriodStaysAfterSingleLineReplacement() {
        XCTAssertFalse(TranscriptPostProcessor.swallowsFinalPeriod("n8n"))
        XCTAssertTrue(TranscriptPostProcessor.swallowsFinalPeriod("Gute Grüße\nAnna"))
        XCTAssertTrue(TranscriptPostProcessor.swallowsFinalPeriod("z. B."))
        XCTAssertFalse(TranscriptPostProcessor.swallowsFinalPeriod("  "))
    }

    func testCleanedRuleKeepsLinesOfWrittenSideOnly() {
        let rule = TermReplacement.cleaned(spoken: " Gruß\nformel ", written: "\n Gute Grüße\r\nAnna\rBlackboat \n")
        XCTAssertEqual(rule.spoken, "Gruß formel")
        XCTAssertEqual(rule.written, "Gute Grüße\nAnna\nBlackboat")
    }

    func testSavingNewRuleAppendsAndReplacesSameSpokenText() {
        let rules = [TermReplacement(spoken: "n acht n", written: "n8n"), TermReplacement(spoken: "kai", written: "KI")]
        let saved = TermReplacement.saving(TermReplacement(spoken: "N acht N", written: "N8N"), in: rules)
        XCTAssertEqual(saved, [TermReplacement(spoken: "kai", written: "KI"), TermReplacement(spoken: "N acht N", written: "N8N")])
    }

    func testSavingEditedRuleKeepsItsPlaceAndMayChangeSpokenSide() {
        let rules = [
            TermReplacement(spoken: "gs", written: "Gute Grüße\\nAnna"),
            TermReplacement(spoken: "kai", written: "KI"),
        ]
        let saved = TermReplacement.saving(
            TermReplacement(spoken: "Grußformel", written: "Gute Grüße\nAnna"),
            replacing: "gs",
            in: rules
        )
        XCTAssertEqual(saved, [
            TermReplacement(spoken: "Grußformel", written: "Gute Grüße\nAnna"),
            TermReplacement(spoken: "kai", written: "KI"),
        ])
    }

    func testSavingEditedRuleOntoAnotherSpokenTextLeavesOneRule() {
        let rules = [
            TermReplacement(spoken: "a", written: "1"),
            TermReplacement(spoken: "b", written: "2"),
            TermReplacement(spoken: "c", written: "3"),
        ]
        let saved = TermReplacement.saving(TermReplacement(spoken: "C", written: "4"), replacing: "a", in: rules)
        XCTAssertEqual(saved, [TermReplacement(spoken: "C", written: "4"), TermReplacement(spoken: "b", written: "2")])
    }

    func testSavingRuleWhoseOriginalIsGoneAppendsIt() {
        let rules = [TermReplacement(spoken: "a", written: "1")]
        let saved = TermReplacement.saving(TermReplacement(spoken: "b", written: "2"), replacing: "x", in: rules)
        XCTAssertEqual(saved, [TermReplacement(spoken: "a", written: "1"), TermReplacement(spoken: "b", written: "2")])
    }

    private let terms = ["Blackboat", "HubSpot", "Claude", "Copper", "iPhone", "n8n", "Jamf", "Magnussen"]
    private let threshold = TranscriptPostProcessor().correctionThreshold

    func testLongTranscriptWithManyTermsIsFast() {
        let sentence = "Ich habe mit Clawd gestern über den Export in Hub Spot gesprochen, und Kopper ist offen. "
            + "Wir treffen uns um zehn Uhr bei Magnusen im Büro, danach baue ich den Workflow "
            + "in n acht n und schicke dir die Zusammenfassung aufs iphone."
        let corrected = "Ich habe mit Claude gestern über den Export in HubSpot gesprochen, und Copper ist offen. "
            + "Wir treffen uns um zehn Uhr bei Magnussen im Büro, danach baue ich den Workflow "
            + "in n8n und schicke dir die Zusammenfassung aufs iPhone."
        let sentenceWords = sentence.split(separator: " ")
        let text = (0..<2_000).map { sentenceWords[$0 % sentenceWords.count] }.joined(separator: " ")

        // 100 terms: the usual ones plus made-up names.
        let syllables = ["ka", "lo", "mir", "ten", "dra", "vos", "bel", "quin", "sto", "ra", "pex", "ul", "fen"]
        let count = syllables.count
        let madeUp = (0..<(100 - terms.count)).map { index in
            (syllables[index % count] + syllables[(index / count + 5) % count] + syllables[(index * 7 + 3) % count]).capitalized
        }
        let manyTerms = terms + madeUp
        XCTAssertEqual(Set(manyTerms).count, 100)
        // Like the app's dictionary: the regular words are known, the misheard ones are not.
        let misheard: Set<String> = ["clawd", "kopper", "magnusen"]
        let known = Set(sentenceWords.map { $0.lowercased().trimmingCharacters(in: .punctuationCharacters) })
            .subtracting(misheard)

        var result = ""
        let elapsed = ContinuousClock().measure {
            result = TranscriptPostProcessor.applyCustomTerms(
                to: text,
                customTerms: manyTerms,
                threshold: threshold,
                isDictionaryWord: { known.contains($0.lowercased()) }
            )
        }
        XCTAssertTrue(result.hasPrefix(corrected), String(result.prefix(300)))
        #if DEBUG
        // Unoptimized test build: 1.9 to 2.8 s on an M1 Pro, so `xcodebuild test` failed there
        // every time. Quadratic matching would take far longer. An optimized build needs about
        // 5 ms on Apple silicon.
        let budget = Duration.seconds(5)
        #else
        let budget = Duration.milliseconds(50)
        #endif
        XCTAssertLessThan(elapsed, budget)
    }

    func testMatcherMetrics() throws {
        struct Metric: Decodable {
            let rule: String
            let input: String
            let other: String
            let expected: Double?
            let accuracy: Double?
        }
        let rows = try loadTextFixture([Metric].self, "metrics/terms")
        XCTAssertFalse(rows.isEmpty)
        for row in rows {
            let a = row.input, b = row.other
            let message = "\(row.rule): \(a), \(b)"
            switch row.rule {
            case "code": XCTAssertEqual(TranscriptPostProcessor.colognePhonetics(a), b, message)
            case "sameCode": XCTAssertEqual(TranscriptPostProcessor.colognePhonetics(a), TranscriptPostProcessor.colognePhonetics(b), message)
            case "aboveThreshold": XCTAssertGreaterThan(TranscriptPostProcessor.termSimilarity(a, b), threshold, message)
            case "aboveMargin": XCTAssertGreaterThanOrEqual(TranscriptPostProcessor.termSimilarity(a, b), threshold + 0.05, message)
            case "belowMargin": XCTAssertLessThanOrEqual(TranscriptPostProcessor.termSimilarity(a, b), threshold - 0.05, message)
            default:
                let value: Double
                switch row.rule {
                case "editDistance": value = Double(TranscriptPostProcessor.editDistance(a, b))
                case "similarity": value = TranscriptPostProcessor.termSimilarity(a, b)
                case "soundSimilarity": value = TranscriptPostProcessor.soundSimilarity(a, b)
                case "spellingSimilarity": value = TranscriptPostProcessor.spellingSimilarity(a, b)
                default: XCTFail(message); continue
                }
                XCTAssertEqual(value, try XCTUnwrap(row.expected), accuracy: row.accuracy ?? 0, message)
            }
        }
    }
}
