import XCTest

final class SpeechModelRecommendationTests: XCTestCase {
    func testAppleSiliconWithEightGigabytesGetsParakeet() {
        XCTAssertEqual(SpeechModelRecommendation.choice(appleSilicon: true, memoryGB: 8), .parakeet)
    }

    func testAppleSiliconWithSixteenGigabytesGetsParakeet() {
        XCTAssertEqual(SpeechModelRecommendation.choice(appleSilicon: true, memoryGB: 16), .parakeet)
    }

    func testAppleSiliconWithThirtyTwoGigabytesGetsParakeet() {
        XCTAssertEqual(SpeechModelRecommendation.choice(appleSilicon: true, memoryGB: 32), .parakeet)
    }

    func testIntelGetsParakeet() {
        XCTAssertEqual(SpeechModelRecommendation.choice(appleSilicon: false, memoryGB: 8), .parakeet)
        XCTAssertEqual(SpeechModelRecommendation.choice(appleSilicon: false, memoryGB: 32), .parakeet)
    }
}
