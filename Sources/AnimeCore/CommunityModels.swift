import Foundation

/// Legacy destination preferences migrate to the only supported native source.
public enum CommunityDestination: String, CaseIterable, Identifiable, Sendable {
    case aniList
    public static let storageKey = "community.destination.v1"
    public var id: String { rawValue }
    public var title: String { "AniList" }
    public init(preference: String?) { self = preference.flatMap(Self.init(rawValue:)) ?? .aniList }
    public var websiteURL: URL? { nil }
}

public enum CommunitySource: String, CaseIterable, Identifiable, Codable, Sendable {
    case reddit, aniList, myAnimeList
    public var id: String { rawValue }
    public var title: String {
        switch self { case .reddit: return "Reddit · r/anime"; case .aniList: return "AniList"; case .myAnimeList: return "MyAnimeList" }
    }
}

public enum CommunityFilter: String, CaseIterable, Identifiable, Sendable {
    case general, season, myShows, episodes, saved
    public var id: String { rawValue }
    public static let feedCases: [Self] = [.season, .myShows]
    /// The parts of the Community page.
    public static let pageCases: [Self] = [.myShows, .season, .saved]
    public var feedFilter: Self { Self.feedCases.contains(self) ? self : .season }
    public var title: String {
        switch self { case .general: return L("General Anime"); case .season: return L("This Season"); case .myShows: return L("My Shows"); case .episodes: return L("Episode Discussions"); case .saved: return L("Saved") }
    }
}

public enum CommunityThreadSort: String, CaseIterable, Identifiable, Sendable {
    case active, newest, comments
    public var id: String { rawValue }
    public var title: String { self == .active ? L("Active") : (self == .newest ? L("Newest") : L("Most replies")) }
    public var aniListValue: String { self == .active ? "REPLIED_AT_DESC" : (self == .newest ? "ID_DESC" : "REPLY_COUNT_DESC") }
}

public enum CommunityCommentSort: String, CaseIterable, Identifiable, Sendable {
    case top, newest, oldest
    public var id: String { rawValue }
    public var title: String { self == .top ? L("Most liked") : (self == .oldest ? L("Oldest first") : L("Newest first")) }
    /// AniList can't order by likes: those pages are read oldest first and ordered here.
    public var aniListValue: String { self == .newest ? "ID_DESC" : "ID" }
}

public struct CommunityMedia: Codable, Hashable, Sendable {
    public let id: Int
    public let type: String?
    public let title: AnimeTitle?
    public let isAdult: Bool?
    public let coverImage: AnimeImage?
    public let bannerImage: String?
    public var name: String { title?.english ?? title?.romaji ?? title?.userPreferred ?? "Anime #\(id)" }
    public var coverURL: URL? { CommunityText.imageURL(coverImage?.large ?? coverImage?.medium ?? coverImage?.extraLarge ?? "") }
    public init(id: Int, type: String?, title: AnimeTitle?, isAdult: Bool?, coverImage: AnimeImage? = nil, bannerImage: String? = nil) {
        self.id = id; self.type = type; self.title = title; self.isAdult = isAdult
        self.coverImage = coverImage; self.bannerImage = bannerImage
    }
}

public struct CommunityThread: Identifiable, Hashable, Codable, Sendable {
    public let source: CommunitySource
    public let threadID: Int
    public let title: String
    public let author: String?
    public let activityAt: Date?
    public let commentCount: Int?
    public let media: [CommunityMedia]
    public let url: URL
    public let body: String?
    public var id: String { "\(source.rawValue)-\(threadID)" }
    public var episode: Int? { CommunityEpisodeTitle.parse(title)?.episode }
    public var mentionsEpisode: Bool { CommunityEpisodeTitle.mentionsEpisode(title) }
    public init(source: CommunitySource, threadID: Int, title: String, author: String?, activityAt: Date?, commentCount: Int?, media: [CommunityMedia] = [], url: URL, body: String? = nil) {
        self.source = source; self.threadID = threadID; self.title = title; self.author = author
        self.activityAt = activityAt; self.commentCount = commentCount; self.media = media; self.url = url; self.body = body
    }
    /// The series identity is public context; episode subtitles and plot previews are protected separately.
    public var seriesName: String? {
        if !media.isEmpty { return media.prefix(2).map(\.name).joined(separator: " · ") }
        guard let prefix = CommunityEpisodeTitle.parse(title)?.titlePrefix else { return nil }
        let name = prefix.replacingOccurrences(of: #"(?i)\[(?:spoilers?|discussion)\]"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "-–—:|·")))
        return name.isEmpty ? nil : name
    }
    public func hidesPreview(progress: [Int: Int], mappedEpisode: Int? = nil, mediaID: Int? = nil) -> Bool {
        guard mentionsEpisode else { return false }
        let number = mappedEpisode ?? episode
        let ids = mediaID.map { [$0] } ?? media.filter { $0.type == "ANIME" }.map(\.id)
        let watched = number.map { n in !ids.isEmpty && ids.allSatisfy { (progress[$0] ?? 0) >= n } } ?? false
        return !watched
    }
    public func previewTitle(progress: [Int: Int], mappedEpisode: Int? = nil, mediaID: Int? = nil) -> String {
        guard hidesPreview(progress: progress, mappedEpisode: mappedEpisode, mediaID: mediaID) else { return title }
        let label = (mappedEpisode ?? episode).map { L("Episode \($0) discussion") } ?? L("Episode discussion")
        return seriesName.map { "\($0) · \(label)" } ?? label
    }
}

public struct CommunityComment: Identifiable, Hashable, Sendable {
    public let id: Int
    public let author: String
    public let body: String
    public let createdAt: Date?
    public let score: Int?
    /// Liked by the connected account.
    public let isLiked: Bool
    public let replies: [CommunityComment]
    public init(id: Int, author: String, body: String, createdAt: Date?, score: Int?, isLiked: Bool = false, replies: [CommunityComment] = []) {
        self.id = id; self.author = author; self.body = body; self.createdAt = createdAt; self.score = score; self.isLiked = isLiked; self.replies = replies
    }
}

/// How many people like something, and whether the connected account does.
public struct CommunityLikes: Equatable, Sendable {
    public var count: Int
    public var isLiked: Bool
    public init(count: Int, isLiked: Bool) { self.count = count; self.isLiked = isLiked }
}
public enum CommunityLikeTarget: Hashable, Sendable {
    case thread(Int), comment(Int)
    public var id: Int { switch self { case .thread(let id), .comment(let id): return id } }
    var aniListValue: String { switch self { case .thread: return "THREAD"; case .comment: return "THREAD_COMMENT" } }
}

public struct CommunityThreadPage: Codable, Sendable {
    public let threads: [CommunityThread]
    public let hasNextPage: Bool
    public init(threads: [CommunityThread], hasNextPage: Bool) { self.threads = threads; self.hasNextPage = hasNextPage }
}

public struct CommunityCommentPage: Sendable {
    public let title: String
    public let body: String?
    public let comments: [CommunityComment]
    public let hasNextPage: Bool
    public let media: [CommunityMedia]?
    public let likes: CommunityLikes?
    public let replyCount: Int?
    /// Nobody can reply any more.
    public let isLocked: Bool
    public init(title: String, body: String?, comments: [CommunityComment], hasNextPage: Bool, media: [CommunityMedia]? = nil,
                likes: CommunityLikes? = nil, replyCount: Int? = nil, isLocked: Bool = false) {
        self.title = title; self.body = body; self.comments = comments; self.hasNextPage = hasNextPage; self.media = media
        self.likes = likes; self.replyCount = replyCount; self.isLocked = isLocked
    }
}

/// Conservative single-episode grammar. Ranges, decimals, specials and multiple episode references
/// remain unverified; neither a substring search nor an inferred season offset is a match.
public enum CommunityEpisodeTitle {
    public struct Parsed: Equatable, Sendable { public let episode: Int; public let titlePrefix: String }
    private static let marker = #"(?i)\b(?:episodes?|eps?\.?)\s*[#:]?\s*(\d{1,5})(?!\d)"#
    public static func mentionsEpisode(_ title: String) -> Bool {
        title.range(of: #"(?i)\b(?:episodes?|eps?\.?)\s*[#:]?\s*\d"#, options: .regularExpression) != nil
    }
    public static func parse(_ title: String) -> Parsed? {
        guard let regex = try? NSRegularExpression(pattern: marker) else { return nil }
        let range = NSRange(title.startIndex..., in: title)
        let matches = regex.matches(in: title, range: range)
        guard matches.count == 1, let match = matches.first,
              let digits = Range(match.range(at: 1), in: title), let number = Int(title[digits]), number > 0,
              let whole = Range(match.range, in: title) else { return nil }
        let suffix = String(title[whole.upperBound...])
        guard suffix.range(of: #"^\s*(?:[-–—/&,]|and\b|to\b|\.)\s*\d"#, options: [.regularExpression, .caseInsensitive]) == nil else { return nil }
        return Parsed(episode: number, titlePrefix: String(title[..<whole.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines))
    }
    public static func normalized(_ value: String) -> String {
        value.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .replacingOccurrences(of: #"[^\p{L}\p{N}]+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
    public static func aliases(for anime: Anime) -> [String] {
        var seen = Set<String>()
        return ([anime.title?.english, anime.title?.romaji, anime.title?.userPreferred].compactMap { $0 } + (anime.synonyms ?? []))
            .map(normalized).filter { !$0.isEmpty && seen.insert($0).inserted }
    }
    public static func hasExactTitlePrefix(_ thread: CommunityThread, anime: Anime) -> Bool {
        guard let parsed = parse(thread.title) else { return false }
        return aliases(for: anime).contains(normalized(parsed.titlePrefix))
    }
    public static func hasExactMedia(_ thread: CommunityThread, animeID: Int) -> Bool {
        let ids = Set(thread.media.filter { $0.type == "ANIME" }.map(\.id))
        return ids == [animeID]
    }
    public static func matches(_ thread: CommunityThread, anime: Anime, episode: Int, offset: Int = 0) -> Bool {
        let mapped = episode.addingReportingOverflow(offset)
        guard episode > 0, !mapped.overflow, let parsed = parse(thread.title), parsed.episode == mapped.partialValue else { return false }
        switch thread.source {
        case .aniList: return hasExactMedia(thread, animeID: anime.id)
        case .myAnimeList: return hasExactTitlePrefix(thread, anime: anime) // Still requires visible user confirmation: MAL omits media IDs.
        case .reddit: return false // Browser search is deliberately never represented as a verified match.
        }
    }
}

// AniList DTOs stay internal; childComments is a Json scalar and must NOT have a GraphQL selection set.
struct AniListCommunityUser: Decodable, Sendable { let name: String? }
struct AniListCommunityThread: Decodable, Sendable {
    let id: Int
    let title: String?
    let body: String?
    let user: AniListCommunityUser?
    let replyCount: Int?
    let repliedAt: Int?
    let createdAt: Int?
    var likeCount: Int? = nil
    var isLiked: Bool? = nil
    var isLocked: Bool? = nil
    let mediaCategories: [CommunityMedia]?
    var likes: CommunityLikes? { likeCount.map { CommunityLikes(count: $0, isLiked: isLiked == true) } }
    var value: CommunityThread {
        CommunityThread(source: .aniList, threadID: id, title: title ?? L("Untitled discussion"), author: user?.name,
            activityAt: (repliedAt ?? createdAt).map { Date(timeIntervalSince1970: Double($0)) }, commentCount: replyCount,
            media: mediaCategories ?? [], url: URL(string: "https://anilist.co/forum/thread/\(id)")!, body: body)
    }
}

struct AniListCommunityComment: Decodable, Sendable {
    let id: Int
    let comment: String?
    let user: AniListCommunityUser?
    let createdAt: Int?
    let likeCount: Int?
    var isLiked: Bool? = nil
    let childComments: [AniListCommunityComment]?
    func value(depth: Int = 0) -> CommunityComment {
        CommunityComment(id: id, author: user?.name ?? L("Deleted user"), body: comment ?? L("[Comment unavailable]"),
            createdAt: createdAt.map { Date(timeIntervalSince1970: Double($0)) }, score: likeCount, isLiked: isLiked == true,
            replies: depth < 30 ? (childComments ?? []).map { $0.value(depth: depth + 1) } : [])
    }
}

struct AniListCommunityThreadResult: Decodable, Sendable {
    struct ThreadPage: Decodable, Sendable { let pageInfo: PageInfo?; let threads: [AniListCommunityThread]? }
    let Page: ThreadPage
}
struct AniListCommunityCommentResult: Decodable, Sendable {
    struct CommentPage: Decodable, Sendable { let pageInfo: PageInfo?; let threadComments: [AniListCommunityComment]? }
    let Thread: AniListCommunityThread?
    let Page: CommentPage
    /// The page after it, read together for "Most liked".
    var Next: CommentPage? = nil
}
struct AniListLikeResult: Decodable, Sendable {
    struct Item: Decodable, Sendable { let likeCount: Int?; let isLiked: Bool? }
    let ToggleLikeV2: Item?
}
struct AniListReplyResult: Decodable, Sendable { let SaveThreadComment: AniListCommunityComment? }
struct AniListStartResult: Decodable, Sendable { let SaveThread: AniListCommunityThread? }
