import XCTest
@testable import AnimeCore

final class DiscoveryFeedPagingTests: XCTestCase {
    func testAListGoesOnUntilMangaBakaHasNoMore() throws {
        let query = MangaBakaQuery(shelf: .popular, text: "")
        XCTAssertNil(query.onward)
        var paging = DiscoveryFeedPaging()
        for page in 2...40 {
            let step = try XCTUnwrap(paging.next(query))
            XCTAssertEqual(step, .init(query: query, page: page, onward: false))
            paging.took(step, count: 30, hasNext: page < 40)
        }
        XCTAssertTrue(paging.ended)
        XCTAssertNil(paging.next(query))
    }

    /// MangaBaka's two selections have 20 series and no second page. A feed of
    /// one goes on with a list of the same kind.
    func testASelectionGoesOnWithAListThatHasPages() throws {
        for (shelf, following) in [(MangaBakaShelf.rising, MangaBakaShelf.trending), (.hiddenGems, .topRated)] {
            let query = MangaBakaQuery(shelf: shelf, text: "")
            var paging = DiscoveryFeedPaging(), cursors = Set([paging.cursor])
            for page in 1...3 {
                let step = try XCTUnwrap(paging.next(query))
                XCTAssertEqual(step.query.shelf, following); XCTAssertEqual(step.page, page); XCTAssertTrue(step.onward)
                paging.took(step, count: 30, hasNext: true)
                XCTAssertTrue(cursors.insert(paging.cursor).inserted, "The end of the list must notice each page")
            }
        }
        // With a format or a genre it is an ordinary search, which has pages.
        let filtered = MangaBakaQuery(shelf: .hiddenGems, format: .novel, text: "")
        XCTAssertNil(filtered.onward)
        XCTAssertEqual(DiscoveryFeedPaging().next(filtered)?.page, 2)
    }

    func testAFeedWithItsOwnRatingsIsASearchWithPages() {
        var query = MangaBakaQuery(shelf: .rising, text: "")
        query.contentRatings = [.safe]
        XCTAssertNil(query.onward)
        XCTAssertEqual(DiscoveryFeedPaging().next(query), .init(query: query, page: 2, onward: false))
    }

    func testAnEmptyPageEndsIt() {
        let query = MangaBakaQuery(shelf: .popular, text: "")
        var paging = DiscoveryFeedPaging()
        paging.took(paging.next(query)!, count: 0, hasNext: true)
        XCTAssertTrue(paging.ended)
    }
}
