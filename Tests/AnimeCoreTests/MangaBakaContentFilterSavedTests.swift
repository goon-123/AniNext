import XCTest
@testable import AnimeCore

final class MangaBakaContentFilterSavedTests: XCTestCase {
    /// Feeds, lists and their saved copies are recognized by this text. In another
    /// order, the same settings made a feed throw its series away and load them again.
    func testTheSameSettingsAreAlwaysWrittenTheSameWay() {
        let filter = MangaBakaContentFilter()
        XCTAssertEqual(Set((0..<500).map { _ in filter.saved }).count, 1)
        XCTAssertEqual(MangaBakaContentFilter(saved: filter.saved), filter)
        let query = DiscoveryFeedQuery(MangaBakaQuery(shelf: .popular, text: ""))
        XCTAssertEqual(Set((0..<500).map { _ in query.signature(contentFilter: filter, limit: 30) }).count, 1)
    }
}
