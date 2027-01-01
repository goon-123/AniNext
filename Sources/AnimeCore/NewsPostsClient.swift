import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Publishers that offer whole posts, which the app shows as its own page. The
/// list and each post come from the public address every WordPress site has.
/// Nothing is asked of an adult publisher while adult anime is off.
public actor NewsPostsClient {
    private struct Text: Decodable { let rendered: String }
    private struct Post: Decodable {
        let link: URL
        let title: Text?, excerpt: Text?, content: Text?
        let date_gmt: String?
        let jetpack_featured_media_url: String?
    }
    private struct Kept: Codable { var updatedAt: Date; var articles: [NewsArticle] }
    private struct KeptBody: Codable { let story: String; let html: String }
    private static let listFile = "posts-v1.json", bodyFile = "post-bodies-v1.json"
    private let persistence = AppDataSession()
    private let transport: any HTTPTransport
    private let directory: URL?
    private var lists: [NewsSource: Kept] = [:]
    private var bodies: [KeptBody] = []
    private var restored = false
    private let listRequests = RequestCoalescer<NewsSource, [NewsArticle]>()
    private let bodyRequests = RequestCoalescer<String, NewsStoryBody>()

    public init(transport: any HTTPTransport = URLSessionTransport(), directory: URL? = NewsClient.defaultDirectory) {
        self.transport = transport; self.directory = directory
    }

    /// What was there last time, at once.
    public func cached(_ source: NewsSource) -> [NewsArticle] { restore(); return lists[source]?.articles ?? [] }

    public func articles(from source: NewsSource, refresh: Bool = false) async throws -> [NewsArticle] {
        guard source.hasFullStories else { return [] }
        restore()
        if !refresh, let kept = lists[source], (0..<900).contains(Date().timeIntervalSince(kept.updatedAt)) { return kept.articles }
        return try await listRequests.value(for: source) { try await self.fetchList(source) }
    }
    private func fetchList(_ source: NewsSource) async throws -> [NewsArticle] {
        let posts = try await posts(at: source.feedURL)
        var seen = Set<String>()
        let articles = posts.compactMap { Self.article($0, source: source) }.filter { seen.insert($0.id).inserted }
        lists[source] = Kept(updatedAt: Date(), articles: articles)
        write(Dictionary(uniqueKeysWithValues: lists.map { ($0.key.rawValue, $0.value) }), to: Self.listFile)
        return articles
    }

    /// The whole story, kept for the next time it is opened.
    public func story(_ article: NewsArticle) async throws -> NewsStoryBody {
        guard article.source.hasFullStories, article.source.accepts(article.url), let address = Self.address(of: article) else { throw ServiceError.invalidResponse }
        restore()
        let story = article.id
        if let kept = bodies.first(where: { $0.story == story }) { return NewsStoryBody(html: kept.html, base: article.url) }
        return try await bodyRequests.value(for: story) { try await self.fetchStory(story, at: address, base: article.url) }
    }
    private func fetchStory(_ story: String, at address: URL, base: URL) async throws -> NewsStoryBody {
        guard let html = try await posts(at: address).first?.content?.rendered else {
            throw ServiceError.message(L("This story is no longer on the publisher\u{2019}s website."))
        }
        let body = NewsStoryBody(html: html, base: base)
        guard !body.blocks.isEmpty else { throw ServiceError.message(L("This story has no text to show here.")) }
        bodies.removeAll { $0.story == story }
        bodies.insert(KeptBody(story: story, html: html), at: 0)
        if bodies.count > 20 { bodies.removeLast(bodies.count - 20) }
        write(bodies, to: Self.bodyFile)
        return body
    }
    static func address(of article: NewsArticle) -> URL? {
        guard var parts = URLComponents(url: article.source.feedURL, resolvingAgainstBaseURL: false),
              article.url.lastPathComponent.count > 1 else { return nil }
        parts.queryItems = [URLQueryItem(name: "slug", value: article.url.lastPathComponent), URLQueryItem(name: "_fields", value: "link,content")]
        return parts.url
    }
    private func posts(at url: URL) async throws -> [Post] {
        // These websites can take ten seconds to answer.
        var request = URLRequest(url: url); request.timeoutInterval = 40
        request.setValue("AnimeCompanion/1.1 RSS reader", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await transport.data(for: request)
        try HTTPValidation.check(response)
        guard data.count <= 3_000_000 else { throw ServiceError.message(L("The news feed is too large.")) }
        do { return try JSONDecoder().decode([Post].self, from: data) } catch { throw ServiceError.message(L("The news feed could not be read.")) }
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
            guard let source = NewsSource(rawValue: name), source.hasFullStories, (0..<(7 * 86400)).contains(Date().timeIntervalSince(kept.updatedAt)) else { continue }
            lists[source] = Kept(updatedAt: kept.updatedAt, articles: kept.articles.filter { $0.source == source && source.accepts($0.url) })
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
