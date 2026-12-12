@testable import SearchFeature
import XCTest

final class SearchScreenTests: XCTestCase {
    func testTitle() { XCTAssertFalse(SearchScreen.title.isEmpty) }
}
