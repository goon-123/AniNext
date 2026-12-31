import Foundation

public enum AppAppearance: String, CaseIterable, Identifiable, Sendable {
    case system, light, dark
    public static let storageKey = "appearance.scheme.v1"
    public var id: String { rawValue }
    public var label: String { tr(rawValue.capitalized) }
}

/// Rotation and fractional grid widths share decoded posters instead of
/// retaining a different bitmap for every one-pixel layout variation.
public enum ArtworkDecodeSize {
    /// Every size a picture is decoded at, smallest first.
    public static let sizes = [128, 192, 256, 384, 512, 768, 1024, 1536, 2048, 2560, 3200]
    public static func pixels(for requested: Int) -> Int {
        let bounded = min(3200, max(128, requested))
        return sizes.first { $0 >= bounded } ?? 3200
    }
}

public enum StorySearchScope: String, CaseIterable, Identifiable, Sendable {
    /// `reading` is everything to read: manga and novels, from MangaBaka and the installed sources.
    case catalogs, all, anime, reading, manga, novels, sources
    public var id: String { rawValue }
    public var label: String {
        switch self {
        case .catalogs: return L("All catalogs")
        case .all: return L("All + sources")
        case .reading: return L("Manga & novels")
        default: return tr(rawValue.capitalized)
        }
    }
    public var needsAnime: Bool { self == .catalogs || self == .all || self == .anime }
    public var needsReading: Bool { self == .catalogs || self == .all || self == .reading || self == .manga || self == .novels }
    public var needsInstalledSources: Bool { self == .all || self == .reading || self == .sources }
    /// Where a search looks: each part of the app opens its own, and the page's title changes it.
    public static let places: [Self] = [.anime, .reading, .catalogs]
    public var placeTitle: String { self == .catalogs ? L("Everything") : label }
    /// What a place's results can be narrowed to; the first one is all of it.
    public var parts: [Self] {
        switch self {
        case .reading: return [.reading, .manga, .novels, .sources]
        case .catalogs: return [.catalogs, .anime, .manga, .novels, .sources]
        default: return [self]
        }
    }
    public var partTitle: String { self == .reading || self == .catalogs || self == .all ? L("All") : label }
    /// The place a search that opens on this part belongs to.
    public var place: Self {
        switch self {
        case .anime: return .anime
        case .catalogs, .all: return .catalogs
        case .reading, .manga, .novels, .sources: return .reading
        }
    }
    public func includes(_ story: ExploreStory) -> Bool {
        switch story {
        case .anime: return needsAnime
        case .reading(let value):
            if self == .catalogs || self == .all || self == .reading { return true }
            return needsReading && (self == .novels ? value.type == "novel" : value.type != "novel")
        }
    }
}

/// The last searches, newest first. They stay on this device.
public struct RecentSearches: Equatable, Sendable {
    public static let storageKey = "search.recent.v1"
    public static let limit = 8
    public private(set) var items: [String] = []
    public init(saved: String? = nil) {
        let values = saved?.data(using: .utf8).flatMap { try? JSONDecoder().decode([String].self, from: $0) } ?? []
        for value in values.reversed() { add(value) }
    }
    public var saved: String { (try? JSONEncoder().encode(items)).map { String(decoding: $0, as: UTF8.self) } ?? "[]" }
    public mutating func add(_ text: String) {
        let text = String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(100))
        guard text.count > 1 else { return }
        remove(text)
        items = Array(([text] + items).prefix(Self.limit))
    }
    public mutating func remove(_ text: String) { items.removeAll { $0.caseInsensitiveCompare(text) == .orderedSame } }
}
