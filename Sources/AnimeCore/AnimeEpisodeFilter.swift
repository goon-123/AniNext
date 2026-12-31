import Foundation

public enum AnimeEpisodeFilter: String, CaseIterable, Identifiable, Hashable, Codable, Sendable {
    case all, unwatched, watched
    public static let storageKey = "episodes.defaultFilter.v1"
    public static func defaultValue(saved: String) -> Self { Self(rawValue: saved) ?? .unwatched }
    public var id: String { rawValue }
    public var title: String { tr(rawValue.capitalized) }
    public func includes(episode: Int, watchedThrough: Int) -> Bool {
        switch self {
        case .all: return true
        case .unwatched: return episode > watchedThrough
        case .watched: return episode <= watchedThrough
        }
    }
}

/// A few anime picked one by one, saved as a short list.
struct AnimePicks: Equatable, Sendable {
    static let limit = 500
    /// Most recently changed last, so the oldest choices are dropped first.
    private(set) var ids: [Int]
    init(saved: String?) {
        let decoded = saved.flatMap { $0.data(using: .utf8) }.flatMap { try? JSONDecoder().decode([Int].self, from: $0) } ?? []
        var seen = Set<Int>()
        ids = Array(decoded.reversed().filter { seen.insert($0).inserted }.reversed().suffix(Self.limit))
    }
    mutating func set(_ picked: Bool, for id: Int) {
        ids.removeAll { $0 == id }
        guard picked else { return }
        ids.append(id)
        if ids.count > Self.limit { ids.removeFirst(ids.count - Self.limit) }
    }
    var saved: String { String(decoding: (try? JSONEncoder().encode(ids)) ?? Data("[]".utf8), as: UTF8.self) }
}

/// Anime whose episode list runs newest first. Every other anime lists oldest first.
public struct EpisodeOrderPreferences: Equatable, Sendable {
    public static let storageKey = "episodes.newestFirst.v1"
    public static let limit = AnimePicks.limit
    private var picks: AnimePicks
    public init(saved: String? = nil) { picks = AnimePicks(saved: saved) }
    public var ids: [Int] { picks.ids }
    public func newestFirst(_ id: Int) -> Bool { picks.ids.contains(id) }
    public mutating func set(_ newestFirst: Bool, for id: Int) { picks.set(newestFirst, for: id) }
    public var saved: String { picks.saved }
}
