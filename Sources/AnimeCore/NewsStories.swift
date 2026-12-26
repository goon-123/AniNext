import Foundation

/// One piece of news, with every publisher that wrote about it.
public struct NewsStory: Identifiable, Hashable, Sendable {
    public let lead: NewsArticle
    public let others: [NewsArticle]
    public var id: String { lead.id }
    public var articles: [NewsArticle] { [lead] + others }
    public init(lead: NewsArticle, others: [NewsArticle] = []) { self.lead = lead; self.others = others }
}

extension NewsFeed {
    /// Puts stories about the same thing together. Two headlines belong together
    /// only when they name the same title and the same kind of news, come from
    /// different publishers and are at most four days apart; when in doubt they
    /// stay two stories.
    public static func stories(_ articles: [NewsArticle]) -> [NewsStory] {
        var groups: [[(article: NewsArticle, headline: NewsHeadline)]] = []
        var byName: [String: [Int]] = [:]
        for article in articles {
            let headline = NewsHeadline(article.title)
            let nearby = Set(headline.names.flatMap { byName[$0] ?? [] }).sorted()
            let place = nearby.first { index in
                groups[index].allSatisfy { $0.article.source != article.source && Self.near($0.article.publishedAt, article.publishedAt) && $0.headline.isSameNews(as: headline) }
            }
            if let place { groups[place].append((article, headline)) } else { groups.append([(article, headline)]) }
            for name in headline.names { byName[name, default: []].append(place ?? groups.count - 1) }
        }
        return groups.map { group in
            // LiveChart passes on links, so a publisher's own story stands first.
            let lead = group.firstIndex { $0.article.source != .liveChart } ?? 0
            return NewsStory(lead: group[lead].article, others: group.indices.filter { $0 != lead }.map { group[$0].article })
        }
    }
    private static func near(_ a: Date?, _ b: Date?) -> Bool {
        guard let a, let b else { return false }
        return abs(a.timeIntervalSince(b)) <= 4 * 86_400
    }
}

/// The News page's stories, ready to show.
public struct NewsPage: Equatable, Sendable {
    public let stories: [NewsStory]
    /// The library title a story is about, by story.
    public let titles: [String: String]
    /// The stories about the library, newest first.
    public var mine: [NewsStory] { stories.filter { titles[$0.id] != nil } }
    /// For one series only its own stories count. Saved and History keep every
    /// story apart, the way it was saved or opened.
    public init(articles: [NewsArticle], query: NewsFeedQuery, preferences: NewsPreferences, reader: NewsReaderState,
                history: NewsReadingHistory, library: NewsLibrary, series: NewsLibraryTitle? = nil, now: Date = Date()) {
        let relevant = series.map { series in articles.filter(series.matches) } ?? articles
        let found = NewsFeed.articles(relevant, query: query, preferences: preferences, reader: reader, history: history, library: library, now: now)
            .filter { series?.matches($0) ?? true }
        let grouped = series == nil && (query.collection == .latest || query.collection == .forYou)
        stories = grouped ? NewsFeed.stories(found) : found.map { NewsStory(lead: $0) }
        titles = Dictionary(stories.compactMap { story in
            story.articles.lazy.compactMap(library.title).first.map { (story.id, $0) }
        }, uniquingKeysWith: { first, _ in first })
    }
}

/// What a headline is about, in words that can be compared.
struct NewsHeadline: Sendable {
    let names: Set<String>
    let kinds: Set<String>
    let numbers: Set<String>
    private static let ordinals = ["first": "1", "1st": "1", "second": "2", "2nd": "2", "ii": "2", "third": "3", "3rd": "3", "iii": "3",
                                   "fourth": "4", "4th": "4", "iv": "4", "fifth": "5", "5th": "5", "sixth": "6", "6th": "6"]
    private static let kindWords: [String: String] = [
        "trailer": "trailer", "trailers": "trailer", "teaser": "trailer", "pv": "trailer", "promo": "trailer", "promotional": "trailer", "video": "trailer",
        "visual": "visual", "visuals": "visual", "poster": "visual",
        "dub": "dub", "dubs": "dub", "dubbed": "dub", "english": "dub", "cast": "cast", "voice": "cast", "voices": "cast", "actor": "cast", "actors": "cast",
        "delay": "delay", "delayed": "delay", "delays": "delay", "postponed": "delay", "hiatus": "delay",
        "manga": "manga", "manhwa": "manga", "novel": "manga", "novels": "manga", "volume": "manga", "chapter": "manga",
        "film": "film", "movie": "film", "song": "song", "theme": "song", "opening": "song", "game": "game", "games": "game",
        "episode": "episode", "episodes": "episode", "stage": "stage", "musical": "stage", "license": "license", "licensed": "license", "licenses": "license",
        "acquires": "license", "review": "review", "event": "event", "panel": "event", "convention": "event", "festival": "event", "sales": "sales", "office": "sales"]
    private static let plain = Set("""
        the a an of to in on for and or with from at by is are be its his her their as this that s new news anime series tv show season part cour final light action live
        reveals revealed reveal announces announced announce announcement unveils unveiled unveil confirms confirmed gets get getting receives released releases release
        launches launch debuts debut premieres premiere premiering slated coming arrives arrive adds more official officially key box next year this first look
        january february march april may june july august september october november december winter spring summer fall
        """.split(whereSeparator: \.isWhitespace).map(String.init))
    init(_ title: String) {
        var names = Set<String>(), kinds = Set<String>(), numbers = Set<String>()
        for word in NewsFeed.normalized(title).split(separator: " ").map(String.init) {
            if word.count == 4, word.hasPrefix("19") || word.hasPrefix("20"), word.allSatisfy(\.isNumber) { continue }
            if let number = Self.ordinals[word] ?? (word.allSatisfy(\.isNumber) ? word : nil) { numbers.insert(number) }
            else if let kind = Self.kindWords[word] { kinds.insert(kind) }
            else if !Self.plain.contains(word) { names.insert(word) }
        }
        self.names = names; self.kinds = kinds; self.numbers = numbers
    }
    func isSameNews(as other: NewsHeadline) -> Bool {
        let shared = names.intersection(other.names).count, smaller = min(names.count, other.names.count)
        guard shared > 0, Double(shared) >= 0.6 * Double(smaller) else { return false }
        if !numbers.isEmpty, !other.numbers.isEmpty, numbers.isDisjoint(with: other.numbers) { return false }
        if !kinds.isEmpty, !other.kinds.isEmpty {
            guard !kinds.isDisjoint(with: other.kinds), kinds.contains("dub") == other.kinds.contains("dub") else { return false }
        } else if kinds.isEmpty != other.kinds.isEmpty {
            // One says what it is and the other doesn't: only a nearly equal name is enough.
            return shared >= 2 && names == other.names
        }
        return shared >= 2 || (names == other.names && !kinds.isEmpty)
    }
}

/// A headline about an anime that was just announced, so it can go to Planning.
public enum NewsAnnouncement {
    private static let news = ["announced", "announces", "announcement", "announce", "reveals", "revealed", "unveils", "gets", "get", "receives", "confirmed", "confirms",
                               "greenlit", "inspires", "premiere", "premieres", "debut", "debuts", "slated"]
    private static let about = ["anime", "season", "movie", "film"]
    /// About something else, even when a new anime is mentioned.
    private static let never = ["dub", "dubs", "dubbed", "english cast", "box office", "blu ray", "review", "manga ends", "game", "stage play", "live action", "novel", "manga announces"]
    private static let ends: Set<String> = ["anime", "tv", "manga", "light", "novel", "novels", "webtoon", "manhwa", "gets", "get", "reveals", "revealed", "announces", "announced",
                                            "receives", "unveils", "confirmed", "confirms", "season", "film", "movie", "to", "inspires", "premieres", "premiere", "debuts", "debut",
                                            "second", "2nd", "third", "3rd", "fourth", "4th", "is", "will", "adaptation", "returns", "slated", "greenlit", "final"]
    private static let starts: Set<String> = ["new", "original", "tv", "anime", "the anime"]
    /// The title the headline names, or nothing when it isn't about a new anime.
    public static func title(in article: NewsArticle) -> String? {
        let text = NewsFeed.normalized(article.title)
        func has(_ phrases: [String]) -> Bool { phrases.contains { NewsFeed.containsPhrase($0, in: text) } }
        guard has(news), has(about), !has(never) else { return nil }
        if let quoted = quoted(article.title) { return quoted }
        var words = article.title.split(whereSeparator: \.isWhitespace).map(String.init)
        while let first = words.first, starts.contains(bare(first)) { words.removeFirst() }
        let kept = words.prefix { !ends.contains(bare($0)) }
        guard kept.count < words.count else { return nil }
        let title = kept.joined(separator: " ").replacingOccurrences(of: #"['’]s$"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: ",:;–—-")))
        guard title.count >= 2, title.count <= 120, !NewsFeed.normalized(title).hasPrefix("studio ") else { return nil }
        return title
    }
    private static func bare(_ word: String) -> String {
        let word = NewsFeed.normalized(word)
        return word.hasSuffix(" s") ? String(word.dropLast(2)) : word
    }
    private static func quoted(_ text: String) -> String? {
        guard let range = text.range(of: #"[“"‘]([^”"’]{2,120})[”"’]"#, options: .regularExpression) else { return nil }
        let title = String(text[range].dropFirst().dropLast()).trimmingCharacters(in: .whitespaces)
        return title.count >= 2 ? title : nil
    }
    /// The one show that is certainly meant: it has this very name, isn't out yet
    /// and nothing else fits. Otherwise the reader picks.
    public static func match(_ title: String, in results: [Anime]) -> Anime? {
        let wanted = NewsFeed.normalized(title)
        let found = results.filter { $0.status == "NOT_YET_RELEASED" && AnimeUpdates.headlineAliases(for: $0).contains(wanted) }
        return found.count == 1 ? found[0] : nil
    }
}

/// The video of a story about a trailer.
public enum NewsTrailer {
    /// A story whose own link is the video.
    public static func video(at url: URL) -> Trailer? { find(in: url.absoluteString) }
    /// The first video shown on the publisher's page, before one it only links to.
    public static func find(in html: String) -> Trailer? {
        let id = #"([A-Za-z0-9_-]{11})(?![A-Za-z0-9_-])"#
        for pattern in [#"youtube(?:-nocookie)?\.com/embed/"# + id, #"(?:youtube\.com/(?:watch\?(?:[^"'\s<>]*?&(?:amp;)?)?v=|shorts/|live/)|youtu\.be/)"# + id] {
            guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive),
                  let match = regex.firstMatch(in: html, range: NSRange(html.startIndex..., in: html)),
                  let range = Range(match.range(at: 1), in: html) else { continue }
            // "videoseries" is a list, not a video.
            let found = String(html[range])
            if found.lowercased() != "videoseries" { return Trailer(id: found, site: "youtube", thumbnail: nil) }
        }
        return nil
    }
}

/// Which stories about followed series have not been announced yet.
public struct NewsAlerts: Codable, Equatable, Sendable {
    public struct Alert: Equatable, Sendable {
        public let article: NewsArticle
        public let title: String
    }
    /// Stories from before alerts were turned on are old news.
    public private(set) var since: Date
    public private(set) var sent: [String] = []
    public init(since: Date = Date()) { self.since = since }
    /// At most `limit` at once; the rest count as told, so an old pile never arrives in pieces.
    public mutating func take(from articles: [NewsArticle], preferences: NewsPreferences, reader: NewsReaderState,
                              library: NewsLibrary, limit: Int = 3, now: Date = Date()) -> [Alert] {
        var query = NewsFeedQuery(); query.unreadOnly = true
        let fresh = NewsFeed.articles(articles, query: query, preferences: preferences, reader: reader, history: NewsReadingHistory(), library: library, now: now)
            .filter { ($0.publishedAt ?? .distantPast) > since }
        var alerts: [Alert] = []
        for story in NewsFeed.stories(fresh) {
            guard let title = story.articles.lazy.compactMap(library.title).first else { continue }
            let keys = story.articles.map(NewsFeed.storyKey)
            defer { for key in keys where !sent.contains(key) { sent.append(key) } }
            if Set(keys).isDisjoint(with: sent) { alerts.append(Alert(article: story.lead, title: title)) }
        }
        if sent.count > 500 { sent.removeFirst(sent.count - 500) }
        return Array(alerts.prefix(limit))
    }
}
