import XCTest

final class SpokenEmailAddressTests: XCTestCase {
    func testSharedCases() throws {
        try assertTextFixtures("SpokenEmailAddress")
    }
}
