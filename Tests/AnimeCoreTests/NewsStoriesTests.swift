import XCTest
@testable import AnimeCore

final class NewsStoriesTests: XCTestCase {
    private let day = Date(timeIntervalSince1970: 1_780_000_000)
    private func article(_ title: String, _ source: NewsSource, hours: Double = 0, path: String? = nil) -> NewsArticle {
        let host = source == .animeNewsNetwork ? "www.animenewsnetwork.com" : source == .crunchyroll ? "www.crunchyroll.com" : source == .animeCorner ? "animecorner.me" : "example.com"
        let name = path ?? NewsFeed.normalized(title).replacingOccurrences(of: " ", with: "-")
        return NewsArticle(title: title, url: URL(string: "https://\(host)/\(name)")!, publishedAt: day.addingTimeInterval(hours * 3_600), imageURL: nil, source: source)
    }
    private func groups(_ articles: [NewsArticle]) -> [Int] { NewsFeed.stories(articles).map(\.articles.count) }

    func testTheSameNewsFromSeveralPublishersIsOneStory() {
        let stories = NewsFeed.stories([
            article("Paper Lantern Season 2 Trailer", .liveChart, hours: 3),
            article("Paper Lantern Anime's 2nd Season Reveals New Trailer", .animeNewsNetwork, hours: 2),
            article("Paper Lantern: Ember Road Season 2 Unveils Teaser and Key Visual", .crunchyroll)])
        XCTAssertEqual(stories.count, 1)
        XCTAssertEqual(stories[0].lead.source, .animeNewsNetwork, "The publisher's own story stands before a passed-on link")
        XCTAssertEqual(stories[0].others.map(\.source), [.liveChart, .crunchyroll])
    }
    func testDifferentNewsStaysApart() {
        XCTAssertEqual(groups([article("Paper Lantern Season 2 Reveals Trailer", .animeNewsNetwork), article("Paper Lantern Season 2 English Dub Cast Announced", .crunchyroll)]), [1, 1])
        XCTAssertEqual(groups([article("Paper Lantern Season 2 Reveals Trailer", .animeNewsNetwork), article("Paper Lantern Season 3 Reveals Trailer", .crunchyroll)]), [1, 1])
        XCTAssertEqual(groups([article("Paper Lantern Reveals Trailer", .animeNewsNetwork), article("Glass Harbor Reveals Trailer", .crunchyroll)]), [1, 1])
        XCTAssertEqual(groups([article("Paper Lantern Reveals Trailer", .animeNewsNetwork), article("Paper Lantern Reveals Trailer", .crunchyroll, hours: 200)]), [1, 1])
        XCTAssertEqual(groups([article("Paper Lantern Reveals Trailer", .animeNewsNetwork), article("Paper Lantern Reveals 2nd Trailer", .animeNewsNetwork)]), [1, 1])
        XCTAssertEqual(groups([article("Studio Harbor expands its animation team", .animeCorner), article("Glass Harbor English cast announced", .crunchyroll)]), [1, 1])
    }
    func testANewAnimeIsNamedAndOtherNewsIsNot() {
        XCTAssertEqual(NewsAnnouncement.title(in: article("Paper Lantern Manga Gets TV Anime in 2027", .animeNewsNetwork)), "Paper Lantern")
        XCTAssertEqual(NewsAnnouncement.title(in: article("Moonlit Relay reveals its second season", .crunchyroll)), "Moonlit Relay")
        XCTAssertEqual(NewsAnnouncement.title(in: article("New Original Anime “Tin Orchard” Announced", .animeCorner)), "Tin Orchard")
        XCTAssertEqual(NewsAnnouncement.title(in: article("Glass Harbor Anime's Premiere Date Revealed", .animeCorner)), "Glass Harbor")
        for other in ["Paper Lantern English Dub Cast Announced for Season 2", "Paper Lantern manga announces final volume", "Studio Harbor Announces New Anime", "Summer Signal trailer and new visual arrive"] {
            XCTAssertNil(NewsAnnouncement.title(in: article(other, .crunchyroll)), other)
        }
    }
    func testOnlyACertainMatchIsAddedWithoutAsking() throws {
        func show(_ id: Int, _ title: String, _ status: String) throws -> Anime {
            try JSONDecoder().decode(Anime.self, from: JSONSerialization.data(withJSONObject: ["id": id, "status": status, "title": ["english": title]]))
        }
        let first = try show(1, "Moonlit Relay", "FINISHED"), second = try show(2, "Moonlit Relay Season 2", "NOT_YET_RELEASED"), third = try show(3, "Moonlit Relay Season 3", "NOT_YET_RELEASED")
        XCTAssertEqual(NewsAnnouncement.match("Moonlit Relay", in: [first, second])?.id, 2)
        XCTAssertNil(NewsAnnouncement.match("Moonlit Relay", in: [first, second, third]))
        XCTAssertNil(NewsAnnouncement.match("Moonlit Relay", in: [first]))
    }
    func testTheTrailerIsThePageOwnVideo() {
        XCTAssertEqual(NewsTrailer.find(in: #"<a href="https://www.youtube.com/watch?v=aaaaaaaaaaa">more</a><iframe src="https://www.youtube-nocookie.com/embed/bbbbbbbbbbb?rel=0"></iframe>"#)?.id, "bbbbbbbbbbb")
        XCTAssertEqual(NewsTrailer.video(at: URL(string: "https://youtu.be/ccccccccccc")!)?.id, "ccccccccccc")
        XCTAssertEqual(NewsTrailer.video(at: URL(string: "https://www.youtube.com/watch?app=desktop&v=ddddddddddd")!)?.id, "ddddddddddd")
        XCTAssertNil(NewsTrailer.find(in: #"<iframe src="https://www.youtube.com/embed/videoseries?list=x"></iframe><a href="https://www.youtube.com/@channel">channel</a>"#))
    }
    func testAlertsTellOnceAndOnlyAboutFollowedSeries() {
        let library = NewsLibrary([NewsLibraryTitle(title: "Paper Lantern")])
        var alerts = NewsAlerts(since: day)
        let old = article("Paper Lantern Reveals Visual", .animeCorner, hours: -5)
        let news = [article("Paper Lantern Season 2 Trailer Revealed", .animeNewsNetwork, hours: 1), article("Paper Lantern Season 2 Trailer Out", .crunchyroll, hours: 2),
                    article("Glass Harbor Season 2 Trailer Out", .crunchyroll, hours: 2), old]
        let now = day.addingTimeInterval(10 * 3_600)
        let first = alerts.take(from: news, preferences: NewsPreferences(), reader: NewsReaderState(), library: library, now: now)
        XCTAssertEqual(first.map(\.title), ["Paper Lantern"])
        XCTAssertTrue(alerts.take(from: news, preferences: NewsPreferences(), reader: NewsReaderState(), library: library, now: now).isEmpty)
        var muted = NewsPreferences(); muted.mutedKeywords = ["trailer"]
        var other = NewsAlerts(since: day)
        XCTAssertTrue(other.take(from: news, preferences: muted, reader: NewsReaderState(), library: library, now: now).isEmpty)
    }
    func testALibraryIsLookedUpByEveryNameAndItsOrder() {
        let library = NewsLibrary([NewsLibraryTitle(title: "Kami no Akari", aliases: ["Paper Lantern", "Lantern"]), NewsLibraryTitle(title: "Glass Harbor")])
        XCTAssertEqual(library.title(in: article("Paper Lantern gets a third season", .crunchyroll)), "Kami no Akari")
        XCTAssertEqual(library.title(in: article("Glass Harbor meets Lantern", .crunchyroll)), "Kami no Akari", "The first title of the library wins")
        XCTAssertNil(library.title(in: article("Lanterns over the glass harbors", .crunchyroll)), "Only whole words count")
        XCTAssertNil(NewsLibrary().title(in: article("Glass Harbor", .crunchyroll)))
    }
    func testThePageGroupsOnlyTheFeedsAndNamesLibraryStories() {
        let news = [article("Paper Lantern Reveals Trailer", .crunchyroll, hours: 1), article("Paper Lantern Anime Unveils New Trailer", .animeNewsNetwork, hours: 2),
                    article("Glass Harbor expands", .animeCorner)]
        let library = NewsLibrary([NewsLibraryTitle(title: "Paper Lantern")])
        var reader = NewsReaderState(); news.forEach { reader.toggleSaved($0) }
        func page(_ collection: NewsCollection, series: NewsLibraryTitle? = nil) -> NewsPage {
            var query = NewsFeedQuery(); query.collection = collection
            return NewsPage(articles: news, query: query, preferences: NewsPreferences(), reader: reader, history: NewsReadingHistory(), library: library, series: series, now: day)
        }
        let latest = page(.latest)
        XCTAssertEqual(latest.stories.map(\.articles.count), [2, 1])
        XCTAssertEqual(latest.mine.map(\.id), [latest.stories[0].id])
        XCTAssertEqual(latest.titles[latest.stories[0].id], "Paper Lantern")
        XCTAssertEqual(page(.saved).stories.count, 3, "Saved keeps every story that was saved")
        XCTAssertEqual(page(.latest, series: NewsLibraryTitle(title: "Glass Harbor")).stories.map(\.lead.title), ["Glass Harbor expands"])
    }
}
