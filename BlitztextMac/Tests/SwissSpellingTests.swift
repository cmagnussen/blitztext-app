import XCTest

final class SwissSpellingTests: XCTestCase {
    func testSharedCases() throws {
        try assertTextFixtures("SwissSpelling")
    }

    func testGermanAndAustrianTextStaysExactly() {
        let text = "Die Straße kostet 1.250.000 Euro, CHF 23,50 und „heute“ sagt er ‚ja‘."
        let processor = TranscriptPostProcessor(correctCustomTerms: false, removeFillerWords: false)
        XCTAssertEqual(processor.process(text), text)

        for variant in [GermanVariant.automatic, .standard] {
            XCTAssertFalse(variant.isSwiss(systemIsSwiss: false))
        }
        XCTAssertFalse(GermanVariant.isSwiss(locale: Locale(identifier: "de_DE"), preferredLanguages: ["de-DE"]))
        XCTAssertFalse(GermanVariant.isSwiss(locale: Locale(identifier: "de_AT"), preferredLanguages: ["de-AT"]))
        XCTAssertEqual(SwissSpelling.addingRules(to: "Anweisung", isSwiss: false), "Anweisung")
    }

    func testWritingModesGetTheSwissRules() {
        XCTAssertTrue(SwissSpelling.addingRules(to: "Anweisung", isSwiss: true).hasSuffix(SwissSpelling.modelInstruction))
        let rules = SwissSpelling.modelInstruction
        XCTAssertTrue(rules.contains("Liechtenstein"))
        // A model once answered in Italian first: the spelling must not read as a language.
        XCTAssertTrue(rules.contains("Die Sprache bleibt"))
        // Amounts as pairs that keep their currency; examples all in Franken made "Euro" Franken.
        XCTAssertTrue(rules.contains("CHF 23,50 → CHF 23.50"))
        XCTAssertTrue(rules.contains("23,40 Euro → 23.40 Euro"))
        XCTAssertTrue(rules.contains("Euro bleibt Euro"))
        // Only quantities and amounts are grouped; `apply` cannot undo "80’331 München".
        XCTAssertTrue(rules.contains("Postleitzahlen"))
        XCTAssertTrue(rules.contains("(80331 München)"))
        // Swiss words stay; they are not asked for ("Fahrrad" stays "Fahrrad").
        XCTAssertTrue(rules.contains("Lass sie stehen"))
        XCTAssertFalse(rules.contains("wird Velo"))
    }

    /// The AppleLocale values macOS stores, with the first preferred language.
    func testSetupsAutomatischCovers() {
        let setups: [(locale: String, languages: [String], swiss: Bool)] = [
            ("de_CH", ["de-CH"], true),            // Region Schweiz, Deutsch (Schweiz)
            ("de_CH", ["de"], true),               // Region Schweiz, Deutsch
            ("en_CH", ["en-CH"], true),            // Region Schweiz, English
            ("fr_CH", ["fr-CH"], true),            // Region Schweiz, Français
            ("de_DE@rg=chzzzz", ["de"], true),     // Region Schweiz, set apart from the language
            ("en_US@rg=chzzzz", ["en-US"], true),
            ("de_DE", ["de-CH", "en"], true),      // Region Deutschland, Deutsch (Schweiz) first
            ("de_LI", ["de"], true),               // Liechtenstein
            ("de_DE", ["de-LI"], true),
            ("de_DE", ["gsw"], true),
            ("de_DE", ["de-DE"], false),           // Deutschland
            ("de_AT", ["de-AT"], false),           // Österreich
            ("de_DE", ["de", "de-CH"], false),     // only the first language counts
            ("de_CH@rg=dezzzz", ["de"], false),    // region set to Deutschland
            ("de_DE", ["fr-CH"], false),           // French (Switzerland) on a German Mac
        ]
        for setup in setups {
            XCTAssertEqual(
                GermanVariant.isSwiss(locale: Locale(identifier: setup.locale), preferredLanguages: setup.languages),
                setup.swiss,
                "\(setup.locale) \(setup.languages)"
            )
        }
    }

    func testAutomaticFollowsTheSystem() {
        XCTAssertTrue(GermanVariant.automatic.isSwiss(systemIsSwiss: true))
        XCTAssertFalse(GermanVariant.automatic.isSwiss(systemIsSwiss: false))
        XCTAssertTrue(GermanVariant.swiss.isSwiss(systemIsSwiss: false))
        XCTAssertFalse(GermanVariant.standard.isSwiss(systemIsSwiss: true))
    }

    func testLabels() {
        XCTAssertEqual(GermanVariant.automatic.label(systemIsSwiss: true), "Automatisch (Schweiz)")
        XCTAssertEqual(GermanVariant.automatic.label(systemIsSwiss: false), "Automatisch (Deutsch)")
        XCTAssertEqual(GermanVariant.standard.label(systemIsSwiss: true), "Deutsch")
        XCTAssertEqual(GermanVariant.swiss.label(systemIsSwiss: false), "Deutsch (Schweiz)")
    }

    func testDefaultIsAutomatic() throws {
        XCTAssertEqual(GermanVariant.current, .automatic)
        let decoded = try JSONDecoder().decode([GermanVariant].self, from: Data(#"["automatic","standard","swiss"]"#.utf8))
        XCTAssertEqual(decoded, [.automatic, .standard, .swiss])
    }
}
