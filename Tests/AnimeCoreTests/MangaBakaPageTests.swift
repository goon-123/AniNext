import XCTest
@testable import AnimeCore

final class MangaBakaPageTests: XCTestCase {
    private func series(_ extra: [String: Any]) throws -> MangaBakaSeries {
        var value: [String: Any] = ["id": 73, "title": "Glass Harbor", "type": "manga"]
        value.merge(extra) { $1 }
        return try JSONDecoder().decode(MangaBakaSeries.self, from: JSONSerialization.data(withJSONObject: value))
    }
    func testAPhoneStartsTidyAndIPadsPagesStayAsTheyWere() {
        XCTAssertEqual(MangaBakaPageStyle(saved: "", wide: false), .tidy)
        XCTAssertEqual(MangaBakaPageStyle(saved: nil, wide: true), .classic)
        XCTAssertEqual(MangaBakaPageStyle(saved: "classic", wide: false), .classic)
        XCTAssertEqual(MangaBakaPageStyle(saved: "tidy", wide: true), .tidy)
        XCTAssertTrue(DeviceSyncPreferences.deviceKeys.contains(MangaBakaPageStyle.storageKey))
        XCTAssertFalse(DeviceSyncPreferences.keys.contains(MangaBakaPageStyle.storageKey))
    }
    func testMoreInfoFollowsCustomizeSections() {
        var layout = SeriesDetailLayout(page: .manga)
        XCTAssertEqual(MangaBakaInfoBlock.blocks(for: layout.visible), [.information, .tags, .ratings, .anime, .covers, .links])
        layout.setVisible(.tags, false)
        XCTAssertEqual(MangaBakaInfoBlock.blocks(for: layout.visible), [.information, .ratings, .anime, .covers, .links])
        layout.setVisible(.publication, false); layout.setVisible(.adaptations, false)
        XCTAssertEqual(MangaBakaInfoBlock.blocks(for: layout.visible), [.anime, .covers, .links], "Chapter coverage alone still shows the anime")
        layout.setVisible(.coverage, false)
        XCTAssertEqual(MangaBakaInfoBlock.blocks(for: layout.visible), [.covers, .links])
        XCTAssertEqual(MangaBakaInfoBlock.blocks(for: [.links, .tags, .artwork, .publication]), [.links, .tags, .covers, .information, .ratings])
    }
    func testSitesAreNamedAndListedOnce() throws {
        let value = try series(["links": ["https://www.mangaupdates.com/series/abc", "https://anilist.co/manga/5", "https://www.amazon.co.jp/dp/1", "https://www.amazon.co.jp/dp/2",
                                          "https://en.wikipedia.org/wiki/Glass", "https://shop.example.com/glass", "https://anilist.co/manga/5", "javascript:alert(1)"],
                                "source": ["anilist": ["id": 5], "my_anime_list": ["id": 9]]])
        XCTAssertEqual(value.sites.map(\.name), ["MangaBaka", "MyAnimeList", "MangaUpdates", "AniList", "Amazon", "Amazon 2", "Wikipedia", "shop.example.com"])
        XCTAssertEqual(value.sites[1].url.absoluteString, "https://myanimelist.net/manga/9")
        XCTAssertEqual(try series([:]).sites.map(\.name), ["MangaBaka"])
    }
    func testOtherTitlesStartWithTheOriginalAndLeaveOutTheShownOne() throws {
        let value = try series(["native_title": "硝子の港", "romanized_title": "Garasu no Minato",
                                "titles": [["title": "Glass Harbor", "language": "en", "is_primary": true], ["title": "Port de verre", "language": "fr"], ["title": "硝子の港", "language": "ja"]]])
        XCTAssertEqual(value.otherTitles.map(\.title), ["硝子の港", "Port de verre", "Garasu no Minato"])
        XCTAssertEqual(value.otherTitles.map(\.language), ["ja", "fr", ""])
        XCTAssertTrue(try series([:]).otherTitles.isEmpty)
    }
    func testSourcesAreAskedForAFewNamesInLatinLetters() throws {
        let value = try series(["native_title": "硝子の港", "romanized_title": "Garasu no Minato",
                                "titles": [["title": "Glass Harbor", "language": "en", "is_primary": true], ["title": "The Harbor of Glass", "language": "en"],
                                           ["title": "Glass Port", "language": "en"], ["title": "硝子の港", "language": "ja"]]])
        XCTAssertEqual(value.sourceSearches.first, "Glass Harbor")
        XCTAssertEqual(value.sourceSearches.last, "Garasu no Minato")
        XCTAssertLessThanOrEqual(value.sourceSearches.count, 3)
        XCTAssertFalse(value.sourceSearches.contains("硝子の港"))
        XCTAssertEqual(try series(["title": "硝子の港"]).sourceSearches, ["硝子の港"], "Its only name is better than none")
    }
    func testDatesCountsAndRelationsReadLikeWords() {
        XCTAssertEqual(MangaBakaPageText.date("2022-02-07"), "February 7, 2022")
        XCTAssertEqual(MangaBakaPageText.date("2022-02-07T00:00:00Z"), "February 7, 2022")
        XCTAssertEqual(MangaBakaPageText.date("2022-11"), "November 2022")
        XCTAssertEqual(MangaBakaPageText.date("2022"), "2022")
        for odd in ["", "Spring 2022", "2022-13-01", "2022-00", "2022-02-40"] { XCTAssertEqual(MangaBakaPageText.date(odd), odd) }
        XCTAssertEqual(MangaBakaPageText.first(of: ["Harbor Press"]), "Harbor Press")
        XCTAssertEqual(MangaBakaPageText.first(of: ["Harbor Press", "Tide", "Fern"]), "Harbor Press and 2 more")
        XCTAssertEqual([0, 940, 1000, 1240, 12_960, 240_300].map(MangaBakaPageText.short), ["0", "940", "1k", "1.2k", "12.9k", "240k"])
        XCTAssertEqual(MangaBakaPageText.relation("spin_off"), "Spin-off")
        XCTAssertEqual(MangaBakaPageText.relation("side_story"), "Side story")
        XCTAssertEqual(MangaBakaPageText.relation(nil), "Related")
    }
    func testWhyAMatchIsAMatchIsOneShortLine() {
        func why(_ reasons: [SeriesMatch.Reason]) -> String { MangaBakaPageText.why(SeriesMatch("a", "b", score: 80, reasons: reasons)) }
        XCTAssertEqual(why([.title]), "Same title")
        XCTAssertEqual(why([.creator, .title]), "Same title and author")
        XCTAssertEqual(why([.title, .cover, .creator, .year]), "Same title, cover and author")
        XCTAssertEqual(why([.similarTitle, .creator]), "Similar title, same author")
        XCTAssertEqual(why([.title, .differentCreator]), "Same title, different authors")
        XCTAssertEqual(why([.catalog, .title]), "Same catalog entry")
        XCTAssertFalse(why([]).isEmpty)
    }
}
