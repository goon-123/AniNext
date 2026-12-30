import XCTest
@testable import AnimeCore

final class AnimeEpisodeLayoutTests: XCTestCase {
    func testAPhoneStartsWithSlimRowsAndIPadsPagesKeepTheirCards() {
        XCTAssertEqual(EpisodeLayoutPreferences(style: "", numbers: "", wide: false).layout(for: 1), .rows)
        XCTAssertEqual(EpisodeLayoutPreferences(style: "", numbers: "", wide: true).layout(for: 1), .cards)
        XCTAssertEqual(EpisodeLayoutPreferences(style: "rows", numbers: "", wide: true).layout(for: 1), .rows)
        XCTAssertEqual(EpisodeLayoutPreferences(style: "cards", numbers: "", wide: false).layout(for: 1), .cards)
        // Numbers is never the look of every anime.
        XCTAssertEqual(EpisodeLayoutPreferences(style: "numbers", numbers: "broken", wide: false).layout(for: 1), .rows)
    }
    func testNumbersStaysWithOneAnimeAndTheOtherLooksCountForAll() {
        var layout = EpisodeLayoutPreferences(style: "", numbers: "", wide: false)
        layout.choose(.numbers, for: 21)
        XCTAssertEqual(layout.layout(for: 21), .numbers); XCTAssertEqual(layout.layout(for: 1), .rows)
        XCTAssertEqual(layout.style, "", "Numbers for one anime leaves the look of the others alone")
        let again = EpisodeLayoutPreferences(style: layout.style, numbers: layout.numbers, wide: false)
        XCTAssertEqual(again.layout(for: 21), .numbers)
        layout.choose(.cards, for: 1)
        XCTAssertEqual(layout.layout(for: 1), .cards); XCTAssertEqual(layout.layout(for: 2), .cards)
        XCTAssertEqual(layout.layout(for: 21), .numbers)
        layout.setNumbers(false, for: 21)
        XCTAssertEqual(layout.layout(for: 21), .cards)
        layout.setNumbers(true, for: 21); layout.choose(.rows, for: 21)
        XCTAssertEqual(layout.layout(for: 21), .rows); XCTAssertEqual(layout.layout(for: 1), .rows)
    }
    func testTheLookStaysOnTheDeviceAndTheAnimePickedForNumbersSync() {
        XCTAssertTrue(DeviceSyncPreferences.deviceKeys.contains(EpisodeLayoutPreferences.styleKey))
        XCTAssertFalse(DeviceSyncPreferences.keys.contains(EpisodeLayoutPreferences.styleKey))
        XCTAssertTrue(DeviceSyncPreferences.keys.contains(EpisodeLayoutPreferences.numbersKey))
    }
    func testNumbersAreSplitIntoParts() {
        XCTAssertEqual(EpisodeNumberRanges.ranges(through: 0), [])
        XCTAssertEqual(EpisodeNumberRanges.ranges(through: 50), [1...50])
        XCTAssertEqual(EpisodeNumberRanges.ranges(through: 148), [1...50, 51...100, 101...148])
        let long = EpisodeNumberRanges.ranges(through: 1122)
        XCTAssertEqual(long.count, 12); XCTAssertEqual(long.first, 1...100); XCTAssertEqual(long.last, 1101...1122)
        XCTAssertEqual(EpisodeNumberRanges.range(holding: 100, through: 148), 51...100)
        XCTAssertEqual(EpisodeNumberRanges.range(holding: 101, through: 148), 101...148)
        XCTAssertNil(EpisodeNumberRanges.range(holding: 149, through: 148))
    }
    func testNumbersStartOnTheNextEpisodeToWatch() {
        XCTAssertEqual(EpisodeNumberRanges.start(watched: 0, through: 148), 1)
        XCTAssertEqual(EpisodeNumberRanges.start(watched: 61, through: 148), 62)
        XCTAssertEqual(EpisodeNumberRanges.start(watched: 148, through: 148), 148)
        XCTAssertEqual(EpisodeNumberRanges.start(watched: 200, through: 148), 148)
        XCTAssertEqual(EpisodeNumberRanges.start(watched: 0, through: 0), 1)
    }
    func testAnEpisodesHeadingAndItsRatingOutOfTen() throws {
        XCTAssertEqual(AnimeEpisodeMetadata(number: 12, title: "The Quiet Village").heading, "12. The Quiet Village")
        XCTAssertEqual(AnimeEpisodeMetadata(number: 12, title: "episode 12").heading, "Episode 12")
        XCTAssertEqual(AnimeEpisodeMetadata(number: 12).heading, "Episode 12")
        // MyAnimeList's own scale ends at 5.
        let raw = Data(#"{"data":[{"mal_id":1,"title":"One","score":4.3},{"mal_id":2,"title":"Two","score":null}]}"#.utf8)
        let rows = try AnimeEpisodeDecoding.jikan(raw).0
        XCTAssertEqual(rows[0].rating ?? 0, 8.6, accuracy: 0.001); XCTAssertNil(rows[1].rating)
    }
    func testAnEpisodesDetailsAreOnTheRightPage() {
        XCTAssertEqual([1, 100, 101, 1000, 1001].map(AnimeEpisodesClient.page(holding:)), [1, 1, 2, 10, 11])
        XCTAssertEqual(AnimeEpisodesClient.page(holding: 0), 1)
    }
}
