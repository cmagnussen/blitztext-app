import XCTest

final class ParakeetScriptHintTests: XCTestCase {
    // MARK: - Script check

    func testCyrillicAndGreekTranscriptsStay() {
        XCTAssertFalse(ParakeetScriptHint.needsHintedDecode("Здравствуйте, сегодня мы обсуждаем новый проект и сроки поставки."))
        XCTAssertFalse(ParakeetScriptHint.needsHintedDecode("Привіт! Сьогодні ми говоримо про новий проєкт і терміни постачання."))
        XCTAssertFalse(ParakeetScriptHint.needsHintedDecode("Здравейте, как сте?"))
        XCTAssertFalse(ParakeetScriptHint.needsHintedDecode("Καλημέρα, τι κάνετε;"))
    }

    func testLatinTranscriptsNeedNoSecondDecode() {
        XCTAssertFalse(ParakeetScriptHint.needsHintedDecode("Wir treffen uns um 16:45 Uhr im Büro."))
        XCTAssertFalse(ParakeetScriptHint.needsHintedDecode("Dzień dobry, jak się masz?"))
        XCTAssertFalse(ParakeetScriptHint.needsHintedDecode("Příliš žluťoučký kůň úpěl ďábelské ódy."))
        XCTAssertFalse(ParakeetScriptHint.needsHintedDecode("Ça coûte 20 €, señor."))
    }

    func testLatinWithStrayCyrillicOrGreekLettersIsDecodedAgain() {
        // Polish speech drifting into Cyrillic letters, the case the hint exists for.
        XCTAssertTrue(ParakeetScriptHint.needsHintedDecode("Dzień dobry, jak sie масz?"))
        XCTAssertTrue(ParakeetScriptHint.needsHintedDecode("Wir sehen uns morgen, ок?"))
        XCTAssertTrue(ParakeetScriptHint.needsHintedDecode("Das kostet etwa 20 Euro, λ."))
    }

    func testMostlyCyrillicWithLatinWordsStays() {
        XCTAssertFalse(ParakeetScriptHint.needsHintedDecode("Отправь мне ссылку на Zoom, пожалуйста."))
    }

    func testNoLettersNeedNoSecondDecode() {
        XCTAssertFalse(ParakeetScriptHint.needsHintedDecode(""))
        XCTAssertFalse(ParakeetScriptHint.needsHintedDecode("2, 6, 00."))
        XCTAssertFalse(ParakeetScriptHint.needsHintedDecode("12:30 – 14:00"))
    }

    func testAnEvenSplitStays() {
        XCTAssertFalse(ParakeetScriptHint.needsHintedDecode("ab вг"))
    }

    func testOtherScriptsAreIgnored() {
        XCTAssertNil(ParakeetScriptHint.script(of: "日"))
        XCTAssertNil(ParakeetScriptHint.script(of: "ع"))
        XCTAssertNil(ParakeetScriptHint.script(of: "7"))
        XCTAssertEqual(ParakeetScriptHint.script(of: "ß"), .latin)
        XCTAssertEqual(ParakeetScriptHint.script(of: "ґ"), .cyrillic)
        XCTAssertEqual(ParakeetScriptHint.script(of: "ω"), .greek)
    }

    // MARK: - Decode order

    private final class Decoder {
        var hints: [String?] = []
        let results: [String?: String]

        init(_ results: [String?: String]) {
            self.results = results
        }

        func decode(_ hint: String?) async throws -> String {
            hints.append(hint)
            return results[hint] ?? ""
        }
    }

    private func run(_ decoder: Decoder, hint: String?, hintIsLatin: Bool = true) async throws -> String {
        try await ParakeetScriptHint.decode(hint: hint, hintIsLatin: hintIsLatin, text: { $0 }, decode: decoder.decode)
    }

    func testCyrillicSpeechKeepsTheUnhintedDecode() async throws {
        let decoder = Decoder([nil: "Привіт! Сьогодні ми говоримо.", "de": "Vit!"])
        let text = try await run(decoder, hint: "de")
        XCTAssertEqual(text, "Привіт! Сьогодні ми говоримо.")
        XCTAssertEqual(decoder.hints, [nil])
    }

    func testGermanSpeechNeedsOneDecode() async throws {
        let decoder = Decoder([nil: "Wir treffen uns morgen.", "de": "Wir treffen uns morgen."])
        let text = try await run(decoder, hint: "de")
        XCTAssertEqual(text, "Wir treffen uns morgen.")
        XCTAssertEqual(decoder.hints, [nil])
    }

    func testDriftIsDecodedAgainWithTheHint() async throws {
        let decoder = Decoder([nil: "Dzień dobry, jak sie масz?", "pl": "Dzień dobry, jak się masz?"])
        let text = try await run(decoder, hint: "pl")
        XCTAssertEqual(text, "Dzień dobry, jak się masz?")
        XCTAssertEqual(decoder.hints, [nil, "pl"])
    }

    func testNoHintMeansOneDecodeWithoutHint() async throws {
        let decoder = Decoder([nil: "Dzień dobry, jak sie масz?"])
        let text = try await run(decoder, hint: nil)
        XCTAssertEqual(text, "Dzień dobry, jak sie масz?")
        XCTAssertEqual(decoder.hints, [nil])
    }

    func testAHintOutsideLatinGoesStraightToTheModel() async throws {
        let decoder = Decoder([nil: "Privet", "ru": "Привет"])
        let text = try await run(decoder, hint: "ru", hintIsLatin: false)
        XCTAssertEqual(text, "Привет")
        XCTAssertEqual(decoder.hints, ["ru"])
    }

    func testAFailingDecodeIsThrown() async {
        struct Failure: Error {}
        do {
            _ = try await ParakeetScriptHint.decode(
                hint: "de", hintIsLatin: true, text: { (text: String) in text },
                decode: { (_: String?) async throws -> String in throw Failure() })
            XCTFail("expected an error")
        } catch {
            XCTAssertTrue(error is Failure)
        }
    }
}
