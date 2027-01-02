#if DEBUG
import Foundation
import AnimeCore

/// Owned news metadata, served through the real RSS parser without account or publisher requests.
enum NewsPreview {
    static var active: Bool { ProcessInfo.processInfo.arguments.contains("--ui-news-preview") }
    static func resetIfNeeded() {
        guard active, !ProcessInfo.processInfo.arguments.contains("--ui-news-keep-state") else { return }
        for key in ["news.reader.v1", "news.preferences.v1", "news.readingHistory", "news.compact", "news.unreadOnly", NewsReadingPlaces.storageKey] + NewsTextLook.keys {
            UserDefaults.standard.removeObject(forKey: key)
        }
        var history = NewsReadingHistory()
        if let article = articles.last { history.record(article) }
        if let data = try? JSONEncoder().encode(history) {
            UserDefaults.standard.set(String(data: data, encoding: .utf8), forKey: "news.readingHistory")
        }
    }
    /// A post as the publishers with whole stories send it, with made-up words and drawn pictures.
    static func posts(whole: Bool, page: Int, slug: String? = nil) -> String {
        if !whole, page > 2 { return "[]" }
        if slug == "harbor-nights-part-one" {
            let post: [String: Any] = ["link": "https://fapservice.com/harbor-nights-part-one/", "date_gmt": "2026-06-01T10:00:00", "title": ["rendered": "Harbor Nights &#8211; How it began"], "content": ["rendered": "<p>The first evening at the harbor.</p>"]]
            return (try? JSONSerialization.data(withJSONObject: [post])).map { String(decoding: $0, as: UTF8.self) } ?? "[]"
        }
        if slug == "harbor-nights-part-1" {
            func series(_ name: String, _ number: Int) -> String {
                "<p><strong>\(name)</strong></p><p>&nbsp;</p><p><img src='https://catalog-preview.invalid/banner/post-\(number).png' width='900' height='506' /></p><p>A quiet evening with \(name), and a few words about it.</p>"
            }
            let body = "<p>Lanterns are lit for the new season.</p><h1>Harbor Nights</h1><p>The crew comes back.</p>" + series("Paper Lantern", 2) + series("A Name Nobody Knows", 3) + series("Glass Harbor", 4) + "<p>That was the season.</p>"
            let post: [String: Any] = ["link": "https://fapservice.com/harbor-nights-part-1/", "content": ["rendered": body]]
            return (try? JSONSerialization.data(withJSONObject: [post])).map { String(decoding: $0, as: UTF8.self) } ?? "[]"
        }
        let link = "https://fapservice.com/harbor-nights-review/"
        func image(_ number: Int) -> String { "<a href='https://catalog-preview.invalid/banner/post-\(number).png'><img src='https://catalog-preview.invalid/banner/post-\(number).png' width='900' height='506' /></a>" }
        let body = "<p>Our look at the <strong>last two episodes</strong> of <em>Harbor Nights</em>.</p><p>Two long evenings by the water, told in one sitting.</p><iframe src='https://catalog-preview.invalid/embed-harbor.html'></iframe><h2>Episode 11</h2><p>\(image(1))</p><p>The crew returns to the lighthouse, and nobody is ready for what waits there. <a href='https://fapservice.com/harbor-nights-part-one/'>Our first review</a> has the start.</p><p>\(image(2))\(image(3))\(image(4))\(image(5))</p><h2>Episode 12</h2><blockquote><p>See you at the next tide.</p></blockquote><ul><li>Music: warm and quiet.</li><li>Drawings: steady to the end.</li></ul>" + (1...36).map { "<p>Note \($0): the tide turns, the lamps are lit, and the crew counts the boats once more before the night is over.</p>" }.joined() + "<p><iframe src='https://video.example.com/embed/1'></iframe></p>"
        func item(_ number: Int) -> [String: Any] {
            ["link": "https://fapservice.com/harbor-nights-part-\(number)/", "date_gmt": String(Date().addingTimeInterval(-86_400 * Double(number)).ISO8601Format().dropLast()),
             "title": ["rendered": "Harbor Nights &#8211; Part \(number)"], "excerpt": ["rendered": "<p>An older look at the harbor.</p>"]]
        }
        let first: [String: Any] = ["link": link, "date_gmt": String(Date().addingTimeInterval(-300).ISO8601Format().dropLast()), "title": ["rendered": "Harbor Nights &#8211; TV Anime Review Episode 11-12 [END]"],
                                    "excerpt": ["rendered": "<p>Our look at the last two episodes.</p>"], "jetpack_featured_media_url": "https://catalog-preview.invalid/banner/post-1.png"]
        // A full first page, so there is a second one to scroll to.
        let posts: [[String: Any]] = whole ? [["link": link, "content": ["rendered": body]]] : page == 1 ? [first] + (1...29).map(item) : (30...34).map(item)
        return (try? JSONSerialization.data(withJSONObject: posts)).map { String(decoding: $0, as: UTF8.self) } ?? "[]"
    }
    static var articles: [NewsArticle] {
        let values: [(NewsSource, String, String, String, String)] = [
            (.animeNewsNetwork, "harbor-dub", "Phase 2 tracked title announces an English dub", "A new English cast joins the returning adventure. The publisher shares its first details.", "Dubs"),
            (.animeNewsNetwork, "moonlit-season", "Moonlit Relay reveals its second season", "The original team returns for another story beneath the city lights.", "Announcements"),
            (.crunchyroll, "summer-trailer", "Summer Signal trailer and new visual arrive", "A first look at the seaside story, with a new trailer and character artwork.", "Trailers"),
            (.crunchyroll, "glass-cast", "Glass Harbor English cast announced", "Meet the voices behind the new English dub.", "Dubs"),
            (.animeCorner, "lantern-manga", "Paper Lantern manga announces final volume", "The illustrated mystery reaches its final volume this winter.", "Manga"),
            (.animeCorner, "harbor-studio", "Studio Harbor expands its animation team", "The independent studio introduces a new training program.", "Industry"),
            (.liveChart, "duplicate", "Phase 2 tracked title announces an English dub", "An official announcement shared by the publisher.", "Dubs"),
            (.liveChart, "night-panel", "Night Festival announces convention panel", "Creators join a conversation about the next chapter of the series.", "Events")
        ]
        return values.enumerated().map { index, value in
            let day = value.0 == .crunchyroll ? "latest/2026/9/1/" : ""
            let domain = value.0 == .animeNewsNetwork ? "www.animenewsnetwork.com" : value.0 == .crunchyroll ? "www.crunchyroll.com" : value.0 == .animeCorner ? "animecorner.me" : "official.example.com"
            let url = value.1 == "duplicate" ? "https://www.animenewsnetwork.com/news/harbor-dub" : value.0 == .animeCorner ? "https://\(domain)/\(value.1)/" : "https://\(domain)/news/\(day)\(value.1)"
            return NewsArticle(title: value.2, url: URL(string: url)!, publishedAt: Date().addingTimeInterval(-Double(index + 1) * 900),
                imageURL: URL(string: "https://catalog-preview.invalid/banner/news-\(index).png"), source: value.0,
                headlineID: value.0 == .liveChart ? 990000 + index : nil, summary: value.3, categories: [value.4])
        }
    }
}
struct NewsPreviewTransport: HTTPTransport {
    /// A story as Crunchyroll's own website gets it.
    private static var crunchyrollStory: String {
        func text(_ words: String) -> String { "{\"type\":\"doc\",\"content\":[{\"type\":\"paragraph\",\"content\":[{\"type\":\"text\",\"text\":\"\(words)\"}]}]}" }
        return """
        {"story":{"content":{"headline":"Summer Signal","lead":"A first look at the seaside story.","hide_thumbnail_image":false,"thumbnail":{"filename":"https://catalog-preview.invalid/banner/news-2.png"},"body":[
        {"component":"richtext","headline":"","content":\(text("Every word of the signal stands in the app."))},
        {"component":"youtubeembed","youtube":"<iframe src='https://www.youtube-nocookie.com/embed/aqz-KE-bpKQ'></iframe>"},
        {"component":"richtext","headline":"The team","content":\(text("The studio returns to the coast for a second summer."))},
        {"component":"image","image":{"filename":"https://catalog-preview.invalid/banner/news-3.png"}}]}}}
        """
    }
    private static let cornerPage = """
    <html><head><meta property="og:title" content="Paper Lantern"></head><body><div class="inner-post-entry entry-content"><p>The last lantern is lit this winter.</p>
    <div id="ad"></div><figure><div><img width="900" height="506" data-src="https://catalog-preview.invalid/banner/news-4.png"></div></figure><p>The publisher thanks its readers.</p></div></body></html>
    """
    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        if let url = request.url, url.host == "animecorner.me", let term = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "s" })?.value {
            let active = ProcessInfo.processInfo.arguments.contains("--ui-news-series-preview")
            let titles = active ? ["Moonlit Relay Season 2 English dub announced", "Tsukikage Relay announces new cast"] : []
            let items = titles.enumerated().map { index, title in
                """
                <article class="ac-archive-card"><div class="ac-archive-card__body">
                <h2><a href="https://animecorner.me/relay-archive-\(index)">\(title)</a></h2>
                <time>September 1, 2026</time><p>Owned listing excerpt from the series archive.</p>
                </div></article>
                """
            }.joined()
            let empty = titles.isEmpty ? "<div class='ac-search-empty'></div>" : ""
            let body = "<section class='ac-search-shell'><form class='ac-search-form'><input name='s' value='\(term)'></form><div class='ac-archive-grid'>\(items)</div>\(empty)</section>"
            let failed = ProcessInfo.processInfo.arguments.contains("--ui-news-series-failed")
            try await Task.sleep(for: .milliseconds(150))
            return (Data(body.utf8), HTTPURLResponse(url: url, statusCode: failed ? 503 : 200, httpVersion: nil, headerFields: nil)!)
        }
        if let url = request.url, url != NewsSource.animeCorner.feedURL, url.host == "animecorner.me" || url.path.hasSuffix("/en-US/stories") {
            try await Task.sleep(for: .milliseconds(150))
            return (Data((url.host == "animecorner.me" ? Self.cornerPage : Self.crunchyrollStory).utf8), HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
        if let url = request.url, url.host == "fapservice.com" {
            try await Task.sleep(for: .milliseconds(150))
            let asked = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
            func value(_ name: String) -> String? { asked.first { $0.name == name }?.value }
            return (Data(NewsPreview.posts(whole: value("slug") != nil, page: value("page").flatMap(Int.init) ?? 1, slug: value("slug")).utf8), HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
        guard let url = request.url, let source = NewsSource.allCases.first(where: { $0.feedURL == url }) else { throw ServiceError.invalidResponse }
        try await Task.sleep(for: .milliseconds(150))
        let items = NewsPreview.articles.filter { $0.source == source }.map { article in
            """
            <item><title><![CDATA[\(article.title)]]></title><link>\(article.url.absoluteString)</link>
            <guid>https://www.livechart.me/headlines/\(article.headlineID ?? 1)</guid>
            <pubDate>\(article.publishedAt!.ISO8601Format())</pubDate><description><![CDATA[<p>\(article.summary!)</p>]]></description>
            <category>\(article.categories!.first!)</category><enclosure type="image/png" url="\(article.imageURL!.absoluteString)"/></item>
            """
        }.joined()
        let status = ProcessInfo.processInfo.arguments.contains("--ui-news-partial") && source == .animeCorner ? 503 : 200
        return (Data("<rss version='2.0'><channel>\(items)</channel></rss>".utf8),
                HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!)
    }
}
#endif
