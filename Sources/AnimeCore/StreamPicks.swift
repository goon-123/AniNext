import Foundation

/// How sharp a stream is, as its add-on or its release name says it.
public struct StreamQuality: Hashable, Codable, Sendable {
    /// Lines of picture. Zero when nothing says.
    public let height: Int
    public init(height: Int) { self.height = height }
    /// "1080p", "1080i", "4K".
    public init(_ text: String?) {
        let text = text?.lowercased() ?? ""
        if text == "4k" { height = 2160 } else if text == "8k" { height = 4320 }
        else { height = Int(text.prefix { $0.isNumber }) ?? 0 }
    }
    public var label: String {
        switch height { case 0: return L("Quality not listed"); case 4320: return "8K"; case 2160: return "4K"; default: return "\(height)p" }
    }
    private static let steps = [480, 576, 720, 1080, 1440, 2160, 4320]
    /// How many steps two qualities are apart.
    func distance(to other: StreamQuality) -> Int {
        if height == other.height { return 0 }
        guard height > 0, other.height > 0 else { return Self.steps.count }
        func step(_ height: Int) -> Int { Self.steps.lastIndex { $0 <= height } ?? 0 }
        return max(1, abs(step(height) - step(other.height)))
    }
}

/// One thing to watch an episode with: a stream that plays right away, or a
/// torrent TorBox has to have first.
public struct StreamPick: Identifiable, Equatable, Sendable {
    public enum Kind: Sendable { case direct, torrent }
    public let id: String
    public let kind: Kind
    /// Its place among everything the add-ons or torrent providers sent.
    public let index: Int
    /// What its add-on or release calls it.
    public let name: String
    /// The add-on or torrent provider it came from.
    public let provider: String
    public let quality: StreamQuality
    public let audio: StreamAudioInfo
    public let codec: String?
    public let size: String?
    public let seeders: Int?
    public let isBatch: Bool
    /// Why it can't play here. Nil when it can.
    public let problem: String?
    /// Everything about it in one line, for VoiceOver.
    public let spoken: String
    private let searchText: String

    public init(source: AddonStreamSource, index: Int, onTV: Bool = false) {
        let stream = source.stream, unavailable = stream.unavailableReason(onTV: onTV), metadata = StreamSourceMetadata(stream: stream)
        id = "\(source.id.addonID)-\(source.id.index)"; kind = .direct; self.index = index
        name = stream.displayName; provider = source.addonName
        quality = StreamQuality(metadata.quality); audio = metadata.audio; codec = metadata.codec; size = metadata.size
        seeders = nil; isBatch = false; problem = unavailable
        spoken = [stream.displayName, metadata.audio.label, metadata.technicalSummary, stream.details, L("From \(source.addonName)"), unavailable ?? ""]
            .filter { !$0.isEmpty }.joined(separator: " · ")
        searchText = [stream.displayName, stream.details, stream.behaviorHints?.filename ?? "", metadata.audio.searchableText,
                      metadata.technicalSummary, quality.label, source.addonName].joined(separator: " ")
    }
    public init(torrent: SeanimeTorrent, provider: String, id: String, index: Int) {
        let metadata = StreamSourceMetadata(texts: [torrent.name])
        self.id = id; kind = .torrent; self.index = index
        name = torrent.name; self.provider = provider
        quality = StreamQuality(metadata.quality); audio = metadata.audio; codec = metadata.codec; size = torrent.formattedSize
        seeders = torrent.seeders; isBatch = torrent.isBatch == true; problem = nil
        spoken = [provider, metadata.audio.label, torrent.name, torrent.formattedSize ?? L("Size unlisted"), torrent.seederSummary].joined(separator: " · ")
        searchText = [torrent.name, provider, metadata.audio.searchableText, metadata.technicalSummary, quality.label, torrent.formattedSize ?? ""].joined(separator: " ")
    }
    /// The language, or the name where no language is listed.
    public var title: String {
        if audio.english && audio.japanese { return L("English + Japanese") }
        if audio.english { return L("English") }
        if audio.japanese { return L("Japanese") }
        return audio.multiAudio ? L("Multi audio") : name
    }
    /// The line under the title.
    public var detail: String {
        if let problem { return problem }
        let parts: [String?]
        switch kind {
        case .direct: parts = [size, codec, provider]
        case .torrent: parts = [size, isBatch ? L("Batch") : nil, seeders.map { $0 == 1 ? L("1 seeder") : L("\($0) seeders") }, provider]
        }
        return parts.compactMap { $0 }.joined(separator: " · ")
    }
    func matches(_ search: String) -> Bool { search.isEmpty || searchText.localizedCaseInsensitiveContains(search) }
}

public enum StreamKindFilter: String, CaseIterable, Sendable {
    case all, streaming, torrents
    public var label: String { switch self { case .all: return L("All types"); case .streaming: return L("Streaming"); case .torrents: return L("Torrents") } }
    func includes(_ kind: StreamPick.Kind) -> Bool {
        switch self { case .all: return true; case .streaming: return kind == .direct; case .torrents: return kind == .torrent }
    }
}

/// What someone played last, so the next episode can offer the same kind.
public struct RememberedStream: Codable, Equatable, Sendable {
    public let quality: StreamQuality
    public let english: Bool
    public let japanese: Bool
    public let provider: String
    public let codec: String?
    public init(_ pick: StreamPick) {
        quality = pick.quality; english = pick.audio.english; japanese = pick.audio.japanese; provider = pick.provider; codec = pick.codec
    }
    /// Higher is closer, the first number that differs decides: the language,
    /// then the quality, and only then the same add-on and format.
    func closeness(of pick: StreamPick) -> [Int] {
        // With both languages in it nobody can tell which one was heard. English comes first here.
        let language = english ? pick.audio.english : (japanese ? pick.audio.japanese : true)
        return [language ? 1 : 0, -quality.distance(to: pick.quality),
                pick.audio.english == english && pick.audio.japanese == japanese ? 1 : 0,
                pick.provider == provider ? 1 : 0, pick.codec == codec ? 1 : 0]
    }
}

/// The last stream of each show, and the last one of all for a show that has none.
public struct RememberedStreams: Codable, Equatable, Sendable {
    public static let storageKey = "playback.rememberedStreams.v1"
    static let maximumShows = 300
    private struct Show: Codable, Equatable, Sendable { let animeID: Int; let stream: RememberedStream }
    /// The show watched last is the last one.
    private var shows: [Show] = []
    public init() {}
    public init(data: Data?) { self = data.flatMap { try? JSONDecoder().decode(Self.self, from: $0) } ?? Self() }
    public var data: Data? { try? JSONEncoder().encode(self) }
    public func stream(for animeID: Int) -> RememberedStream? { (shows.last { $0.animeID == animeID } ?? shows.last)?.stream }
    public mutating func remember(_ pick: StreamPick, animeID: Int) {
        shows.removeAll { $0.animeID == animeID }
        shows.append(Show(animeID: animeID, stream: RememberedStream(pick)))
        if shows.count > Self.maximumShows { shows.removeFirst(shows.count - Self.maximumShows) }
    }
}

/// What the stream picker shows: the one to play first, then the rest by quality.
public struct StreamPickList: Equatable, Sendable {
    public struct Filters: Equatable, Sendable {
        public var kind = StreamKindFilter.all
        public var audio = StreamAudioFilter.all
        public var sort = TorrentSort.seeders
        public var search = ""
        public var playableOnly = true
        public init(kind: StreamKindFilter = .all, audio: StreamAudioFilter = .all, sort: TorrentSort = .seeders, search: String = "", playableOnly: Bool = true) {
            self.kind = kind; self.audio = audio; self.sort = sort; self.search = search; self.playableOnly = playableOnly
        }
    }
    public struct Group: Identifiable, Equatable, Sendable {
        public let quality: StreamQuality
        public let picks: [StreamPick]
        public var id: Int { quality.height }
    }
    /// Always a stream that plays right away.
    public let best: StreamPick?
    /// The best one's quality first, then from sharp to small.
    public let groups: [Group]
    /// Everything but the best one.
    public let others: Int
    public var isEmpty: Bool { best == nil && others == 0 }

    /// `keeping` is the best one on screen. It stays unless a closer one arrives,
    /// so the Play button doesn't change under a finger while add-ons still answer.
    public init(_ picks: [StreamPick], filters: Filters = Filters(), remembered: RememberedStream? = nil, keeping: String? = nil, offersBest: Bool = true) {
        let search = filters.search.trimmingCharacters(in: .whitespacesAndNewlines)
        let shown = picks.filter {
            filters.kind.includes($0.kind) && filters.audio.includes($0.audio) && (!filters.playableOnly || $0.problem == nil) && $0.matches(search)
        }
        let direct = shown.filter { $0.kind == .direct }.sorted { left, right in
            left.audio.english == right.audio.english ? left.index < right.index : left.audio.english
        }
        let torrents = filters.sort.sorted(shown.filter { $0.kind == .torrent }.sorted { $0.index < $1.index },
                                           name: \.name, seeders: \.seeders, audio: \.audio)
        let best = offersBest ? Self.best(in: direct, remembered: remembered, keeping: keeping) : nil
        // English first, and in each language what plays right away before what TorBox has to get.
        let rest = direct.filter { $0.audio.english } + torrents.filter { $0.audio.english }
            + direct.filter { !$0.audio.english } + torrents.filter { !$0.audio.english }
        let others = rest.filter { $0.id != best?.id }
        let first = best?.quality.height
        groups = Dictionary(grouping: others, by: \.quality).map { Group(quality: $0.key, picks: $0.value) }.sorted { left, right in
            if (left.id == first) != (right.id == first) { return left.id == first }
            return left.id > right.id
        }
        self.best = best; self.others = others.count
    }
    /// The first rows of the groups, for a page that builds a long list in steps.
    public static func first(_ count: Int, of groups: [Group]) -> [Group] {
        var left = max(0, count), result: [Group] = []
        for group in groups where left > 0 {
            result.append(group.picks.count <= left ? group : Group(quality: group.quality, picks: Array(group.picks.prefix(left))))
            left -= group.picks.count
        }
        return result
    }
    private static func best(in direct: [StreamPick], remembered: RememberedStream?, keeping: String?) -> StreamPick? {
        func closeness(_ pick: StreamPick) -> [Int] { remembered?.closeness(of: pick) ?? [pick.audio.english ? 1 : 0] }
        var best: (pick: StreamPick, closeness: [Int])?
        for pick in direct where pick.problem == nil {
            let value = closeness(pick)
            guard let current = best else { best = (pick, value); continue }
            if current.closeness.lexicographicallyPrecedes(value) || (value == current.closeness && pick.id == keeping) { best = (pick, value) }
        }
        return best?.pick
    }
}
