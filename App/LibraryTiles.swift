import SwiftUI
import AnimeCore

// What each kind of title looks like on My Library's wall.

/// An anime: what is behind, the next episode, or how far along it is.
struct LibraryAnimeCover: View {
    let entry: LibraryEntry
    let anime: Anime
    var dub: LibraryDubProgress? = nil
    let airing: LibraryAiringProgress?
    let now: Date
    let place: CoverWallPlace
    let details: CoverDetails
    /// Shows and books share the wall.
    var saysKind = false
    @Environment(\.showsListStatus) private var showsStatus
    var body: some View {
        AnimeLink(id: anime.id) {
            CoverWallTile(text: text, place: place, details: details) { CoverWallCover(artwork: .anime(anime), place: place) }
        }.buttonStyle(.plain).accessibilityIdentifier("library-entry-\(anime.id)")
            .modifier(LibraryEntryActions(entry: entry, anime: anime))
    }
    private var text: CoverTileText {
        CoverTileText(title: anime.displayTitle, caption: .anime(anime, entry: entry, airing: airing, now: now), kind: saysKind ? "Anime" : nil,
                      status: showsStatus ? entry.status.map { CoverTileStatus(TrackingStatusTone($0), title: $0.label) } : nil,
                      note: details.shows(.genres) ? (anime.genres ?? []).prefix(2).joined(separator: ", ") : nil,
                      airing: anime.isCurrentlyAiring, dub: (place.look == .card || details.shows(.dub)) && dub?.hasAvailableDub == true, score: anime.averageScore.map { Double($0) / 10 })
    }
}

/// A manga or novel from MangaBaka: new chapters, or the place reached.
struct LibraryReadingCover: View {
    /// Handed over, not watched: it changes for reasons that aren't about this title.
    let account: MangaBakaStore
    /// Joined with a source it is read from.
    let linked: Bool
    @StateObject private var catalog = MangaBakaCardDetails()
    let entry: MangaBakaLibraryEntry
    let series: MangaBakaSeries
    let place: CoverWallPlace
    let details: CoverDetails
    /// Shows and books share the wall.
    var saysKind = false
    let identifier: String
    @Environment(\.showsListStatus) private var showsStatus
    var body: some View {
        let full = catalog.complete(series)
        NavigationLink(value: MangaBakaSeriesRoute(series: series)) {
            CoverWallTile(text: text(full), place: place, details: details) { CoverWallCover(artwork: .series(series), place: place) }
        }.buttonStyle(.plain).accessibilityIdentifier(identifier)
            .contextMenu { MangaLibrarySourceMenu(series: series) }
            .onAppear { account.needDetails(series) }
    }
    private func text(_ full: MangaBakaSeries) -> CoverTileText {
        // "Manga" goes without saying where everything is read.
        let format = series.formatLabel, special = format == "Manga" ? nil : format
        return CoverTileText(title: series.displayTitle, caption: .reading(entry, series: full), kind: saysKind ? format : special,
                             status: showsStatus ? CoverTileStatus(TrackingStatusTone(reading: entry.state), title: MangaBakaReadingStatus(rawValue: entry.state)?.label ?? entry.state.capitalized, reading: true) : nil,
                             badges: !saysKind && details.shows(.kind) && !place.isLead ? [special].compactMap { $0 } : [], linked: linked,
                             score: full.rating.map { $0 / 10 })
    }
}

/// A series saved on this device: what is unread, or the last chapter read.
struct SavedSeriesTile: View {
    let record: MangaReadingRecord
    let tracking: SeriesTracking
    let sources: Int
    let place: CoverWallPlace
    let details: CoverDetails
    let selecting: Bool
    let selected: Bool
    @Environment(\.libraryGridLook) private var gridLook
    var body: some View {
        CoverWallTile(text: text, place: place, details: details) { CoverWallCover(artwork: .source(record.title), place: place) } corner: {
            if selecting { SelectionMark(selected: selected, compact: place.width < 110) }
            else if place.look != .card || gridLook.marks { SeriesBadge(sources: sources, tracking: tracking.state, syncFailed: tracking.syncFailed, height: place.markHeight) }
        }
        .overlay {
            if selecting {
                let shape = RoundedRectangle(cornerRadius: place.radius, style: .continuous)
                ZStack {
                    if !selected { shape.fill(.black.opacity(0.28)) }
                    if selected { shape.strokeBorder(Theme.accent, lineWidth: 4) }
                }.frame(height: place.height).frame(maxHeight: .infinity, alignment: .top).allowsHitTesting(false)
            }
        }
        .animation(.easeOut(duration: 0.16), value: selected).animation(.easeOut(duration: 0.16), value: selecting)
        .accessibilityElement(children: .ignore).accessibilityLabel(SavedSeriesText.accessibility(record, sources: sources, tracking: tracking))
        .accessibilityAddTraits(selecting && selected ? .isSelected : [])
    }
    private var text: CoverTileText {
        CoverTileText(title: record.title.manga.title, caption: .saved(record),
                      note: details.shows(.source) ? record.title.source.name + (sources > 1 ? " +\(sources - 1)" : "") : nil)
    }
}

/// A change to an anime that can still be undone, just above the bar.
struct LibraryUndoMessage: View {
    @EnvironmentObject private var store: AppStore
    var body: some View {
        if let anime = store.lastTrackedAnime, store.isVisible(anime), store.canUndo(anime.id) {
            VStack(alignment: .leading, spacing: 6) {
                Text(anime.displayTitle).font(.caption.bold()).lineLimit(1)
                TrackingFeedback(anime: anime)
            }.padding(13).background(Theme.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous)).padding(.horizontal, 16)
                .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }
}

/// "Look in Everything", where a search found nothing in one list.
struct LibraryLookWider: View {
    let title: String
    let action: () -> Void
    var body: some View { Button(title, action: action).buttonStyle(.bordered).accessibilityIdentifier("library-search-everything") }
}
