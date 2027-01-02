import XCTest
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import AnimeCore

final class NewsPostsTests: XCTestCase {
    private let base = URL(string: "https://fapservice.com/harbor-nights-review/")!
    private func article(_ source: NewsSource = .fapservice, slug: String = "harbor-nights-review") -> NewsArticle {
        let host = source == .fapservice ? "fapservice.com" : "www.animenewsnetwork.com"
        return NewsArticle(title: "Harbor Nights review", url: URL(string: "https://\(host)/\(slug)/")!, publishedAt: Date(), imageURL: nil, source: source)
    }

    func testBodyKeepsTextPicturesAndVideosInOrder() {
        let html = """
        <p>First &amp; <strong>bold <em>both</em></strong>&nbsp; words<!--more--></p>
        <h2>Episode 1</h2>
        <p><a href="https://fapservice.com/a.png"><img src="https://fapservice.com/a-1024x576.png" width="900" height="506" alt=""/></a><br />
        <img src='/b.webp'> <img src="http://fapservice.com/plain.png"><img src="http://elsewhere.example.com/plain.png"><img src="https://stats.example.com/x.gif" width="1" height="1"></p>
        <p><img class="alignnone" src="https://fapservice.com/c.jpg"></p>
        <p>Smile <img class="wp-smiley" alt="🙂" src="https://s.w.org/smile.svg"> <a href="https://example.com/x">there</a><a href="javascript:alert(1)"> not a link</a></p>
        <script>var a = "<p>never</p>"</script>
        <blockquote><p>Quoted</p></blockquote><ul><li>One</li><li><del>Two</del></li></ul>
        <iframe src="https://video.example.com/1">fallback</iframe><p>line<br/>next</p>tail
        """
        func picture(_ url: String, _ full: String? = nil, _ ratio: Double? = nil) -> NewsStoryBody.Picture {
            .init(url: URL(string: url)!, full: URL(string: full ?? url)!, ratio: ratio)
        }
        XCTAssertEqual(NewsStoryBody(html: html, base: base).blocks, [
            .paragraph([.init("First & "), .init("bold ", bold: true), .init("both", bold: true, italic: true), .init(" words")]),
            .heading([.init("Episode 1")]),
            .pictures([picture("https://fapservice.com/a-1024x576.png", "https://fapservice.com/a.png", 900.0 / 506), picture("https://fapservice.com/b.webp"), picture("https://fapservice.com/plain.png"), picture("https://fapservice.com/c.jpg")]),
            .paragraph([.init("Smile 🙂 "), .init("there", link: URL(string: "https://example.com/x")), .init(" not a link")]),
            .quote([.init("Quoted")]), .item([.init("One")]), .item([.init("Two", struck: true)]),
            .video(URL(string: "https://video.example.com/1")!),
            .paragraph([.init("line\nnext")]), .paragraph([.init("tail")])
        ])
    }
    func testBodyReadsBrokenPagesWithoutStopping() {
        XCTAssertEqual(NewsStoryBody(html: "", base: base).blocks, [])
        XCTAssertEqual(NewsStoryBody(html: "<p>One <b", base: base).blocks, [.paragraph([.init("One")])])
        XCTAssertEqual(NewsStoryBody(html: "<p>One</p><!-- open <p>Two", base: base).blocks, [.paragraph([.init("One")])])
        XCTAssertEqual(NewsStoryBody(html: "<style>p{}", base: base).blocks, [])
    }
    /// A real post saved on this computer, when one is named. It never goes into the project.
    func testSavedPostFromTheWebsite() throws {
        guard let path = ProcessInfo.processInfo.environment["NEWS_POST_FILE"] else { throw XCTSkip("Only with a saved post") }
        let posts = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: path))) as? [[String: Any]])
        for post in posts {
            let html = try XCTUnwrap((post["content"] as? [String: Any])?["rendered"] as? String), started = Date()
            let body = NewsStoryBody(html: html, base: base)
            var kinds: [String: Int] = [:]
            for block in body.blocks { kinds[String(String(describing: block).prefix { $0 != "(" }), default: 0] += 1 }
            print("POST", html.count, kinds, "pictures", body.pictures.count, "groups", body.blocks.compactMap { if case .pictures(let all) = $0 { return all.count } else { return nil } }.prefix(20), Date().timeIntervalSince(started))
            XCTAssertFalse(body.blocks.isEmpty)
        }
    }
    func testAdultPublisherComesWithTheAdultSettingAndCanBeTurnedOff() throws {
        let adult = article(), plain = article(.animeNewsNetwork)
        var preferences = NewsPreferences()
        func shown(_ collection: NewsCollection = .latest) -> [NewsSource] {
            var query = NewsFeedQuery(); query.collection = collection
            var reader = NewsReaderState(); reader.toggleSaved(adult)
            var history = NewsReadingHistory(); history.record(adult)
            return NewsFeed.articles([adult, plain], query: query, preferences: preferences, reader: reader, history: history, library: []).map(\.source)
        }
        XCTAssertEqual(shown(), [.animeNewsNetwork]); XCTAssertEqual(shown(.saved), []); XCTAssertEqual(shown(.history), [])
        preferences.showsAdult = true
        XCTAssertEqual(Set(shown()), [.animeNewsNetwork, .fapservice]); XCTAssertEqual(shown(.saved), [.fapservice]); XCTAssertEqual(shown(.history), [.fapservice])
        preferences.turn(.fapservice, on: false)
        XCTAssertFalse(preferences.isOn(.fapservice)); XCTAssertEqual(shown(), [.animeNewsNetwork]); XCTAssertEqual(shown(.saved), [.fapservice])
        preferences.turn(.fapservice, on: true); preferences.turn(.animeNewsNetwork, on: false)
        XCTAssertEqual(shown(), [.fapservice])
        // News settings from before there were adult publishers.
        let old = try JSONDecoder().decode(NewsPreferences.self, from: Data(#"{"enabledSources":["crunchyroll"],"followedTopics":["dubs"],"mutedKeywords":[]}"#.utf8))
        XCTAssertTrue(old.isOn(.fapservice)); XCTAssertFalse(old.isOn(.animeCorner))
        XCTAssertNil(old.homeSources); XCTAssertEqual(old.forHome.enabledSources, [.crunchyroll])
    }
    func testSavedNewsSurvivesAPublisherThisVersionDoesNotKnow() throws {
        var preferences = NewsPreferences(); preferences.mutedKeywords = ["harbor"]; preferences.showsAdult = true
        var reader = NewsReaderState(); reader.toggleSaved(article()); reader.toggleSaved(article(.animeNewsNetwork, slug: "kept")); reader.markRead(article())
        var history = NewsReadingHistory(); history.record(article()); history.record(article(.animeNewsNetwork, slug: "kept"))
        func roundTrip<Value: Codable>(_ value: Value, unknown: Bool) throws -> Value {
            var text = String(decoding: try JSONEncoder().encode(value), as: UTF8.self)
            if unknown { text = text.replacingOccurrences(of: "\"fapservice\"", with: "\"someday\"") }
            return try JSONDecoder().decode(Value.self, from: Data(text.utf8))
        }
        XCTAssertEqual(try roundTrip(reader, unknown: false), reader)
        XCTAssertEqual(try roundTrip(history, unknown: false), history)
        XCTAssertEqual(try roundTrip(reader, unknown: true).saved.map(\.source), [.animeNewsNetwork])
        XCTAssertEqual(try roundTrip(reader, unknown: true).readDates.count, 1)
        XCTAssertEqual(try roundTrip(history, unknown: true).reads.map(\.article.source), [.animeNewsNetwork])
        preferences.enabledSources = [.crunchyroll, .fapservice]
        let other = try roundTrip(preferences, unknown: true)
        XCTAssertEqual(other.enabledSources, [.crunchyroll]); XCTAssertEqual(other.mutedKeywords, ["harbor"])
        XCTAssertFalse(other.showsAdult, "It follows the app's setting and is never saved")
    }
    func testClientAsksOnlyForWhatIsOpenedAndKeepsIt() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let transport = PostsTransport()
        let client = NewsPostsClient(transport: transport, directory: directory)
        let listed = try await client.articles(from: .fapservice)
        XCTAssertEqual(listed.map(\.title), ["Harbor Nights – Review"])
        XCTAssertEqual(listed.first?.summary, "A look at the end.")
        XCTAssertEqual(listed.first?.imageURL?.lastPathComponent, "cover.png")
        XCTAssertEqual(listed.first?.publishedAt, SourceDates.parse("2026-12-30T00:47:04Z"))
        _ = try await client.articles(from: .fapservice)
        let none = try await client.articles(from: .crunchyroll); XCTAssertTrue(none.isEmpty)
        let story = try XCTUnwrap(listed.first)
        let body = try await client.story(story)
        XCTAssertEqual(body.blocks, [.paragraph([.init("Whole text.")])])
        var asked = await transport.asked
        XCTAssertEqual(asked.count, 2)
        XCTAssertEqual(asked.last?.query, "slug=harbor-nights-review&_fields=link,content")

        // The next start shows both without asking again.
        let next = NewsPostsClient(transport: transport, directory: directory)
        let cached = await next.cached(.fapservice); XCTAssertEqual(cached, listed)
        let again = try await next.story(story); XCTAssertEqual(again, body)
        asked = await transport.asked; XCTAssertEqual(asked.count, 2)

        await transport.empty()
        do { _ = try await client.story(article(slug: "gone")); XCTFail("A story that is gone has nothing to show") } catch {}
        do { _ = try await client.story(article(.animeNewsNetwork)); XCTFail("Other publishers keep their text on their websites") } catch {}
    }
    func testOlderStoriesStayUnderNewOnesUntilTheEnd() async throws {
        let transport = ArchiveTransport(count: 70)
        let client = NewsPostsClient(transport: transport, directory: nil)
        let start = await client.hasOlder(.fapservice); XCTAssertFalse(start, "Nothing is known yet")
        let first = try await client.articles(from: .fapservice); XCTAssertEqual(first.map(\.title).last, "Story 41")
        let second = try await client.older(from: .fapservice); XCTAssertEqual(second.count, 60); XCTAssertEqual(second.last?.title, "Story 11")
        // Two new stories move the pages along: nothing is lost or listed twice.
        await transport.publish(2)
        let refreshed = try await client.articles(from: .fapservice, refresh: true)
        XCTAssertEqual(refreshed.count, 62); XCTAssertEqual(refreshed.first?.title, "Story 72")
        let third = try await client.older(from: .fapservice)
        XCTAssertEqual(third.map(\.title), (1...72).reversed().map { "Story \($0)" })
        let more = await client.hasOlder(.fapservice); XCTAssertFalse(more)
        let asked = await transport.asked
        _ = try await client.older(from: .fapservice)
        let after = await transport.asked; XCTAssertEqual(after, asked)
        // So much is new that a part would be missing: the list starts afresh.
        await transport.publish(40)
        let afresh = try await client.articles(from: .fapservice, refresh: true); XCTAssertEqual(afresh.count, 30)
        let again = await client.hasOlder(.fapservice); XCTAssertTrue(again)
    }
    func testAnArchiveThatEndsWithAFullPageStops() async throws {
        let client = NewsPostsClient(transport: ArchiveTransport(count: 30), directory: nil)
        _ = try await client.articles(from: .fapservice)
        let all = try await client.older(from: .fapservice); XCTAssertEqual(all.count, 30)
        let more = await client.hasOlder(.fapservice); XCTAssertFalse(more)
    }
    func testPreparedStoriesOpenWithoutAsking() async throws {
        let transport = PostsTransport(), client = NewsPostsClient(transport: PostsTransport(), directory: nil), story = article()
        let prepared = NewsPostsClient(transport: transport, directory: nil)
        await prepared.prepare([story, story, article(.animeNewsNetwork)], pause: .zero)
        var asked = await transport.asked.count; XCTAssertEqual(asked, 1)
        let body = try await prepared.story(story), plain = try await client.story(story)
        XCTAssertEqual(body, plain)
        asked = await transport.asked.count; XCTAssertEqual(asked, 1)
    }
    func testHomeCanHaveItsOwnPublishers() throws {
        var preferences = NewsPreferences(); preferences.turn(.liveChart, on: false); preferences.mutedKeywords = ["spoiler"]
        XCTAssertFalse(preferences.forHome.isOn(.liveChart), "The same as in News at first")
        preferences.homeSources = [.liveChart]
        let saved = try JSONDecoder().decode(NewsPreferences.self, from: JSONEncoder().encode(preferences))
        XCTAssertEqual(saved, preferences)
        XCTAssertEqual(saved.forHome.enabledSources, [.liveChart]); XCTAssertEqual(saved.forHome.mutedKeywords, ["spoiler"])
        XCTAssertFalse(saved.isOn(.liveChart)); XCTAssertTrue(saved.isOn(.crunchyroll))
        preferences.homeSources = []
        let none = try JSONDecoder().decode(NewsPreferences.self, from: JSONEncoder().encode(preferences))
        XCTAssertEqual(none.forHome.enabledSources, [], "None at all is a choice too")
    }
    func testHomeShowsTheAdultPublisherOnlyWhileAdultContentIsOn() {
        var preferences = NewsPreferences()
        for source in NewsSource.standard { preferences.turn(source, on: false) }
        XCTAssertEqual(preferences.forHome.shownSources, [])
        preferences.showsAdult = true
        XCTAssertEqual(preferences.forHome.shownSources, [.fapservice], "The same as in News, where it is the only one")
        preferences.homeSources = [.liveChart]
        XCTAssertEqual(preferences.forHome.shownSources, [.liveChart]); XCTAssertEqual(preferences.shownSources, [.fapservice])
        preferences.homeSources = [.liveChart, .fapservice]
        XCTAssertEqual(Set(preferences.forHome.shownSources), [.liveChart, .fapservice])
        preferences.showsAdult = false
        XCTAssertEqual(preferences.forHome.shownSources, [.liveChart])
    }
    func testOnlyTheAdultPublisherLastsAsLongAsAdultContentIsOn() throws {
        var preferences = NewsPreferences(); preferences.turn(.fapservice, on: false); preferences.adultOnly = true
        var saved = try JSONDecoder().decode(NewsPreferences.self, from: JSONEncoder().encode(preferences))
        XCTAssertEqual(saved, preferences)
        XCTAssertEqual(Set(saved.shownSources), Set(NewsSource.standard), "News as usual")
        saved.showsAdult = true
        XCTAssertEqual(saved.shownSources, [.fapservice]); XCTAssertTrue(saved.isOn(.crunchyroll), "What was chosen stays chosen")
        XCTAssertEqual(saved.forHome.shownSources, [.fapservice])
        saved.homeSources = [.crunchyroll]
        XCTAssertEqual(saved.forHome.shownSources, [.crunchyroll], "Home's own choice goes first")
        let articles = [article(), article(.animeNewsNetwork)]
        XCTAssertEqual(NewsFeed.articles(articles, query: NewsFeedQuery(), preferences: saved, reader: NewsReaderState(), history: NewsReadingHistory(), library: []).map(\.source), [.fapservice])
    }
    func testSeriesNameComesFromReviewHeadlines() {
        let names = ["Harbor Nights TV Fanservice Review Episode 11-12 [END]": "Harbor Nights", "Harbor Nights – Review of episodes 11 and 12": "Harbor Nights",
                     "[Updated] Paper Lantern no Yoru Anime Fanservice Review": "Paper Lantern no Yoru", "Is the Tide High? Review Episode 12 [END]": "Is the Tide High?",
                     "Moon-san TV Anime Fanservice Compilation": "Moon-san", "Harbor Nights Season 2 review episode 4": "Harbor Nights Season 2"]
        for (headline, name) in names { XCTAssertEqual(NewsSeries.name(in: headline), name, headline) }
        for headline in ["Winter 2027 Sneak Peek", "Harbor Nights Manga Fanservice Compilation", "Review of the year", "A closer look at a page", "Anime review", ""] {
            XCTAssertNil(NewsSeries.name(in: headline), headline)
        }
    }
    func testAStoryAboutSeveralSeriesListsTheirNames() {
        func bold(_ name: String) -> String { "<p><strong>\(name)</strong></p><p>&nbsp;</p><p><img src='https://fapservice.com/a.jpg' width='90' height='50' /></p><p>About <strong>it</strong>.</p>" }
        let base = URL(string: "https://fapservice.com/a/")!
        let page = "<p>Hello</p><p><strong>Not above a picture</strong></p><p>Words.</p><h1><strong>Harbor Nights: Second Tide</strong></h1><p>Text</p>" + bold("2. Paper&nbsp;Lantern (January 7)") + bold("Harbor Nights &#8211; Second Tide")
            + bold("91 Lamps") + "<h2>Cast</h2><p>Names</p><h3>Episode 12: The End</h3><p>Words</p><h5>“A quote about it”</h5><p>End</p><h2>Last</h2>"
        let story = NewsStoryBody(html: page, base: base)
        let found = NewsSeries.listed(in: story, headline: "Winter 2027 Sneak Peek")
        XCTAssertEqual(found.map(\.name), ["Harbor Nights: Second Tide", "Paper Lantern", "91 Lamps"])
        guard let first = found.first, case .heading = story.blocks[first.block] else { return XCTFail("The place is the heading's") }
        XCTAssertEqual(NewsSeries.listed(in: story, headline: "New manga this month"), [])
        XCTAssertEqual(NewsSeries.listed(in: story, headline: "Manga that get an anime").count, 3)
        XCTAssertEqual(NewsSeries.listed(in: NewsStoryBody(html: "<h2>Harbor Nights</h2><p>Only one</p>", base: base), headline: "News"), [])
    }
    func testPickedWordsAreTriedWholeAndThenWithLess() {
        XCTAssertEqual(NewsSeries.searches(for: " “Harbor Nights”,\u{2028}"), ["Harbor Nights"])
        XCTAssertEqual(NewsSeries.searches(for: "The Harbor: Second Tide of the Lanterns"), ["The Harbor: Second Tide of the Lanterns", "Second Tide of the Lanterns", "The Harbor", "The Harbor: Second Tide"])
        XCTAssertEqual(NewsSeries.searches(for: " … – "), ["…"])
    }
    func testSeveralNamesAreLookedUpTenAtATime() async throws {
        let transport = NamesTransport(), client = AniListClient(transport: transport, minimumRequestInterval: 0)
        let names = (1...12).map { "Show \($0)" }
        let found = try await client.search(names: names + ["Show 1", ""])
        XCTAssertEqual(found.count, 12); XCTAssertEqual(found["Show 12"]?.first?.title?.english, "Show 12"); XCTAssertEqual(found["Show 3"], [])
        let asked = await transport.asked
        XCTAssertEqual(asked.map(\.count), [10, 2])
        XCTAssertEqual(NewsSeries.match("Show 12", in: found["Show 12"] ?? [])?.id, 12)
    }
    private actor NamesTransport: HTTPTransport {
        private(set) var asked: [[String]] = []
        func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
            let body = try XCTUnwrap(JSONSerialization.jsonObject(with: request.httpBody ?? Data()) as? [String: Any])
            let query = try XCTUnwrap(body["query"] as? String), variables = try XCTUnwrap(body["variables"] as? [String: Any])
            XCTAssertEqual(variables["isAdult"] as? Bool, false)
            var pages: [String: Any] = [:]
            for (key, value) in variables {
                guard let name = value as? String else { continue }
                XCTAssertTrue(query.contains("$\(key): String!") && query.contains("search: $\(key),"))
                pages[key] = ["media": name == "Show 3" ? [] : [["id": Int(name.dropFirst(5)) ?? 0, "title": ["english": name]]]]
            }
            asked.append(variables.values.compactMap { $0 as? String })
            return (try JSONSerialization.data(withJSONObject: ["data": pages]), HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
    }
    func testOnlyAShowWithThatVeryNameMatches() throws {
        func show(_ id: Int, _ title: String, year: Int? = nil, romaji: String? = nil, synonyms: [String] = [], status: String = "FINISHED") throws -> Anime {
            var value: [String: Any] = ["id": id, "title": ["english": title, "romaji": romaji ?? title], "synonyms": synonyms, "status": status]
            if let year { value["seasonYear"] = year }
            return try JSONDecoder().decode(Anime.self, from: JSONSerialization.data(withJSONObject: value))
        }
        let first = try show(1, "Harbor Nights", year: 2019), second = try show(2, "Harbor Nights Season 2", year: 2026), later = try show(3, "Harbor Nights", year: 2029)
        XCTAssertEqual(NewsSeries.match("Harbor Nights", in: [later, second, first], year: 2026)?.id, 1)
        XCTAssertEqual(NewsSeries.match("Harbor Nights Season 2", in: [first, second], year: 2026)?.id, 2)
        XCTAssertEqual(NewsSeries.match("Harbor Nights", in: [second], year: 2026)?.id, 2)
        XCTAssertNil(NewsSeries.match("Harbor", in: [first, second, later]))
        XCTAssertNil(NewsSeries.match("Harbor Nights Forever", in: [first, second]))
        XCTAssertNil(NewsSeries.match("?!", in: [try show(7, "…")]))
        let spelled = try show(4, "The Actress", romaji: "Joyū no Yoru"), short = try show(5, "The Long One", synonyms: ["Nagai Yoru"])
        XCTAssertEqual(NewsSeries.match("Joyuu no Yoru", in: [short, spelled])?.id, 4)
        XCTAssertEqual(NewsSeries.match("Nagai Yoru", in: [spelled, short])?.id, 5)
    }
    func testLinkedStoryIsFoundWithItsTextOrNotAtAll() async throws {
        let transport = PostsTransport(), client = NewsPostsClient(transport: transport, directory: nil)
        let link = URL(string: "https://fapservice.com/harbor-nights/")!
        XCTAssertTrue(NewsSource.fapservice.isStory(link))
        for other in ["https://fapservice.com/", "https://fapservice.com/category/harbor/", "https://fapservice.com/feed/", "https://fapservice.com/a.jpg", "https://fapservice.com/?p=4", "https://example.com/harbor/"] {
            XCTAssertFalse(NewsSource.fapservice.isStory(URL(string: other)!), other)
        }
        XCTAssertFalse(NewsSource.animeNewsNetwork.isStory(URL(string: "https://www.animenewsnetwork.com/harbor/")!))
        let found = try await client.article(at: link, source: .fapservice), story = try XCTUnwrap(found)
        let asked = await transport.asked.count
        _ = try await client.story(story)
        let after = await transport.asked.count; XCTAssertEqual(after, asked)
        let gone = PostsTransport(); await gone.empty()
        let none = try await NewsPostsClient(transport: gone, directory: nil).article(at: link, source: .fapservice)
        XCTAssertNil(none)
    }
    private static let cornerPage = #"""
    <html><head><meta property="og:title" content="Harbor Nights &amp; More - Anime Corner" /><meta property="og:image" content="https://static.animecorner.me/2027/01/top-1024x576.png" />
    <meta property="article:published_time" content="2027-01-01T16:34:25+00:00" /></head><body><div class="menu"><p>Menu</p></div>
    <div class="inner-post-entry entry-content ac-single-entry" id="x"> <p class="a">First <em>words</em>.</p><!-- <div> --><div id="ad"> <div></div> </div>
    <figure><div style="a"><a href="https://static.animecorner.me/one.png"><div><img width="800" height="400" src="data:image/svg+xml,x" data-src="https://static.animecorner.me/one.png"></div></a></div><figcaption>A caption</figcaption></figure>
    <iframe src="https://animecorner.me/acwp-direct/youtube-iframe-handler.html?yt_embed=szXRPuwvSpA"></iframe><p>Last.</p>
    <div class="penci-single-link-pages ac-single-link-pages"> </div><div class="ac-single-tags"><a href="https://animecorner.me/tag/a/">A tag</a></div></div><p>Comments</p></body></html>
    """#
    private static let crunchyrollStory = #"""
    {"story":{"slug":"latest/2027/1/1/harbor","content":{"headline":"Harbor Nights <Returns>","lead":"A new evening.","created_at":"2027-01-01T14:00:00.000Z","hide_thumbnail_image":false,
     "thumbnail":{"filename":"https://a.storyblok.com/f/1/800x400/aa/top.jpg"},"footnote":{"type":"doc","content":[{"type":"paragraph"}]},"body":[
      {"component":"richtext","headline":"","content":{"type":"doc","content":[{"type":"heading","attrs":{"level":2},"content":[{"type":"text","text":"Cast & staff"}]},
        {"type":"paragraph","content":[{"type":"text","text":"Bold","marks":[{"type":"bold"}]},{"type":"text","text":" and a "},{"type":"text","text":"link","marks":[{"type":"link","attrs":{"href":"https://example.com/?a=1&b=2"}}]}]},
        {"type":"bullet_list","content":[{"type":"list_item","content":[{"type":"paragraph","content":[{"type":"text","text":"One"}]}]}]}]}},
      {"component":"cardpanel","header":"Other stories"},
      {"component":"columnswidget","items":[{"component":"image","image":{"filename":"https://a.storyblok.com/f/1/1000x500/bb/two.png"},"caption":{"type":"doc","content":[{"type":"paragraph"}]}}]},
      {"component":"youtubeembed","youtube":"<iframe src=\"https://www.youtube-nocookie.com/embed/szXRPuwvSpA?rel=0\"></iframe>"}]}}}
    """#
    func testAnimeCornerStoryIsReadFromItsPage() throws {
        let link = URL(string: "https://animecorner.me/harbor-nights/")!, video = URL(string: "https://www.youtube-nocookie.com/embed/szXRPuwvSpA")!
        XCTAssertTrue(NewsSource.animeCorner.isStory(link)); XCTAssertFalse(NewsSource.animeCorner.isStory(URL(string: "https://animecorner.me/category/news/")!))
        let html = try XCTUnwrap(AnimeCornerStory.text(in: Self.cornerPage)), blocks = NewsStoryBody(html: html, base: link).blocks
        func picture(_ url: String, _ ratio: Double? = nil) -> NewsStoryBody.Picture { .init(url: URL(string: url)!, full: URL(string: url)!, ratio: ratio) }
        XCTAssertEqual(blocks, [
            .pictures([picture("https://static.animecorner.me/2027/01/top-1024x576.png")]),
            .paragraph([.init("First "), .init("words", italic: true), .init(".")]),
            .pictures([picture("https://static.animecorner.me/one.png", 2)]),
            .paragraph([.init("A caption")]), .video(video), .paragraph([.init("Last.")])
        ])
        let story = try XCTUnwrap(AnimeCornerStory.article(in: Self.cornerPage, url: link))
        XCTAssertEqual(story.title, "Harbor Nights & More"); XCTAssertNotNil(story.publishedAt); XCTAssertEqual(story.source, .animeCorner)
        XCTAssertNil(AnimeCornerStory.text(in: "<p>Just a moment</p>")); XCTAssertNil(AnimeCornerStory.text(in: "<div class='entry-content'><p>Cut off"))
    }
    func testCrunchyrollStoryBecomesTextPicturesAndVideos() throws {
        let link = URL(string: "https://www.crunchyroll.com/news/latest/2027/1/1/harbor")!, data = Data(Self.crunchyrollStory.utf8)
        XCTAssertTrue(NewsSource.crunchyroll.isStory(link)); XCTAssertTrue(NewsSource.crunchyroll.isStory(URL(string: "https://crunchyroll.com/news/features/2026/12/31/best-of")!))
        for other in ["https://www.crunchyroll.com/news", "https://www.crunchyroll.com/watch/ABC/harbor", "https://www.crunchyroll.com/es/news/latest/2027/1/1/harbor"] { XCTAssertFalse(NewsSource.crunchyroll.isStory(URL(string: other)!), other) }
        let blocks = NewsStoryBody(html: try XCTUnwrap(CrunchyrollStory.text(in: data)), base: link).blocks
        func picture(_ url: String) -> NewsStoryBody.Picture { .init(url: URL(string: url + "/m/1000x0")!, full: URL(string: url)!, ratio: 2) }
        XCTAssertEqual(blocks, [
            .pictures([picture("https://a.storyblok.com/f/1/800x400/aa/top.jpg")]), .paragraph([.init("A new evening.", italic: true)]),
            .heading([.init("Cast & staff")]), .paragraph([.init("Bold", bold: true), .init(" and a "), .init("link", link: URL(string: "https://example.com/?a=1&b=2"))]),
            .item([.init("One")]), .pictures([picture("https://a.storyblok.com/f/1/1000x500/bb/two.png")]),
            .video(URL(string: "https://www.youtube-nocookie.com/embed/szXRPuwvSpA")!)
        ])
        let story = try XCTUnwrap(CrunchyrollStory.article(in: data, url: link))
        XCTAssertEqual(story.title, "Harbor Nights <Returns>"); XCTAssertEqual(story.summary, "A new evening."); XCTAssertNotNil(story.publishedAt)
        XCTAssertNil(CrunchyrollStory.text(in: Data("{}".utf8)))
    }
    func testEachPublisherIsAskedForItsOwnStory() async throws {
        let transport = PagesTransport(corner: Self.cornerPage, crunchyroll: Self.crunchyrollStory), client = NewsPostsClient(transport: transport, directory: nil)
        func article(_ address: String, _ source: NewsSource) -> NewsArticle { NewsArticle(title: "Harbor", url: URL(string: address)!, publishedAt: nil, imageURL: nil, source: source) }
        let corner = article("https://animecorner.me/harbor-nights/", .animeCorner), crunchy = article("https://www.crunchyroll.com/news/latest/2027/1/1/harbor", .crunchyroll)
        for story in [corner, crunchy, corner] { let body = try await client.story(story); XCTAssertFalse(body.blocks.isEmpty) }
        let asked = await transport.asked.map(\.absoluteString)
        XCTAssertEqual(asked.count, 2, "A story that was opened is kept"); XCTAssertEqual(asked.first, "https://animecorner.me/harbor-nights/")
        XCTAssertTrue(asked.last?.hasPrefix("https://cr-news-api-service.prd.crunchyrollsvc.com/v1/en-US/stories?slug=latest") == true, asked.last ?? "")
        // A headline that is a video needs nothing from its publisher; one on another website stays in the browser.
        let video = article("https://www.youtube.com/watch?v=szXRPuwvSpA", .liveChart), post = article("https://x.com/harbor/status/1", .liveChart)
        XCTAssertTrue(video.opensInApp); XCTAssertFalse(post.opensInApp); XCTAssertFalse(article("https://www.animenewsnetwork.com/news/harbor", .animeNewsNetwork).opensInApp)
        let player = try await client.story(video)
        XCTAssertEqual(player.blocks, [.video(URL(string: "https://www.youtube-nocookie.com/embed/szXRPuwvSpA")!)])
        let after = await transport.asked.count; XCTAssertEqual(after, 2)
        let linked = try await client.article(at: URL(string: "https://animecorner.me/another-evening/")!, source: .animeCorner)
        XCTAssertEqual(linked?.title, "Harbor Nights & More")
        let gone = try await client.article(at: URL(string: "https://animecorner.me/gone/")!, source: .animeCorner); XCTAssertNil(gone)
    }
    /// Real stories saved on this computer, when a folder is named. They never go into the project.
    func testSavedPagesFromThePublishers() throws {
        guard let path = ProcessInfo.processInfo.environment["NEWS_PAGE_FOLDER"] else { throw XCTSkip("Only with saved pages") }
        let folder = URL(fileURLWithPath: path)
        for file in try FileManager.default.contentsOfDirectory(atPath: path).sorted() where file.hasPrefix("cr_") && file.hasSuffix(".json") || file.hasPrefix("p_ac") {
            let data = try Data(contentsOf: folder.appendingPathComponent(file)), started = Date()
            let html = try XCTUnwrap(file.hasPrefix("cr_") ? CrunchyrollStory.text(in: data) : AnimeCornerStory.text(in: String(decoding: data, as: UTF8.self)), file)
            let body = NewsStoryBody(html: html, base: URL(string: "https://animecorner.me/")!)
            var kinds: [String: Int] = [:]
            for block in body.blocks { kinds[String(String(describing: block).prefix { $0 != "(" }), default: 0] += 1 }
            print("PAGE", file, kinds, "pictures", body.pictures.count, body.pictures.prefix(2).map(\.url.absoluteString), body.blocks.compactMap { if case .video(let url) = $0 { return url.absoluteString } else { return nil } }.prefix(2), Date().timeIntervalSince(started))
            XCTAssertGreaterThan(body.blocks.count, 2)
        }
    }
    func testReadingPlaceIsKeptOnlyInTheMiddle() throws {
        var places = NewsReadingPlaces(); let one = article(), two = article(slug: "two")
        places.keep(0, in: one, finished: false); XCTAssertNil(places.row(in: one))
        places.keep(7, in: one, finished: false); places.keep(4, in: two, finished: false)
        let saved = try JSONDecoder().decode(NewsReadingPlaces.self, from: JSONEncoder().encode(places))
        XCTAssertEqual(saved.row(in: one), 7); XCTAssertEqual(saved.row(in: two), 4)
        places.keep(9, in: one, finished: true); XCTAssertNil(places.row(in: one)); XCTAssertEqual(places.row(in: two), 4)
        for number in 0..<120 { places.keep(5, in: article(slug: "n\(number)"), finished: false) }
        XCTAssertNil(places.row(in: two)); XCTAssertEqual(places.row(in: article(slug: "n119")), 5)
    }
    func testOrdinaryNewsNeverAsksAnAdultPublisher() async throws {
        let transport = PostsTransport()
        _ = try? await NewsClient(transport: transport, directory: nil).snapshot(refresh: true)
        let hosts = await transport.asked.compactMap(\.host)
        XCTAssertEqual(hosts.count, NewsSource.standard.count); XCTAssertFalse(hosts.contains("fapservice.com"))
    }
}

private actor PostsTransport: HTTPTransport {
    private(set) var asked: [URL] = []
    private var gone = false
    func empty() { gone = true }
    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let url = request.url!
        asked.append(url)
        let list = #"""
        [{"link":"https://fapservice.com/harbor-nights-review/","date_gmt":"2026-12-30T00:47:04","title":{"rendered":"Harbor Nights &#8211; Review"},"jetpack_featured_media_url":"https://fapservice.com/cover.png",
          "excerpt":{"rendered":"<p>A look at the end.</p>\n<p class=\"continue-reading-button\"> <a href=\"#\">Continue reading</a></p>"}},
         {"link":"https://elsewhere.example.com/other/","date_gmt":"2026-12-29T00:00:00","title":{"rendered":"Elsewhere"},"jetpack_featured_media_url":""}]
        """#
        let body = gone ? "[]" : url.query?.contains("slug=") == true ? #"[{"link":"https://fapservice.com/harbor-nights-review/","title":{"rendered":"Harbor Nights"},"content":{"rendered":"<p>Whole text.</p>"}}]"# : list
        return (Data(body.utf8), HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
    }
}

/// Two publishers, each with its own kind of story.
private actor PagesTransport: HTTPTransport {
    private let corner: String, crunchyroll: String
    private(set) var asked: [URL] = []
    init(corner: String, crunchyroll: String) { self.corner = corner; self.crunchyroll = crunchyroll }
    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let url = request.url!; asked.append(url)
        return (Data((url.host == "animecorner.me" ? corner : crunchyroll).utf8), HTTPURLResponse(url: url, statusCode: url.path.hasPrefix("/gone") ? 404 : 200, httpVersion: nil, headerFields: nil)!)
    }
}

/// A website with this many stories, newest first, in pages of 30.
private actor ArchiveTransport: HTTPTransport {
    private var count: Int
    private(set) var asked = 0
    init(count: Int) { self.count = count }
    func publish(_ more: Int) { count += more }
    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        asked += 1
        let page = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "page" }?.value.flatMap(Int.init) ?? 1
        let numbers = Array(Array((1...count).reversed()).dropFirst((page - 1) * 30).prefix(30))
        let posts = numbers.map { ["link": "https://fapservice.com/story-\($0)/", "title": ["rendered": "Story \($0)"]] as [String: Any] }
        return (try JSONSerialization.data(withJSONObject: posts), HTTPURLResponse(url: request.url!, statusCode: numbers.isEmpty ? 400 : 200, httpVersion: nil, headerFields: nil)!)
    }
}
