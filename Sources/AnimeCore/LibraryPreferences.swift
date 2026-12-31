import Foundation

extension Array {
    /// Put in order by what `key` reads from each value. It is read once, where
    /// sorting the values themselves reads it again for every comparison: some
    /// twenty times for each title of a long library.
    func ordered<Key>(by key: (Element) -> Key, before: (Key, Key) -> Bool) -> [Element] {
        let keys = map(key)
        return indices.sorted { before(keys[$0], keys[$1]) }.map { self[$0] }
    }
}

public enum LibraryScope: String, CaseIterable, Identifiable, Sendable {
    case anime, reading
    public var id: String { rawValue }
    public var label: String {
        switch self { case .anime: return L("Anime"); case .reading: return "MangaBaka" }
    }
    public var defaultStatusKey: String { "library.\(rawValue).defaultStatus" }
    public var initialStatus: String {
        switch self { case .anime: return LibraryStatus.watching.rawValue; case .reading: return "reading" }
    }
    public struct Status: Identifiable, Sendable { public let id: String; public let label: String }
    public var statuses: [Status] {
        switch self {
        case .anime: return LibraryStatus.allCases.map { .init(id: $0.rawValue, label: $0.label) }
        case .reading: return MangaBakaReadingStatus.allCases.map { .init(id: $0.rawValue, label: $0.label) }
        }
    }
    public func openingStatus(in defaults: UserDefaults = .standard) -> String {
        let saved = defaults.string(forKey: defaultStatusKey)
        return statuses.first { $0.id == saved }?.id ?? initialStatus
    }
}

public enum ReadingLibrarySort: String, CaseIterable, Identifiable, Sendable {
    case updated = "Last updated", title = "Title", score = "Your score", rating = "Community rating"
    case progress = "Progress", volumes = "Volumes read", completion = "Completion", year = "Publication year"
    public var id: String { rawValue }
    public var defaultAscending: Bool { self == .title }
    public func directionLabel(ascending: Bool) -> String {
        switch self {
        case .title: return ascending ? "A–Z" : "Z–A"
        case .updated: return ascending ? L("Oldest first") : L("Newest first")
        case .year: return ascending ? L("Oldest first") : L("Newest first")
        default: return ascending ? L("Lowest first") : L("Highest first")
        }
    }
    public func sorted(_ values: [MangaBakaLibraryEntry], ascending: Bool) -> [MangaBakaLibraryEntry] {
        values.ordered { (id: "\($0.id)", title: $0.series?.displayTitle ?? L("Untitled series"), number: number($0)) } before: { first, second in
            if self != .title {
                if (first.number == nil) != (second.number == nil) { return first.number != nil }
                if let a = first.number, let b = second.number, a != b { return ascending ? a < b : a > b }
            }
            let order = first.title.localizedStandardCompare(second.title)
            if order == .orderedSame { return first.id < second.id }
            return self == .title && !ascending ? order == .orderedDescending : order == .orderedAscending
        }
    }
    private func number(_ entry: MangaBakaLibraryEntry) -> Double? {
        switch self {
        case .updated: return entry.updatedAt.flatMap(Self.timestamp)
        case .score: return entry.rating.flatMap { $0 > 0 ? Double($0) : nil }
        case .rating: return entry.series?.rating
        case .progress: return entry.chapter
        case .volumes: return entry.volume
        case .year: return entry.series?.year.map(Double.init)
        case .completion: return entry.series?.totalChapters.flatMap { $0 > 0 ? min(1, max(0, entry.chapter ?? 0) / $0) : nil }
        case .title: return nil
        }
    }
    private static func timestamp(_ value: String) -> Double? {
        if let numeric = Double(value), numeric.isFinite { return numeric }
        return (exact.date(from: value) ?? whole.date(from: value))?.timeIntervalSince1970
    }
    // Setting one up costs far more than reading a date with it, and a list asks once for every title.
    nonisolated(unsafe) private static let exact = formatter([.withInternetDateTime, .withFractionalSeconds])
    nonisolated(unsafe) private static let whole = formatter([.withInternetDateTime])
    private static func formatter(_ options: ISO8601DateFormatter.Options) -> ISO8601DateFormatter {
        let value = ISO8601DateFormatter(); value.formatOptions = options; return value
    }
}

// MARK: Anime

/// My Library's orders for anime. The raw values are what older versions saved.
public enum AnimeLibrarySort: String, CaseIterable, Identifiable, Sendable {
    case airing = "Airing schedule", behind = "Behind first", updated = "Last updated", title = "Title", rating = "AniList rating"
    case score = "Your score", progress = "Progress", completion = "Completion", year = "Release year"
    public static let storageKey = "library.sort", reversedKey = "library.reversed"
    public var id: String { rawValue }
    public func directionLabel(reversed: Bool) -> String {
        switch self {
        case .airing: return reversed ? L("Latest first") : L("Soonest first")
        case .title: return reversed ? "Z–A" : "A–Z"
        case .updated, .year: return reversed ? L("Oldest first") : L("Newest first")
        case .rating, .score: return reversed ? L("Lowest first") : L("Highest first")
        case .behind, .progress, .completion: return reversed ? L("Fewest first") : L("Most first")
        }
    }
    /// A title without the value sorted by stays last either way, and equal ones go by name.
    public func sorted(_ entries: [LibraryEntry], reversed: Bool = false, behind: (LibraryEntry) -> Int = { _ in 0 }) -> [LibraryEntry] {
        let ascending = self == .airing ? !reversed : reversed
        return entries.ordered { (id: $0.mediaId, title: $0.media?.displayTitle ?? "", number: number($0, behind: behind)) } before: { first, second in
            if self != .title {
                if (first.number == nil) != (second.number == nil) { return first.number != nil }
                if let a = first.number, let b = second.number, a != b { return ascending ? a < b : a > b }
            }
            let order = first.title.localizedStandardCompare(second.title)
            if order == .orderedSame { return first.id < second.id }
            return self == .title && reversed ? order == .orderedDescending : order == .orderedAscending
        }
    }
    private func number(_ entry: LibraryEntry, behind: (LibraryEntry) -> Int) -> Double? {
        switch self {
        case .airing: return entry.media?.nextAiringEpisode.map { $0.date.timeIntervalSince1970 }
        case .behind: return Double(behind(entry))
        case .updated: return entry.updatedAt.map(Double.init)
        case .title: return nil
        case .rating: return entry.media?.averageScore.map(Double.init)
        case .score: return entry.score.flatMap { $0 > 0 ? $0 : nil }
        case .progress: return Double(entry.progressValue)
        case .completion: return entry.media?.episodes.flatMap { $0 > 0 ? min(1, Double(entry.progressValue) / Double($0)) : nil }
        case .year: return entry.media?.seasonYear.map(Double.init)
        }
    }
}

// MARK: Local

/// Which saved series My Library's Local section shows. The raw values are
/// what older versions saved.
public enum SavedSeriesFilter: String, CaseIterable, Identifiable, Sendable {
    case all = "All series", several = "Several sources", linked = "Linked"
    case tracked = "In MangaBaka list", notInList = "Linked, not in list"
    case unlinked = "Not linked", duplicates = "Possible duplicates"
    public static let storageKey = "savedSeries.filter"
    public var id: String { rawValue }
}

public enum SavedSeriesOrder: String, CaseIterable, Identifiable, Sendable {
    case recent = "Last read", added = "Date added", title = "Title", unread = "Unread"
    public static let storageKey = "savedSeries.order", reversedKey = "savedSeries.reversed"
    public var id: String { rawValue }
    public func directionLabel(reversed: Bool) -> String {
        switch self {
        case .recent, .added: return reversed ? L("Oldest first") : L("Newest first")
        case .title: return reversed ? "Z–A" : "A–Z"
        case .unread: return reversed ? L("Fewest first") : L("Most first")
        }
    }
    /// Series never read, or whose chapters weren't loaded yet, stay last either
    /// way; equal ones go by when they were saved, newest first.
    public func sorted(_ entries: [MangaLibraryEntry], reversed: Bool = false) -> [MangaLibraryEntry] {
        entries.ordered { (id: $0.id, title: $0.primary.title.manga.title, savedAt: $0.savedAt, number: number($0)) } before: { first, second in
            if self == .title {
                let order = first.title.localizedStandardCompare(second.title)
                if order != .orderedSame { return reversed ? order == .orderedDescending : order == .orderedAscending }
            } else {
                if (first.number == nil) != (second.number == nil) { return first.number != nil }
                if let a = first.number, let b = second.number, a != b { return reversed ? a < b : a > b }
            }
            return first.savedAt == second.savedAt ? first.id < second.id : first.savedAt > second.savedAt
        }
    }
    private func number(_ entry: MangaLibraryEntry) -> Double? {
        switch self {
        case .recent: return entry.lastReadAt?.timeIntervalSince1970
        case .added: return entry.savedAt.timeIntervalSince1970
        case .title: return nil
        case .unread: return entry.primary.unreadCount.map(Double.init)
        }
    }
}
