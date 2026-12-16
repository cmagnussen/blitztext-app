import XCTest

/// The accuracy bar uses the iPhone's scale (`SpeechModelRating` in
/// `BlitztextIOS/Features/Settings/SpeechModelList.swift`): `1 - WER / 12`, clamped to 0...1.
final class LocalModelRatingTests: XCTestCase {
    private func rating(wordErrorRate: Double) -> LocalModelRating {
        LocalModelRating(speed: 0.5, wordErrorRate: wordErrorRate, sizeLabel: "1 MB")
    }

    func testTwelvePercentIsAnEmptyBar() {
        XCTAssertEqual(rating(wordErrorRate: 12).accuracy, 0)
    }

    func testNoErrorsIsAFullBar() {
        XCTAssertEqual(rating(wordErrorRate: 0).accuracy, 1)
    }

    func testMoreThanTwelvePercentStaysEmpty() {
        XCTAssertEqual(rating(wordErrorRate: 25).accuracy, 0)
    }

    func testNegativeRateStaysFull() {
        XCTAssertEqual(rating(wordErrorRate: -1).accuracy, 1)
    }

    func testMeasuredModelsMatchTheIPhoneBars() {
        // Same measurements and formula as the iPhone list.
        XCTAssertEqual(rating(wordErrorRate: 3.84).accuracy, 0.68, accuracy: 0.0001) // Cohere Nano
        XCTAssertEqual(rating(wordErrorRate: 4.56).accuracy, 0.62, accuracy: 0.0001) // Parakeet Ultra
        XCTAssertEqual(rating(wordErrorRate: 6.8).accuracy, 1 - 6.8 / 12, accuracy: 0.0001) // Whisper Large v3 Turbo
    }

    func testGapBetweenNanoAndParakeetShows() {
        // At 25 % the gap was under three hundredths of the bar; at 12 % it is six.
        let gap = rating(wordErrorRate: 3.84).accuracy - rating(wordErrorRate: 4.56).accuracy
        XCTAssertGreaterThan(gap, 0.05)
    }
}
