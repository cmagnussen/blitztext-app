import XCTest

final class SpokenNumbersTests: XCTestCase {
    private func format(_ text: String, _ language: String = "de") -> String {
        SpokenNumbers.format(text, language: language)
    }

    private func check(_ cases: [(String, String)], file: StaticString = #filePath, line: UInt = #line) {
        for (input, expected) in cases {
            XCTAssertEqual(format(input), expected, "input: \(input)", file: file, line: line)
        }
    }

    // MARK: Compounds with hundert and tausend

    func testTheReportedExample() {
        XCTAssertEqual(format("Das kostet zwölftausendfünfhundert Franken."), "Das kostet 12500 Franken.")
    }

    func testCompoundsWithHundertAndTausend() {
        check([
            ("dreihundertzwanzig", "320"),
            ("Es sind dreihundertzwanzig geworden.", "Es sind 320 geworden."),
            ("einhundert", "100"),
            ("zweihundert", "200"),
            ("hundertzwanzig", "120"),
            ("einhunderteins", "101"),
            ("neunhundertneunundneunzig", "999"),
            ("zweitausend", "2000"),
            ("eintausend", "1000"),
            ("zweitausendfünf", "2005"),
            ("zweitausendfünfundzwanzig", "2025"),
            ("zwölftausend", "12000"),
            ("hunderttausend", "100000"),
            ("dreihunderttausend", "300000"),
            ("zweihundertdreitausend", "203000"),
            ("dreihundertzwölftausendvierhundertfünfundfünfzig", "312455"),
            ("neunhundertneunundneunzigtausendneunhundertneunundneunzig", "999999"),
            ("tausendeinhundert", "1100"),
            ("einundzwanzigtausend", "21000"),
        ])
    }

    func testYearsSpokenInHundreds() {
        check([
            ("neunzehnhundertneunundachtzig", "1989"),
            ("Im Jahr neunzehnhundert war das anders.", "Im Jahr 1900 war das anders."),
        ])
    }

    func testSwissSpellingOfTensIsUnderstood() {
        check([
            ("dreissigtausend", "30000"),
            ("dreißigtausend", "30000"),
            ("zweihundertdreissig", "230"),
        ])
    }

    func testCapitalisedAndSentenceStart() {
        check([
            ("Zwölftausendfünfhundert Franken", "12500 Franken"),
            ("Dreihundert Leute kamen.", "300 Leute kamen."),
            ("ZWEIHUNDERT", "200"),
        ])
    }

    func testMagnitudesSplitByTheRecognizer() {
        check([
            ("zwölftausend fünfhundert Franken", "12500 Franken"),
            ("zwölf tausend fünfhundert Franken", "12500 Franken"),
            ("drei hundert zwanzig", "320"),
            ("hundert zwanzig", "120"),
            ("zwei tausend", "2000"),
            ("zweitausend zwanzig", "2020"),
        ])
    }

    func testSplitWordsAreNotMerged() {
        // Only a magnitude joins words; "fünf zehn" is not 15.
        check([
            ("fünf zehn Leute", "fünf zehn Leute"),
            ("zwei drei vier", "zwei drei vier"),
            ("zwölftausend fünf Leute", "12000 fünf Leute"),
            ("vierzig fünf", "vierzig fünf"),
        ])
    }

    // MARK: Million and Milliarde

    func testExactMultiplesKeepTheWord() {
        check([
            ("zwei Millionen", "2 Millionen"),
            ("zwei Millionen Franken", "2 Millionen Franken"),
            ("eine Million Euro", "1 Million Euro"),
            ("mit einer Million Euro", "mit 1 Million Euro"),
            ("zwanzig Millionen", "20 Millionen"),
            ("zweihundert Millionen", "200 Millionen"),
            ("hundert Millionen Dollar", "100 Millionen Dollar"),
            ("eine Milliarde", "1 Milliarde"),
            ("zwei Milliarden", "2 Milliarden"),
            ("dreihundert Milliarden Euro", "300 Milliarden Euro"),
        ])
    }

    func testMillionsWithARemainderAreWrittenInFull() {
        check([
            ("zwei Millionen dreihunderttausend", "2300000"),
            ("zwei Millionen dreihunderttausend Euro", "2300000 Euro"),
            ("zwölf Millionen fünfhunderttausend", "12500000"),
            ("zwei Millionen zweihundert", "2000200"),
            ("zwei Milliarden dreihundert Millionen", "2300000000"),
            ("eine Million zweihunderttausend", "1200000"),
        ])
    }

    func testMillionsAreLeftAloneWithoutAMultiplier() {
        check([
            ("Millionen Menschen", "Millionen Menschen"),
            ("viele Millionen Euro", "viele Millionen Euro"),
            ("ein paar Millionen", "ein paar Millionen"),
            ("eine halbe Million", "eine halbe Million"),
            ("Millionenschaden", "Millionenschaden"),
            ("zwei Millionen vier Personen", "2 Millionen vier Personen"),
        ])
    }

    func testPluralMustMatchTheCount() {
        check([
            ("zwei Million", "zwei Million"),
            ("eine Millionen", "eine Millionen"),
        ])
    }

    // MARK: Units and currencies

    func testSmallNumbersBeforeAUnit() {
        check([
            ("zwanzig Euro", "20 Euro"),
            ("Das kostet zwanzig Euro.", "Das kostet 20 Euro."),
            ("fünf Prozent", "5 Prozent"),
            ("zwölf Kilometer", "12 Kilometer"),
            ("dreissig Franken", "30 Franken"),
            ("zwei Kilo Mehl", "2 Kilo Mehl"),
            ("achtzehn Grad", "18 Grad"),
            ("zehn Megabyte", "10 Megabyte"),
            ("fünfzig Cent", "50 Cent"),
            ("null Prozent", "0 Prozent"),
            ("einundzwanzig Meter", "21 Meter"),
            ("zwanzig CHF", "20 CHF"),
            ("zwanzig EUR", "20 EUR"),
            ("fünf km", "5 km"),
            ("hundert Prozent", "100 Prozent"),
            ("tausend Euro", "1000 Euro"),
        ])
    }

    func testArticleBeforeAUnitIsOne() {
        check([
            ("ein Kilometer", "1 Kilometer"),
            ("Ein Euro", "1 Euro"),
            ("eine Stunde", "eine Stunde"),
            ("einen Euro", "1 Euro"),
            ("ein Prozent", "1 Prozent"),
        ])
    }

    func testCurrencyCodeOrSignBeforeTheNumber() {
        check([
            ("CHF zwanzig", "CHF 20"),
            ("EUR fünfzig", "EUR 50"),
            ("€ zwanzig", "€ 20"),
            ("$ dreissig", "$ 30"),
            ("Fr. zwanzig", "Fr. 20"),
        ])
    }

    func testSymbolAfterTheNumber() {
        check([
            ("zwanzig %", "20 %"),
            ("dreissig €", "30 €"),
        ])
    }

    func testNumberAfterTheUnitBelongsToIt() {
        // "zwei Euro fünfzig" is 2,50 Euro; half-converted it would read worse than as said.
        check([
            ("zwei Euro fünfzig", "zwei Euro fünfzig"),
            ("ein Meter achtzig", "ein Meter achtzig"),
            ("drei Franken zwanzig", "drei Franken zwanzig"),
        ])
    }

    func testUnitsInCompoundsAndHyphensStay() {
        check([
            ("zwanzig Kilometerstand", "zwanzig Kilometerstand"),
            ("zwanzig Euro-Scheine", "zwanzig Euro-Scheine"),
            ("ein Euro-Stück", "ein Euro-Stück"),
            ("zwei Prozentpunkte", "2 Prozentpunkte"),
        ])
    }

    // MARK: Ranges

    func testRangesAreWrittenAlike() {
        check([
            ("zwanzig bis dreissig Euro", "20 bis 30 Euro"),
            ("zwischen fünf und zehn Prozent", "zwischen 5 und 10 Prozent"),
            ("von zwei bis drei Kilometer", "von 2 bis 3 Kilometer"),
            ("fünf bis zehn bis fünfzehn Prozent", "5 bis 10 bis 15 Prozent"),
            ("ein bis zwei Kilometer", "1 bis 2 Kilometer"),
            ("zwanzig bis dreihundert Leute", "20 bis 300 Leute"),
        ])
    }

    func testRangesWithoutAUnitStay() {
        check([
            ("zwei bis drei Personen", "zwei bis drei Personen"),
            ("zwischen fünf und zehn Leuten", "zwischen fünf und zehn Leuten"),
            ("fünf und zehn Euro", "fünf und 10 Euro"),
        ])
    }

    // MARK: Decimals

    func testDecimalsWithAUnit() {
        check([
            ("drei Komma fünf Prozent", "3,5 Prozent"),
            ("Das sind drei Komma fünf Prozent mehr.", "Das sind 3,5 Prozent mehr."),
            ("null Komma fünf Prozent", "0,5 Prozent"),
            ("zwei Komma null fünf Prozent", "2,05 Prozent"),
            ("zwölf Komma fünf Kilometer", "12,5 Kilometer"),
            ("eins Komma fünf Liter", "1,5 Liter"),
            ("zwei Komma fünf Millionen Euro", "2,5 Millionen Euro"),
            ("drei Komma eins vier Milliarden", "3,14 Milliarden"),
            ("hundertzwanzig Komma fünf Euro", "120,5 Euro"),
            ("drei bis vier Komma fünf Prozent", "3 bis 4,5 Prozent"),
        ])
    }

    /// Parakeet writes the spoken "Komma" as a punctuation comma ("Drei, fünf Prozent.").
    func testTheModelsCommaIsTheDecimalComma() {
        check([
            ("Drei, fünf Prozent.", "3,5 Prozent."),
            ("drei, fünf Prozent", "3,5 Prozent"),
            ("Das sind drei, fünf Prozent mehr.", "Das sind 3,5 Prozent mehr."),
            ("Null, fünf Prozent.", "0,5 Prozent."),
            ("Zwölf, fünf Kilometer", "12,5 Kilometer"),
            ("Hundertzwanzig, fünf Euro", "120,5 Euro"),
            ("Drei, fünf %", "3,5 %"),
            ("Zwei, fünf Liter Wasser", "2,5 Liter Wasser"),
            ("Eins, fünf Prozent", "1,5 Prozent"),
            // "Komma" kept as a word, with commas around it.
            ("Drei, Komma, fünf Prozent.", "3,5 Prozent."),
            ("Drei Komma, fünf Prozent.", "3,5 Prozent."),
            ("Drei, Komma fünf Prozent.", "3,5 Prozent."),
            ("Drei Komma fünf Prozent.", "3,5 Prozent."),
            ("Zwei, Komma fünf Millionen Euro", "2,5 Millionen Euro"),
            ("Zwei, Komma null fünf Prozent", "2,05 Prozent"),
            // Digits the recognizer wrote without the decimal comma.
            ("3, 5 Prozent", "3,5 Prozent"),
            ("3 Komma 5 Prozent", "3,5 Prozent"),
            ("Das sind 12, 5 Kilometer.", "Das sind 12,5 Kilometer."),
            ("3,5 Prozent", "3,5 Prozent"),
        ])
    }

    func testListsAndPlainCommasStay() {
        check([
            ("drei, fünf, sieben Äpfel", "drei, fünf, sieben Äpfel"),
            ("Drei, fünf Äpfel", "Drei, fünf Äpfel"),
            ("drei, fünf Personen", "drei, fünf Personen"),
            ("zwei, drei, vier Prozent", "zwei, drei, 4 Prozent"),
            ("3, 5, 7 Prozent", "3, 5, 7 Prozent"),
            ("3, 5 Äpfel", "3, 5 Äpfel"),
            ("Ich habe drei, fünf Minuten Zeit.", "Ich habe drei, fünf Minuten Zeit."),
            // Only a single digit after the comma; "fünfzig" could be 0,5 or 0,50.
            ("drei, fünfzig Euro", "drei, 50 Euro"),
            ("Eins, zwei, drei Euro", "Eins, zwei, 3 Euro"),
            // The article is not a number here.
            ("ein, fünf Prozent", "ein, 5 Prozent"),
            // The number after the unit belongs to it.
            ("drei, fünf Euro fünfzig", "drei, fünf Euro fünfzig"),
        ])
    }

    func testDecimalsWithoutAUnitStay() {
        check([
            ("drei Komma fünf", "drei Komma fünf"),
            ("Version drei Komma fünf ist da.", "Version drei Komma fünf ist da."),
            ("drei Komma fünf Wasser", "drei Komma fünf Wasser"),
        ])
    }

    func testUnreadableDecimalsStayAsSaid() {
        check([
            // A fraction spoken as one number is ambiguous (0,5 or 0,50), so nothing changes.
            ("drei Komma fünfzig Euro", "drei Komma fünfzig Euro"),
            ("dreihundert Komma fünfhundert Euro", "dreihundert Komma fünfhundert Euro"),
            ("dreihundert Komma", "dreihundert Komma"),
            ("Hallo Komma wie geht es dir", "Hallo Komma wie geht es dir"),
        ])
    }

    // MARK: Staying as words

    func testSmallStandaloneNumbersStay() {
        check([
            ("zwei Personen", "zwei Personen"),
            ("Wir sind zu dritt, nicht zu viert.", "Wir sind zu dritt, nicht zu viert."),
            ("eins", "eins"),
            ("einer", "einer"),
            ("ein Haus", "ein Haus"),
            ("eine Frau", "eine Frau"),
            ("zehn Minuten", "zehn Minuten"),
            ("vierundzwanzig Stunden", "vierundzwanzig Stunden"),
            ("zwölf Uhr", "zwölf Uhr"),
            ("fünf Uhr dreißig", "fünf Uhr dreißig"),
            ("neunundneunzig", "neunundneunzig"),
            ("Die drei Fragezeichen", "Die drei Fragezeichen"),
            ("null Ahnung", "null Ahnung"),
            ("Ich habe zwanzig Mails bekommen.", "Ich habe zwanzig Mails bekommen."),
        ])
    }

    func testOrdinalsAndIdiomsStay() {
        check([
            ("auf einen Blick", "auf einen Blick"),
            ("zweimal", "zweimal"),
            ("dreimal so viel", "dreimal so viel"),
            ("das zweite Mal", "das zweite Mal"),
            ("der zwanzigste Mai", "der zwanzigste Mai"),
            ("zweihundertste", "zweihundertste"),
            ("tausendste", "tausendste"),
            ("zweitausendster Besucher", "zweitausendster Besucher"),
            ("Ein Drittel der Leute", "Ein Drittel der Leute"),
            ("Einer von zehn", "Einer von zehn"),
            ("Das ist die Nummer eins.", "Das ist die Nummer eins."),
            ("Hunderte Menschen", "Hunderte Menschen"),
            ("Tausende Euro", "Tausende Euro"),
            ("hundertprozentig sicher", "hundertprozentig sicher"),
            ("tausendfach", "tausendfach"),
            ("hundertmal", "hundertmal"),
            ("Dreitausender", "Dreitausender"),
            ("tausendundeine Nacht", "tausendundeine Nacht"),
            ("hunderteinhalb", "hunderteinhalb"),
        ])
    }

    func testBareHundertAndTausendNeedAUnit() {
        check([
            ("tausend Dank", "tausend Dank"),
            ("Tausend Dank für alles", "Tausend Dank für alles"),
            ("hundert Gründe", "hundert Gründe"),
            ("Hundert", "Hundert"),
        ])
    }

    func testNumbersGluedToOtherCharactersStay() {
        check([
            ("Zwanzig-Euro-Schein", "Zwanzig-Euro-Schein"),
            ("dreihundert-Franken-Note", "dreihundert-Franken-Note"),
            ("tausend@firma.de", "tausend@firma.de"),
            ("www.zweitausend.de", "www.zweitausend.de"),
            ("tausend/zwanzig", "tausend/zwanzig"),
            ("zweihundert2", "zweihundert2"),
        ])
    }

    func testDigitsAreLeftAlone() {
        check([
            ("20 Euro", "20 Euro"),
            ("12500 Franken", "12500 Franken"),
            ("12.500 Franken", "12.500 Franken"),
            ("3,5 Prozent", "3,5 Prozent"),
            ("2 Millionen", "2 Millionen"),
        ])
    }

    // MARK: Several numbers in one text

    func testSeveralNumbersInOneText() {
        XCTAssertEqual(
            format("Das Budget ist zwei Millionen Franken, davon zwanzig Prozent für Marketing und dreihundert Euro für Kaffee."),
            "Das Budget ist 2 Millionen Franken, davon 20 Prozent für Marketing und 300 Euro für Kaffee."
        )
        XCTAssertEqual(
            format("Wir haben zwei Personen, aber zwölftausend Euro und zehn Minuten."),
            "Wir haben zwei Personen, aber 12000 Euro und zehn Minuten."
        )
    }

    func testMultipleLines() {
        XCTAssertEqual(
            format("Erstens zwanzig Euro.\nZweitens dreihundert Franken."),
            "Erstens 20 Euro.\nZweitens 300 Franken."
        )
    }

    func testTextWithoutNumbersIsUntouched() {
        let text = "Wir treffen uns morgen im Büro.\n\nDanach gehen wir essen."
        XCTAssertEqual(format(text), text)
        XCTAssertEqual(format(""), "")
        XCTAssertEqual(format("   "), "   ")
    }

    func testDecomposedUmlautsAreRead() {
        // "fünf" as "u" plus a combining diaeresis, as some recognizers write it.
        XCTAssertEqual(format("fu\u{0308}nf Prozent"), "5 Prozent")
    }

    // MARK: Language

    func testOnlyGerman() {
        XCTAssertEqual(format("zwölftausendfünfhundert Franken", "en"), "zwölftausendfünfhundert Franken")
        XCTAssertEqual(format("twelve thousand five hundred francs", "en"), "twelve thousand five hundred francs")
        XCTAssertEqual(format("twenty euros", "en"), "twenty euros")
        XCTAssertEqual(format("zwanzig Euro", "en-US"), "zwanzig Euro")
        XCTAssertEqual(format("zwanzig Euro", "de-CH"), "20 Euro")
        XCTAssertEqual(format("zwanzig Euro", "DE"), "20 Euro")
    }

    func testEnglishWordsAreNeverNumbers() {
        check([
            ("one hundred", "one hundred"),
            ("a thousand times", "a thousand times"),
            ("five percent", "five percent"),
        ])
    }

    // MARK: Whole pipeline

    private func processor(swiss: Bool = false, language: String = "de") -> TranscriptPostProcessor {
        TranscriptPostProcessor(language: language, swissSpelling: swiss)
    }

    func testPipelineStandardGerman() {
        XCTAssertEqual(
            processor().process("Das kostet zwölftausendfünfhundert Franken."),
            "Das kostet 12500 Franken."
        )
    }

    func testPipelineSwissGroupsTheConvertedNumber() {
        let p = processor(swiss: true)
        XCTAssertEqual(p.process("Das kostet zwölftausendfünfhundert Franken."), "Das kostet 12’500 Franken.")
        XCTAssertEqual(p.process("zwölftausendfünfhundert Franken"), "12’500 Franken")
        XCTAssertEqual(p.process("Wir zahlen CHF zwölftausendfünfhundert."), "Wir zahlen CHF 12’500.")
        XCTAssertEqual(p.process("Das sind zwei Millionen dreihunderttausend Euro."), "Das sind 2’300’000 Euro.")
        XCTAssertEqual(p.process("Das sind zwei Millionen Franken."), "Das sind 2 Millionen Franken.")
        XCTAssertEqual(p.process("Das sind zwanzig Franken."), "Das sind 20 Franken.")
        XCTAssertEqual(p.process("Es sind drei Komma fünf Prozent."), "Es sind 3,5 Prozent.")
    }

    func testPipelineModelCommaAsDecimalComma() {
        XCTAssertEqual(processor().process("Drei, fünf Prozent."), "3,5 Prozent.")
        let swiss = processor(swiss: true)
        // Percent keeps the comma, an amount with two decimals gets the Swiss point.
        XCTAssertEqual(swiss.process("Drei, fünf Prozent."), "3,5 Prozent.")
        XCTAssertEqual(swiss.process("Zwei Komma fünf null Franken."), "2.50 Franken.")
        XCTAssertEqual(swiss.process("Zwei, fünf Franken."), "2,5 Franken.")
        XCTAssertEqual(processor().process("Zwei Komma fünf null Franken."), "2,50 Franken.")
        XCTAssertEqual(processor().process("Wir kaufen drei, fünf, sieben Äpfel."), "Wir kaufen drei, fünf, sieben Äpfel.")
    }

    func testPipelineKeepsSmallNumbersAsWords() {
        XCTAssertEqual(processor().process("Wir sind zwei Personen."), "Wir sind zwei Personen.")
        XCTAssertEqual(processor(swiss: true).process("Wir sind zwei Personen."), "Wir sind zwei Personen.")
    }

    func testPipelineEnglishIsUntouched() {
        XCTAssertEqual(
            processor(language: "en").process("It costs zwölftausendfünfhundert Franken."),
            "It costs zwölftausendfünfhundert Franken."
        )
        var automatic = processor()
        automatic.language = TranscriptPostProcessor.automaticLanguage
        XCTAssertEqual(
            automatic.process("It costs twelve thousand five hundred dollars, nothing more than that."),
            "It costs twelve thousand five hundred dollars, nothing more than that."
        )
    }

    func testPipelineAutomaticLanguageResolvesGerman() {
        var automatic = processor()
        automatic.language = TranscriptPostProcessor.automaticLanguage
        XCTAssertEqual(
            automatic.process("Das Angebot liegt bei zwölftausendfünfhundert Franken, mehr geht nicht."),
            "Das Angebot liegt bei 12500 Franken, mehr geht nicht."
        )
    }

    func testPipelineRunsAfterFixedReplacements() {
        var p = processor()
        p.replacements = [TermReplacement(spoken: "zwanzig euro", written: "20 €")]
        XCTAssertEqual(p.process("Das kostet zwanzig Euro."), "Das kostet 20 €.")
    }

    func testPipelineTimesAreStillTimes() {
        XCTAssertEqual(
            processor().process("Der Slot ist von 16 Uhr 45 bis 17 Uhr 5 und kostet zwanzig Euro."),
            "Der Slot ist von 16:45 bis 17:05 Uhr und kostet 20 Euro."
        )
    }
}
