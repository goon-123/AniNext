import Foundation

public enum NewsTopic: String, CaseIterable, Codable, Sendable {
    case all, announcements, dubs, trailers, manga, industry, events, reviews
    public var label: String {
        switch self {
        case .all: return L("All stories")
        case .announcements: return L("Announcements")
        case .dubs: return L("Dubs")
        case .trailers: return L("Trailers & visuals")
        case .manga: return L("Manga & novels")
        case .industry: return L("Industry")
        case .events: return L("Events")
        case .reviews: return L("Reviews")
        }
    }
    public var symbol: String {
        switch self {
        case .all: return "newspaper"
        case .announcements: return "megaphone"
        case .dubs: return "waveform"
        case .trailers: return "play.rectangle"
        case .manga: return "book.closed"
        case .industry: return "building.2"
        case .events: return "ticket"
        case .reviews: return "star.bubble"
        }
    }
    /// Convenience filters inferred from publisher headlines/categories, not verified classifications.
    public func matches(_ article: NewsArticle) -> Bool {
        guard self != .all else { return true }
        let text = NewsFeed.normalized(([article.title] + (article.categories ?? [])).joined(separator: " "))
        let words: [String]
        switch self {
        case .all: return true
        case .announcements: words = ["announced", "announces", "announcement", "reveals", "confirmed", "new anime", "season 2", "season 3", "premiere", "adaptation"]
        case .dubs: words = ["dub", "dubs", "dubbed", "dubbing", "english cast"]
        case .trailers: words = ["trailer", "trailers", "teaser", "visual", "visuals", "promotional video", "promo video"]
        case .manga: words = ["manga", "manhwa", "manhua", "webtoon", "novel", "novels", "light novel"]
        case .industry: words = ["industry", "studio", "studios", "licensing", "license", "licenses", "acquires", "acquisition", "box office", "business", "animator", "animators"]
        case .events: words = ["event", "events", "convention", "anime expo", "anime japan", "animejapan", "festival", "concert", "panel"]
        case .reviews: words = ["review", "reviews", "reviewed"]
        }
        return words.contains { NewsFeed.containsPhrase($0, in: text) }
    }
}

public enum NewsCollection: String, CaseIterable, Hashable, Sendable {
    case latest, forYou, saved, history
    public var label: String {
        switch self { case .latest: return L("Latest"); case .forYou: return L("For You"); case .saved: return L("Saved"); case .history: return L("History") }
    }
}
public enum NewsSort: String, CaseIterable, Sendable {
    case newest, oldest, unreadFirst
    public var label: String { switch self { case .newest: return L("Newest first"); case .oldest: return L("Oldest first"); case .unreadFirst: return L("Unread first") } }
}
public enum NewsTimeRange: String, CaseIterable, Sendable {
    case all, today, week, month
    public var label: String { switch self { case .all: return L("Any time"); case .today: return L("Today"); case .week: return L("Last 7 days"); case .month: return L("Last 30 days") } }
    public func includes(_ date: Date?, now: Date, calendar: Calendar = .current) -> Bool {
        guard self != .all else { return true }
        guard let date, date <= now else { return false }
        let start = self == .today ? calendar.startOfDay(for: now)
            : now.addingTimeInterval(-Double(self == .week ? 7 : 30) * 86400)
        return date >= start
    }
}

public struct NewsPreferences: Codable, Equatable, Sendable {
    public var enabledSources: Set<NewsSource> = Set(NewsSource.standard)
    public var followedTopics: Set<NewsTopic> = [.dubs]
    public var mutedKeywords: [String] = []
    /// Adult publishers come with the app's adult setting, so only the ones turned off are kept.
    public var hiddenAdultSources: Set<NewsSource> = []
    /// The publishers of the headlines on Home. Nil is the same ones as in News.
    public var homeSources: Set<NewsSource>?
    /// Leaves every other publisher out while adult content is on.
    public var adultOnly = false
    /// Whether stories of adult publishers may be shown at all, saved and read ones too.
    /// Never saved here: it follows the app's own adult setting, and is off where nobody asks.
    public var showsAdult = false
    public init() {}

    private enum CodingKeys: String, CodingKey { case enabledSources, followedTopics, mutedKeywords, hiddenAdultSources, homeSources, adultOnly }
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        // Another device may know publishers and topics this version doesn't.
        enabledSources = Set(try values.decode([String].self, forKey: .enabledSources).compactMap(NewsSource.init(rawValue:)))
        followedTopics = Set(try values.decode([String].self, forKey: .followedTopics).compactMap(NewsTopic.init(rawValue:)))
        mutedKeywords = try values.decode([String].self, forKey: .mutedKeywords)
        // Not there before build 304.
        hiddenAdultSources = Set((try values.decodeIfPresent([String].self, forKey: .hiddenAdultSources) ?? []).compactMap(NewsSource.init(rawValue:)))
        homeSources = try values.decodeIfPresent([String].self, forKey: .homeSources).map { Set($0.compactMap(NewsSource.init(rawValue:))) }
        adultOnly = try values.decodeIfPresent(Bool.self, forKey: .adultOnly) ?? false
    }
    /// What Home goes by: its own publishers, everything else as in News.
    public var forHome: NewsPreferences {
        var value = self
        if let homeSources {
            value.enabledSources = homeSources.filter { !$0.isAdult }
            value.hiddenAdultSources = Set(NewsSource.allCases.filter { $0.isAdult && !homeSources.contains($0) })
            value.adultOnly = false
        }
        return value
    }
    /// The publishers whose stories are shown right now.
    public var shownSources: [NewsSource] { NewsSource.allCases.filter(shows) }
    /// Whether stories of this publisher are shown right now. `isOn` is what was chosen for it.
    public func shows(_ source: NewsSource) -> Bool {
        if source.isAdult { return showsAdult && (adultOnly || isOn(source)) }
        return !(adultOnly && showsAdult) && isOn(source)
    }
    public func isOn(_ source: NewsSource) -> Bool { source.isAdult ? !hiddenAdultSources.contains(source) : enabledSources.contains(source) }
    public mutating func turn(_ source: NewsSource, on: Bool) {
        if source.isAdult { if on { hiddenAdultSources.remove(source) } else { hiddenAdultSources.insert(source) } }
        else if on { enabledSources.insert(source) } else { enabledSources.remove(source) }
    }
}

/// One entry of a list, or nothing when this version can't read it: a story of a
/// publisher only a newer version knows must not cost the rest of the list.
struct NewsKnown<Value: Codable>: Decodable {
    let value: Value?
    init(from decoder: Decoder) throws { value = try? Value(from: decoder) }
}

/// Device-local reading status and metadata bookmarks survive feed changes and relaunches.
public struct NewsReaderState: Codable, Equatable, Sendable {
    public private(set) var saved: [NewsArticle] = []
    public private(set) var readDates: [String: Date] = [:]
    public private(set) var migratedHistory = false
    public init() {}
    private enum CodingKeys: String, CodingKey { case saved, readDates, migratedHistory }
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        saved = try values.decode([NewsKnown<NewsArticle>].self, forKey: .saved).compactMap(\.value)
        readDates = try values.decode([String: Date].self, forKey: .readDates)
        migratedHistory = try values.decode(Bool.self, forKey: .migratedHistory)
    }
    public func isSaved(_ article: NewsArticle) -> Bool { saved.contains { NewsFeed.storyKey($0) == NewsFeed.storyKey(article) } }
    public func isRead(_ article: NewsArticle) -> Bool { readDates[NewsFeed.storyKey(article)] != nil }
    public mutating func markRead(_ article: NewsArticle, at date: Date = Date()) {
        readDates[NewsFeed.storyKey(article)] = date
        if readDates.count > 2000 {
            let newest = readDates.sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }.prefix(2000)
            readDates = Dictionary(uniqueKeysWithValues: newest.map { ($0.key, $0.value) })
        }
    }
    public mutating func markUnread(_ article: NewsArticle) { readDates[NewsFeed.storyKey(article)] = nil }
    public mutating func toggleSaved(_ article: NewsArticle) {
        if isSaved(article) { saved.removeAll { NewsFeed.storyKey($0) == NewsFeed.storyKey(article) } }
        else { saved.insert(article, at: 0) }
    }
    public mutating func migrate(_ history: NewsReadingHistory) {
        guard !migratedHistory else { return }
        for read in history.reads.sorted(by: { $0.date < $1.date }) { markRead(read.article, at: read.date) }
        migratedHistory = true
    }
}

public struct NewsLibraryTitle: Sendable {
    public let title: String
    public let aliases: [String]
    fileprivate let phrases: Set<String>
    public init(title: String, aliases: [String] = []) {
        self.title = title; self.aliases = aliases
        phrases = Set(([title] + aliases).map(NewsFeed.normalized).filter { !$0.isEmpty })
    }
    public init(anime: Anime) {
        self.init(title: anime.displayTitle, aliases: AnimeUpdates.headlineAliases(for: anime))
    }
    public func matches(_ article: NewsArticle) -> Bool { matches(headline: NewsFeed.normalized(article.title)) }
    fileprivate func matches(headline: String) -> Bool {
        let text = " " + headline + " "
        return phrases.contains { text.contains(" " + $0 + " ") }
    }
}

/// Every library title by its names, so a headline is looked up word by word
/// instead of being compared with each title.
public struct NewsLibrary: Sendable {
    private var names: [String: Int] = [:]
    private var titles: [String] = []
    private var longest = 0
    public init(_ library: [NewsLibraryTitle] = []) {
        titles = library.map(\.title)
        for (index, title) in library.enumerated() {
            for phrase in title.phrases where names[phrase] == nil {
                names[phrase] = index
                longest = max(longest, phrase.reduce(1) { $1 == " " ? $0 + 1 : $0 })
            }
        }
    }
    /// The first library title the headline names.
    public func title(in article: NewsArticle) -> String? {
        guard longest > 0 else { return nil }
        let words = NewsFeed.normalized(article.title).split(separator: " ")
        var found: Int?
        for start in words.indices {
            var phrase = ""
            for word in words[start..<min(words.count, start + longest)] {
                phrase += phrase.isEmpty ? String(word) : " " + word
                if let index = names[phrase], index < found ?? .max { found = index }
            }
        }
        return found.map { titles[$0] }
    }
}

public struct NewsFeedQuery: Equatable, Sendable {
    public var collection: NewsCollection = .latest
    public var topic: NewsTopic = .all
    public var source: NewsSource?
    public var text = ""
    public var unreadOnly = false
    public var timeRange: NewsTimeRange = .all
    public var sort: NewsSort = .newest
    public init() {}
}

public enum NewsFeed {
    public static func normalized(_ value: String) -> String {
        value.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }.joined(separator: " ")
    }
    static func containsPhrase(_ phrase: String, in normalizedText: String) -> Bool {
        let phrase = normalized(phrase)
        return !phrase.isEmpty && (" " + normalizedText + " ").contains(" " + phrase + " ")
    }
    /// LiveChart can curate a link already supplied by a publisher. Keep one story in the feed.
    public static func storyKey(_ article: NewsArticle) -> String {
        guard var parts = URLComponents(url: article.url, resolvingAgainstBaseURL: false) else { return article.id }
        parts.fragment = nil
        parts.host = parts.host?.lowercased().replacingOccurrences(of: #"^www\."#, with: "", options: .regularExpression)
        let tracking = Set(["fbclid", "gclid", "mc_cid", "mc_eid"])
        let query = parts.queryItems?.filter { !$0.name.lowercased().hasPrefix("utm_") && !tracking.contains($0.name.lowercased()) }
        parts.queryItems = query?.isEmpty == false ? query?.sorted { $0.name == $1.name ? ($0.value ?? "") < ($1.value ?? "") : $0.name < $1.name } : nil
        return parts.url?.absoluteString ?? article.id
    }
    public static func matchingTitles(_ article: NewsArticle, library: [NewsLibraryTitle]) -> [String] {
        var seen = Set<String>()
        let headline = normalized(article.title)
        return library.filter { $0.matches(headline: headline) && seen.insert($0.title).inserted }.map(\.title)
    }
    public static func articles(_ articles: [NewsArticle], query: NewsFeedQuery, preferences: NewsPreferences,
                                reader: NewsReaderState, history: NewsReadingHistory, library: [NewsLibraryTitle],
                                now: Date = Date()) -> [NewsArticle] {
        self.articles(articles, query: query, preferences: preferences, reader: reader, history: history, library: NewsLibrary(library), now: now)
    }
    public static func articles(_ articles: [NewsArticle], query: NewsFeedQuery, preferences: NewsPreferences,
                                reader: NewsReaderState, history: NewsReadingHistory, library: NewsLibrary,
                                now: Date = Date()) -> [NewsArticle] {
        let personal = query.collection == .saved || query.collection == .history
        let input: [NewsArticle]
        switch query.collection {
        case .saved: input = reader.saved
        case .history: input = history.reads.sorted { $0.date > $1.date }.map(\.article)
        default: input = articles
        }
        let search = normalized(query.text).split(separator: " ").map(String.init)
        let muted = personal ? [] : preferences.mutedKeywords.map(normalized).filter { !$0.isEmpty }
        let sorted = input.sorted {
            if query.sort == .unreadFirst, reader.isRead($0) != reader.isRead($1) { return !reader.isRead($0) }
            let a = $0.publishedAt ?? .distantPast, b = $1.publishedAt ?? .distantPast
            if a == b { return $0.id < $1.id }
            return query.sort == .oldest ? a < b : a > b
        }
        var seen = Set<String>()
        return (query.collection == .history ? input : sorted).filter { article in
            guard article.source.accepts(article.url), preferences.showsAdult || !article.source.isAdult,
                  personal || preferences.shows(article.source),
                  query.source == nil || query.source == article.source,
                  query.topic.matches(article), query.timeRange.includes(article.publishedAt, now: now),
                  !query.unreadOnly || query.collection == .history || !reader.isRead(article) else { return false }
            if !search.isEmpty || !muted.isEmpty {
                let text = normalized(([article.title, article.summary ?? "", article.source.label] + (article.categories ?? [])).joined(separator: " "))
                guard search.allSatisfy({ text.contains($0) }), !muted.contains(where: { (" " + text + " ").contains(" " + $0 + " ") }) else { return false }
            }
            if query.collection == .forYou {
                guard library.title(in: article) != nil
                    || preferences.followedTopics.contains(where: { $0 != .all && $0.matches(article) }) else { return false }
            }
            return seen.insert(storyKey(article)).inserted
        }
    }
}
