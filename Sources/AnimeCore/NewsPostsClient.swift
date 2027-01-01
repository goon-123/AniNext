import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Publishers that offer whole stories, which the app shows as its own page.
/// One has a public list of all its posts; the others' headlines come from their
/// feeds, and a story is asked for when someone opens it or the one before it. Nothing is asked of an adult publisher while adult anime is off.
public actor NewsPostsClient {
    private struct Text: Decodable { let rendered: String }
    private struct Post: Decodable {
        let link: URL
        let title: Text?, excerpt: Text?, content: Text?
        let date_gmt: String?
        let jetpack_featured_media_url: String?
    }
    private struct Kept: Codable {
        var updatedAt: Date
        var articles: [NewsArticle]
        /// How far back the list goes, in pages of the website's own.
        var pages: Int? = nil
        var ended: Bool? = nil
    }
    private static let pageSize = 30, keptBodies = 40
    private struct KeptBody: Codable { let story: String; let html: String }
    private static let listFile = "posts-v1.json", bodyFile = "post-bodies-v1.json"
    private let persistence = AppDataSession()
    private let transport: any HTTPTransport
    private let directory: URL?
    private var lists: [NewsSource: Kept] = [:]
    private var bodies: [KeptBody] = []
    private var restored = false
    private let listRequests = RequestCoalescer<NewsSource, [NewsArticle]>()
    private let olderRequests = RequestCoalescer<NewsSource, [NewsArticle]>()
    private let bodyRequests = RequestCoalescer<String, NewsStoryBody>()

    public init(transport: any HTTPTransport = URLSessionTransport(), directory: URL? = NewsClient.defaultDirectory) {
        self.transport = transport; self.directory = directory
    }

    /// What was there last time, at once.
    public func cached(_ source: NewsSource) -> [NewsArticle] { restore(); return lists[source]?.articles ?? [] }

    public func articles(from source: NewsSource, refresh: Bool = false) async throws -> [NewsArticle] {
        guard source.listsPosts else { return [] }
        restore()
        if !refresh, let kept = lists[source], (0..<900).contains(Date().timeIntervalSince(kept.updatedAt)) { return kept.articles }
        return try await listRequests.value(for: source) { try await self.fetchList(source) }
    }
    private func fetchList(_ source: NewsSource) async throws -> [NewsArticle] {
        let fresh = try await posts(at: source.feedURL).compactMap { Self.article($0, source: source) }
        var list = Kept(updatedAt: Date(), articles: fresh)
        // The older ones stay under the new ones, unless so much is new that some would be missing in between.
        let names = Set(fresh.map(\.id))
        if let before = lists[source], before.articles.contains(where: { names.contains($0.id) }) {
            list.articles += before.articles; list.pages = before.pages; list.ended = before.ended
        }
        return keep(list, for: source)
    }
    private func keep(_ list: Kept, for source: NewsSource) -> [NewsArticle] {
        var list = list, seen = Set<String>()
        list.articles = list.articles.filter { seen.insert($0.id).inserted }
        lists[source] = list
        write(Dictionary(uniqueKeysWithValues: lists.map { ($0.key.rawValue, $0.value) }), to: Self.listFile)
        return list.articles
    }
    public func hasOlder(_ source: NewsSource) -> Bool { restore(); return lists[source].map { $0.ended != true && !$0.articles.isEmpty } ?? false }
    /// The list with one more page of older stories under it.
    public func older(from source: NewsSource) async throws -> [NewsArticle] {
        guard hasOlder(source) else { return cached(source) }
        return try await olderRequests.value(for: source) { try await self.fetchOlder(source) }
    }
    private func fetchOlder(_ source: NewsSource) async throws -> [NewsArticle] {
        let page = (lists[source]?.pages ?? 1) + 1
        var found: [Post] = []
        do { found = try await posts(at: source.feedURL.appending(queryItems: [URLQueryItem(name: "page", value: String(page))])) }
        // What the website says to a page after the last one.
        catch ServiceError.http(400) {}
        guard var list = lists[source] else { return [] }
        list.articles += found.compactMap { Self.article($0, source: source) }
        list.pages = page; list.ended = found.count < Self.pageSize
        return keep(list, for: source)
    }
    /// Gets these stories before someone opens them, one at a time and with the
    /// pause the website asks programs to make.
    public func prepare(_ stories: [NewsArticle], pause: Duration = .seconds(15)) async {
        restore()
        var asked = false
        for story in stories where story.opensInApp && story.source.hasFullStories && !bodies.contains(where: { $0.story == story.id }) {
            if asked { try? await Task.sleep(for: pause) }
            guard !Task.isCancelled else { return }
            asked = true
            _ = try? await self.story(story)
        }
    }

    /// The whole story, kept for the next time it is opened.
    public func story(_ article: NewsArticle) async throws -> NewsStoryBody {
        // A story that is a video: its player is the page.
        if let id = NewsTrailer.video(at: article.url)?.id, let player = URL(string: "https://www.youtube-nocookie.com/embed/" + id) { return NewsStoryBody(blocks: [.video(player)]) }
        guard article.source.hasFullStories, article.source.accepts(article.url), let address = Self.address(of: article) else { throw ServiceError.invalidResponse }
        restore()
        let story = article.id
        if let kept = bodies.first(where: { $0.story == story }) { return NewsStoryBody(html: kept.html, base: article.url) }
        return try await bodyRequests.value(for: story) { try await self.fetchStory(story, from: article.source, at: address, base: article.url) }
    }
    private func fetchStory(_ story: String, from source: NewsSource, at address: URL, base: URL) async throws -> NewsStoryBody {
        var found: String?
        do {
            switch source {
            case .crunchyroll: found = CrunchyrollStory.text(in: try await data(at: address))
            case .animeCorner: found = AnimeCornerStory.text(in: String(decoding: try await data(at: address), as: UTF8.self))
            default: found = try await posts(at: address).first?.content?.rendered
            }
        } catch ServiceError.http(404) {}
        guard let html = found else {
            throw ServiceError.message(L("This story is no longer on the publisher\u{2019}s website."))
        }
        let body = NewsStoryBody(html: html, base: base)
        guard !body.blocks.isEmpty else { throw ServiceError.message(L("This story has no text to show here.")) }
        keepBody(html, of: story)
        return body
    }
    /// The story at an address another story links to, or nothing when the website has no such post.
    public func article(at url: URL, source: NewsSource) async throws -> NewsArticle? {
        guard source.isStory(url) else { return nil }
        restore()
        let wanted = NewsArticle(title: "", url: url, publishedAt: nil, imageURL: nil, source: source)
        if let known = lists[source]?.articles.first(where: { $0.id == wanted.id }) { return known }
        if !source.listsPosts {
            guard let address = Self.address(of: wanted) else { return nil }
            let found: Data
            do { found = try await data(at: address) } catch ServiceError.http(404) { return nil }
            let page = String(decoding: found, as: UTF8.self)
            let article = source == .crunchyroll ? CrunchyrollStory.article(in: found, url: url) : AnimeCornerStory.article(in: page, url: url)
            if let article, let html = source == .crunchyroll ? CrunchyrollStory.text(in: found) : AnimeCornerStory.text(in: page) { keepBody(html, of: article.id); return article }
            return nil
        }
        guard let address = Self.address(of: wanted, fields: "link,date_gmt,title,excerpt,content,jetpack_featured_media_url"),
              let post = try await posts(at: address).first, let article = Self.article(post, source: source) else { return nil }
        // Its text came along, so it opens without asking again.
        if let html = post.content?.rendered, !html.isEmpty { keepBody(html, of: article.id) }
        return article
    }
    private func keepBody(_ html: String, of story: String) {
        bodies.removeAll { $0.story == story }
        bodies.insert(KeptBody(story: story, html: html), at: 0)
        if bodies.count > Self.keptBodies { bodies.removeLast(bodies.count - Self.keptBodies) }
        write(bodies, to: Self.bodyFile)
    }
    static func address(of article: NewsArticle, fields: String = "link,content") -> URL? {
        switch article.source {
        case .animeCorner: return article.url
        case .crunchyroll:
            guard let story = NewsSource.crunchyrollStory(article.url) else { return nil }
            return URL(string: "https://cr-news-api-service.prd.crunchyrollsvc.com/v1/en-US/stories")?.appending(queryItems: [URLQueryItem(name: "slug", value: story)])
        default: break
        }
        guard var parts = URLComponents(url: article.source.feedURL, resolvingAgainstBaseURL: false),
              article.url.lastPathComponent.count > 1 else { return nil }
        parts.queryItems = [URLQueryItem(name: "slug", value: article.url.lastPathComponent), URLQueryItem(name: "_fields", value: fields)]
        return parts.url
    }
    private func posts(at url: URL) async throws -> [Post] {
        let found = try await data(at: url)
        do { return try JSONDecoder().decode([Post].self, from: found) } catch { throw ServiceError.message(L("The news feed could not be read.")) }
    }
    private func data(at url: URL) async throws -> Data {
        // These websites can take ten seconds to answer.
        var request = URLRequest(url: url); request.timeoutInterval = 40
        request.setValue("AnimeCompanion/1.1 RSS reader", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await transport.data(for: request)
        try HTTPValidation.check(response)
        guard data.count <= 3_000_000 else { throw ServiceError.message(L("The news feed is too large.")) }
        return data
    }
    private static func article(_ post: Post, source: NewsSource) -> NewsArticle? {
        let title = TextSanitizer.plain(post.title?.rendered ?? "")
        guard source.accepts(post.link), !title.isEmpty else { return nil }
        // The end of an excerpt is the theme's own "Continue reading" button.
        let excerpt = (post.excerpt?.rendered ?? "").replacingOccurrences(of: #"(?is)<p class="continue-reading.*?</p>"#, with: "", options: .regularExpression)
        let summary = TextSanitizer.plain(excerpt).replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        let image = post.jetpack_featured_media_url.flatMap(URL.init(string:)).flatMap { $0.scheme == "https" && $0.host != nil ? $0 : nil }
        return NewsArticle(title: title, url: post.link, publishedAt: post.date_gmt.flatMap { SourceDates.parse($0 + "Z") }, imageURL: image, source: source,
                           summary: summary.isEmpty ? nil : String(summary.prefix(500)))
    }

    private func restore() {
        guard !restored else { return }
        restored = true
        for (name, kept) in read([String: Kept].self, from: Self.listFile) ?? [:] {
            guard let source = NewsSource(rawValue: name), source.listsPosts, (0..<(7 * 86400)).contains(Date().timeIntervalSince(kept.updatedAt)) else { continue }
            var list = kept
            list.articles = kept.articles.filter { $0.source == source && source.accepts($0.url) }
            lists[source] = list
        }
        bodies = read([KeptBody].self, from: Self.bodyFile) ?? []
    }
    private func read<Value: Decodable>(_ type: Value.Type, from name: String) -> Value? {
        guard let file = directory?.appendingPathComponent(name), let size = try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= 8_000_000,
              let data = try? Data(contentsOf: file) else { return nil }
        return try? JSONDecoder().decode(Value.self, from: data)
    }
    private func write(_ value: some Encodable, to name: String) {
        guard let directory, let data = try? JSONEncoder().encode(value), data.count <= 8_000_000 else { return }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? persistence.write(data, to: directory.appendingPathComponent(name), options: .atomic)
    }
}
