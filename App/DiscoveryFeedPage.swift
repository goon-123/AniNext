import SwiftUI
import AnimeCore

/// Which of a feed's series are shown. Held by the page as an object: each
/// series is judged once, also in a feed that has grown to a thousand of them.
@MainActor final class DiscoveryFeedShown {
    private struct Rules: Equatable {
        let feed: DiscoveryFeedQuery, excludes: Bool, filter: MangaBakaContentFilter, library: DiscoveryLibrary
    }
    private var rules: Rules?
    private var feed: DiscoveryFeed?
    private var verdicts: [Int: Bool] = [:]

    /// The series as they came, so a card keeps its cover when the full record
    /// comes in. The full record only decides whether one is shown.
    func visible(_ series: [MangaBakaSeries], feed: DiscoveryFeed, filter: MangaBakaContentFilter, library: DiscoveryLibrary) -> [MangaBakaSeries] {
        let now = Rules(feed: feed.query, excludes: feed.excludeLibrary, filter: filter, library: library)
        if rules != now { rules = now; verdicts = [:] }
        self.feed = feed
        var seen = Set<Int>()
        return series.filter { item in
            guard seen.insert(item.id).inserted else { return false }
            if let verdict = verdicts[item.id] { return verdict }
            let verdict = judge(MangaBakaCatalogDetails.shared.complete(item))
            verdicts[item.id] = verdict
            return verdict
        }
    }
    /// Full records came in. True when one of them shows or hides a series.
    func changed(by ids: Set<Int>) -> Bool {
        var changed = false
        for id in ids {
            guard let known = verdicts[id], let full = MangaBakaCatalogDetails.shared.records[id] else { continue }
            let verdict = judge(full)
            if verdict != known { verdicts[id] = verdict; changed = true }
        }
        return changed
    }
    private func judge(_ series: MangaBakaSeries) -> Bool {
        guard let rules, let feed else { return true }
        return DiscoveryFeedResults.shows(series, feed: feed, contentFilter: rules.filter, library: rules.library)
    }
}

/// The library a feed page leaves out. While the list is still coming in from
/// MangaBaka, page by page, the page keeps to what it started with: series used
/// to drop out of it a few at a time, and the rest moved up.
@MainActor final class DiscoveryFeedLibraryHold {
    private var kept: DiscoveryLibrary?
    func value(settled: Bool, _ make: () -> DiscoveryLibrary) -> DiscoveryLibrary {
        if !settled, let kept { return kept }
        let value = make()
        if kept != value { kept = value }
        return value
    }
}

/// A card's place in a grid that is still loading: the size of a real one.
struct SeriesCardSkeleton: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SeriesCardCover { CoverPlaceholder(symbol: nil) }
            SeriesCardInfo(title: " ") { detail in
                Text(" ").font(.caption)
                if detail.detailLines > 1 { Text(" ").font(.caption) }
            }
            SeriesCardChips { Color.clear }
        }.seriesCardChrome().accessibilityHidden(true)
    }
}

/// Room for a grid or a list that is still loading, so nothing moves when it is there.
struct DiscoveryFeedSkeleton: View {
    private struct Place: Identifiable { let id: Int }
    /// Whole rows with two, three, four or six across.
    private static let places = (0..<12).map(Place.init)
    let list: Bool
    let posterWidth: CGFloat
    var body: some View {
        Group {
            if list {
                SeriesList(items: Array(Self.places.prefix(6)), identifier: "discovery-feed-loading") { _ in
                    SeriesListRow(posterWidth: posterWidth) {
                        SeriesRowContent(title: " ", posterWidth: posterWidth) { CoverPlaceholder(symbol: nil) } details: { Text(" ") }
                    } footer: { Color.clear }
                }
            } else {
                SeriesGrid(Self.places, collection: .feeds, identifier: "discovery-feed-loading") { _ in SeriesCardSkeleton() }
            }
        }.allowsHitTesting(false).accessibilityElement(children: .ignore).accessibilityLabel("Loading")
    }
}

/// Where a cover will be: plain, so a page of them doesn't flash as the pictures
/// come in. A book appears when there is no picture, or when it takes long.
struct CoverPlaceholder: View {
    let symbol: String?
    /// There is a picture on its way.
    var waits = true
    @State private var late = false
    var body: some View {
        ZStack {
            Color.primary.opacity(0.06)
            if let symbol, late || !waits {
                Image(systemName: symbol).font(.largeTitle).foregroundStyle(.primary.opacity(0.22)).transition(.opacity)
            }
        }.task {
            guard waits, symbol != nil else { return }
            try? await Task.sleep(for: .seconds(1.5))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.3)) { late = true }
        }
    }
}
