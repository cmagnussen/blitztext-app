import XCTest

final class CohereLanguageTests: XCTestCase {
    func testSetLanguagesArePassedOn() {
        XCTAssertEqual(CohereLanguage.code(for: "de"), "de")
        XCTAssertEqual(CohereLanguage.code(for: "en"), "en")
        XCTAssertEqual(CohereLanguage.code(for: " FR "), "fr")
        for option in ["de", "en", "fr", "es", "it", "nl"] {
            XCTAssertEqual(CohereLanguage.code(for: option), option, "every language in the settings is one Cohere knows")
        }
    }

    func testRegionalCodesCountAsTheirLanguage() {
        // Swiss German is German for the model; Swiss spelling comes afterwards.
        XCTAssertEqual(CohereLanguage.code(for: "de-CH"), "de")
        XCTAssertEqual(CohereLanguage.code(for: "de_CH"), "de")
        XCTAssertEqual(CohereLanguage.code(for: "pt-BR"), "pt")
    }

    func testAutomaticEmptyAndUnknownLanguagesLetTheModelDetect() {
        XCTAssertNil(CohereLanguage.code(for: "auto"))
        XCTAssertNil(CohereLanguage.code(for: ""))
        XCTAssertNil(CohereLanguage.code(for: "  "))
        XCTAssertNil(CohereLanguage.code(for: "ru"))
        XCTAssertNil(CohereLanguage.code(for: "uk"))
    }
}
