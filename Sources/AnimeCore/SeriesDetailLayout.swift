import Foundation

public enum SeriesDetailPage: String, CaseIterable, Hashable, Sendable {
    case anime, manga, reader
    public var storageKey: String { "series.layout.\(rawValue).v1" }
    public var title: String {
        switch self {
        case .anime: return L("Anime sections")
        case .manga: return L("Manga & novel sections")
        case .reader: return L("Reader sections")
        }
    }
    public var explanation: String {
        switch self {
        case .anime: return L("Show or hide header sections and arrange More Info. Episodes and recommendations have their own tabs.")
        case .manga: return L("Drag the handles to arrange all manga and novel series pages.")
        case .reader: return L("The cover, reading button and sources stay at the top, with genres beside the cover. Hide genres, or arrange the synopsis and chapters below.")
        }
    }
    public var sections: [SeriesDetailSection] {
        switch self {
        case .anime:
            return [.watchlist, .synopsis, .characters, .information, .broadcast, .related, .recommendations,
                    .artwork, .news, .reviews, .trailer, .links]
        case .manga:
            return [.watchlist, .reading, .synopsis, .publication, .tags, .adaptations,
                    .coverage, .related, .artwork, .links]
        case .reader:
            return [.synopsis, .genres, .chapters]
        }
    }
}

public enum SeriesDetailSection: String, Identifiable, Codable, Hashable, Sendable {
    case watchlist, synopsis, information, broadcast, related, recommendations, artwork, trailer
    case dubSchedule, news, discussions, reviews, links, reading, publication, adaptations, coverage
    case tags, chapters, genres, sourceLink
    case characters
    public var id: String { rawValue }
    public func title(on page: SeriesDetailPage) -> String {
        switch self {
        case .watchlist: return page == .anime ? L("Watchlist & progress") : L("Library & progress")
        case .synopsis: return page == .manga ? L("The story") : L("Synopsis")
        case .information: return L("Information")
        case .broadcast: return L("Original broadcast")
        case .related: return page == .manga ? L("Related & recommendations") : L("Related entries")
        case .recommendations: return page == .anime ? L("Similar") : L("You may also like")
        case .artwork: return L("Artwork & covers")
        case .trailer: return L("Trailer")
        case .dubSchedule: return L("English dub")
        case .news: return L("Series news")
        case .discussions: return L("Discussions")
        case .reviews: return L("Reviews & discussions")
        case .links: return page == .anime ? L("External links") : L("Links")
        case .reading: return page == .reader ? L("Continue reading") : L("Reading source")
        case .publication: return L("Publication & ratings")
        case .adaptations: return L("Related anime")
        case .coverage: return L("Anime chapter coverage")
        case .tags: return L("Tags")
        case .chapters: return L("Chapters")
        case .genres: return L("Genres")
        case .sourceLink: return L("Library link")
        case .characters: return L("Characters")
        }
    }
}

/// Page-scoped, device-local order and visibility. The original array-only
/// format migrates without losing its order. Hiding never deletes content.
public struct SeriesDetailLayout: Equatable, Sendable {
    public let page: SeriesDetailPage
    public private(set) var order: [SeriesDetailSection]
    public private(set) var hidden: Set<SeriesDetailSection>
    public var visible: [SeriesDetailSection] { order.filter { !hidden.contains($0) } }
    private struct Saved: Codable {
        let order: [String]
        let hidden: [String]?
    }
    public init(page: SeriesDetailPage, saved: String = "") {
        self.page = page
        let data = Data(saved.utf8.prefix(16_385))
        let snapshot = data.count <= 16_384 ? (try? JSONDecoder().decode(Saved.self, from: data)) : nil
        let legacy = data.count <= 16_384 ? (try? JSONDecoder().decode([String].self, from: data)) : nil
        let values = snapshot?.order ?? legacy ?? []
        let allowed = Set(page.sections)
        var seen = Set<SeriesDetailSection>()
        order = values.compactMap(SeriesDetailSection.init(rawValue:)).map { page == .anime && $0 == .discussions ? .reviews : $0 }
            .filter { allowed.contains($0) && seen.insert($0).inserted }
        order += page.sections.filter { seen.insert($0).inserted }
        hidden = Set((snapshot?.hidden ?? []).compactMap(SeriesDetailSection.init(rawValue:))).intersection(allowed)
        if page == .anime, values.contains(SeriesDetailSection.discussions.rawValue),
           !(snapshot?.hidden ?? []).contains(SeriesDetailSection.discussions.rawValue) {
            hidden.remove(.reviews)
        }
    }
    public var saved: String {
        let value = Saved(order: order.map(\.rawValue), hidden: hidden.map(\.rawValue).sorted())
        return (try? JSONEncoder().encode(value)).flatMap { String(data: $0, encoding: .utf8) } ?? ""
    }
    public mutating func setVisible(_ section: SeriesDetailSection, _ visible: Bool) {
        guard order.contains(section) else { return }
        if visible { hidden.remove(section) } else { hidden.insert(section) }
    }
    public mutating func setAllVisible(_ visible: Bool) {
        hidden = visible ? [] : Set(order)
    }
    /// Uses the same original-array destination indices as SwiftUI's onMove.
    public mutating func move(fromOffsets offsets: IndexSet, toOffset destination: Int) {
        guard !offsets.isEmpty, offsets.allSatisfy({ order.indices.contains($0) }),
              (0...order.count).contains(destination) else { return }
        let moving = offsets.map { order[$0] }
        var remaining = order.enumerated().filter { !offsets.contains($0.offset) }.map(\.element)
        let insertion = destination - offsets.filter { $0 < destination }.count
        remaining.insert(contentsOf: moving, at: insertion)
        order = remaining
    }
}

public enum SeriesDetailSizing {
    public static func posterWidth(availableWidth: Double, isTablet: Bool) -> Double {
        let preferred = isTablet ? 200.0 : 128.0
        guard availableWidth.isFinite, availableWidth > 0 else { return preferred }
        return min(preferred, max(80, availableWidth * 0.42), availableWidth)
    }
}
