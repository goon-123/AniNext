import SwiftUI
import AnimeCore

/// My Library's anime, from AniList.
struct LibraryView: View {
    @ObservedObject var page: LibraryPageState
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var navigation: AppNavigationStore
    @EnvironmentObject private var dubs: ExploreDubStore
    /// Only for pull to refresh. Following the manga stores here would work the page out again for every change in a source or a chapter.
    @Environment(\.companionSessionStores) private var stores
    @Environment(\.scenePhase) private var scenePhase
    private var layout = SeriesLayoutChoice(.libraryAnime)
    private var posters = PosterPreferences(.library)
    @AppStorage(AnimeLibrarySort.storageKey) private var sortValue = AnimeLibrarySort.airing.rawValue
    @AppStorage(AnimeLibrarySort.reversedKey) private var reversed = false
    @AppStorage(CoverDetails.key(.libraryAnime)) private var savedDetails = ""
    /// Dub dates by show, earliest first.
    @State private var dubEvents: [Int: [ReleaseEvent]] = [:]
    @State private var dubProgress: [Int: LibraryDubProgress] = [:]
    @State private var now = Date()
    private static let statuses: [LibraryStatus] = [.watching, .planning, .completed, .paused, .dropped, .rewatching]
    init(page: LibraryPageState) { self.page = page }

    @Environment(\.libraryStyle) private var style
    /// The iPhone's shelves hold every list.
    private var selected: LibraryStatus? { style == .shelves ? nil : page.anime }
    /// The Grid layout is always covers; the others can be a list.
    private var showsCovers: Bool { layout.isGrid || style == .grid }
    private var showsShelves: Bool { style == .shelves && page.query.isEmpty }
    private var syncKey: String {
        "\(store.isSignedIn)-\(store.viewer?.id ?? 0)-" + ids.value(for: store.entriesVersion) { "\(store.entries.map(\.mediaId).sorted())" }
    }
    @State private var ids = LastAnswer<Int, String>()
    private var firstLoad: Bool { store.loadingLibrary && store.entries.isEmpty }

    private func shown(_ all: [LibraryEntry]) -> [LibraryEntry] {
        let text = page.query.trimmingCharacters(in: .whitespacesAndNewlines)
        let entries = all.filter { entry in
            guard selected == nil || entry.status == selected, let anime = entry.media else { return false }
            return text.isEmpty || [anime.displayTitle, anime.title?.romaji ?? "", anime.title?.english ?? ""].contains { $0.localizedCaseInsensitiveContains(text) }
        }
        return (AnimeLibrarySort(rawValue: sortValue) ?? .airing).sorted(entries, reversed: reversed) { airing(for: $0, source: store.airingProgressSource)?.behindCount ?? 0 }
    }

    /// What the titles and the counts depend on.
    private struct Key: Equatable {
        /// "Behind first" also goes by the time and the dubs.
        struct Behind: Equatable { let source: AiringProgressSource, now: Date, dubs: [Int: LibraryDubProgress], events: [Int: [ReleaseEvent]] }
        let entries: Int, signedIn: Bool, adult: Bool, list: LibraryStatus?, query: String, sort: String, reversed: Bool, behind: Behind?
    }
    @State private var worked = LastAnswer<Key, LibraryTitles<LibraryEntry>>()
    private var titles: LibraryTitles<LibraryEntry> {
        let behind = sortValue == AnimeLibrarySort.behind.rawValue ? Key.Behind(source: store.airingProgressSource, now: now, dubs: dubProgress, events: dubEvents) : nil
        let key = Key(entries: store.entriesVersion, signedIn: store.isSignedIn, adult: store.includeAdult, list: selected, query: page.query, sort: sortValue, reversed: reversed, behind: behind)
        return worked.value(for: key) {
            let all = store.isSignedIn ? store.visibleEntries : []
            return LibraryTitles(shown: shown(all), choices: store.isSignedIn ? choices(all) : []) { $0.status?.rawValue ?? "" }
        }
    }

    var body: some View {
        let titles = titles, entries = titles.shown
        let covers = showsCovers && store.isSignedIn && store.libraryError == nil && (firstLoad || !entries.isEmpty)
        let lists = LibraryLists(choices: titles.choices, chosen: selected?.rawValue ?? "all",
                                 choose: { page.anime = LibraryStatus(rawValue: $0) }, searchIdentifier: "library-search")
        LibraryPage(page: page, collection: .libraryAnime, startsWithCovers: covers, identifier: "library-scroll", list: selected?.rawValue ?? "all", lists: lists,
                    loading: store.isSignedIn && store.loadingLibrary && !firstLoad, refresh: pull) { viewport in
            if store.isSignedIn { content(titles, lists: lists, viewport: viewport) }
            else { LibraryGuestView(showSettings: Binding(get: { false }, set: { if $0 { page.request = .settings } })).padding(.top, 56) }
        } bar: {
            LibraryBar(page: page, lists: lists) { LibraryUndoMessage() }
        }
        .environment(\.showsListStatus, selected == nil && !showsShelves)
        .onChange(of: page.request, initial: true) { _, request in
            guard request == .sync else { return }
            page.request = nil
            Task { await refreshLibrary() }
        }
        .task(id: syncKey) { await loadDubs() }
        .task(id: dubs.revision) { applyDubs() }
        .task(id: "\(store.isSignedIn)-\(scenePhase)") {
            guard scenePhase == .active else { return }
            while !Task.isCancelled {
                now = Date()
                await store.refreshLibraryIfNeeded(now: now)
                do { try await Task.sleep(for: .seconds(60)) } catch { return }
            }
        }
    }
    private func choices(_ all: [LibraryEntry]) -> [LibraryBarChoice] {
        let counts = Dictionary(grouping: all, by: \.status).mapValues(\.count)
        return Self.statuses.map { LibraryBarChoice(id: $0.rawValue, title: $0.label, count: counts[$0] ?? 0, identifier: "library-status-" + $0.rawValue) }
            + [LibraryBarChoice(id: "all", title: "Everything", count: all.count, identifier: "library-status-all")]
    }

    @ViewBuilder private func content(_ titles: LibraryTitles<LibraryEntry>, lists: LibraryLists, viewport: SpotlightViewport) -> some View {
        let entries = titles.shown, details = CoverDetails(.libraryAnime, saved: savedDetails)
        if let error = store.libraryError {
            LibraryColumn { NoticeView(message: error) { Task { await store.reloadLibrary() } } }.padding(.vertical, 14)
        }
        if firstLoad && showsCovers { CoverWallPlaceholder(collection: .libraryAnime, viewport: viewport) }
        else if firstLoad { ProgressView("Syncing AniList…").frame(maxWidth: .infinity).padding(.vertical, 60) }
        else if entries.isEmpty { if store.libraryError == nil { empty } }
        else {
            if showsShelves {
                LibraryShelves(shelves: lists.shelves(first: page.anime?.rawValue ?? "all") { $0 == "all" ? entries : titles.groups[$0] ?? [] }, section: .anime,
                               everything: page.anime == nil ? nil : lists.choices.last) { entry, place in cover(entry, place: place, details: details) }
            } else if showsCovers {
                CoverWall(entries, collection: .libraryAnime, width: viewport.width, underHeader: store.libraryError == nil, identifier: "library-grid",
                          ahead: CoversToCome { .address($0.media?.coverURL) }) { entry, place in cover(entry, place: place, details: details) }
            } else { rows(entries, width: min(viewport.width, 1040) - Spotlight.margin * 2) }
            LibraryFootnotes {
                if let notice = dubs.notice { Text(notice) }
                if let date = store.savedAt { Text("Last synced \(date.formatted(.relative(presentation: .named)))").accessibilityIdentifier("library-last-synced") }
            }
        }
    }
    @ViewBuilder private func cover(_ entry: LibraryEntry, place: CoverWallPlace, details: CoverDetails) -> some View {
        if let anime = entry.media {
            LibraryAnimeCover(entry: entry, anime: anime, dub: dubProgress[anime.id], airing: airing(for: entry, source: .broadcast), now: now, place: place, details: details)
        }
    }
    private func rows(_ entries: [LibraryEntry], width: CGFloat) -> some View {
        LibraryColumn {
            if posters.listPosterWidth(in: width) < posters.listWidth - 1 {
                Text("Covers fit this pane at \(Int(posters.listPosterWidth(in: width))) pt. Your saved width is \(Int(posters.listWidth)) pt.")
                    .font(.caption2).foregroundStyle(.secondary).accessibilityIdentifier("library-list-size-constrained")
            }
            SeriesList(items: entries, identifier: "library-list") { entry in
                if let anime = entry.media {
                    LibraryAnimeRow(entry: entry, anime: anime, dub: dubProgress[anime.id], posterWidth: posters.listPosterWidth(in: width))
                }
            }
        }.padding(.top, 14)
    }
    @ViewBuilder private var empty: some View {
        if page.query.isEmpty {
            LibraryEmpty(title: "Your \(selected?.label.lowercased() ?? "anime") list is empty", symbol: "books.vertical", detail: "Add a title from Explore.") {
                Button("Explore anime") { UserDefaults.standard.set("anime", forKey: "app.mediaSection"); navigation.open(.explore) }.buttonStyle(.bordered)
            }
        } else {
            LibraryEmpty(title: "No matching anime", symbol: "magnifyingglass", detail: "Try another title or list.") {
                if selected != nil { LibraryLookWider(title: "Look in Everything") { page.anime = nil } }
            }
        }
    }

    // MARK: Progress and dubs

    /// Covers and rows compare with the original broadcast; "Behind first" with what Settings says.
    private func airing(for entry: LibraryEntry, source: AiringProgressSource) -> LibraryAiringProgress? {
        guard let anime = entry.media else { return nil }
        return LibraryAiringProgress(anime: anime, watched: entry.progressValue, source: source,
                                    dub: dubProgress[anime.id], nextDub: nextDub(for: anime.id), now: now)
    }
    private func nextDub(for id: Int) -> ReleaseEvent? {
        dubEvents[id]?.first { ($0.date ?? .distantPast) > now }
    }
    /// There is nothing to pull for before AniList is connected.
    private var pull: (@MainActor () async -> Void)? {
        guard store.isSignedIn else { return nil }
        return { await refreshLibrary() }
    }
    /// Pull to refresh: the AniList list reloads in place, then dubs, then the
    /// shown covers are checked.
    private func refreshLibrary() async {
        let before = store.entries
        await store.reloadLibrary(silent: true)
        await loadDubs(refresh: true)
        guard !Task.isCancelled, let stores else { return }
        LibraryRefreshCenter.shared.check(sources: [], covers: titles.shown.compactMap { $0.media?.coverURL },
            listSummary: LibraryRefreshCenter.newEpisodes(before: before, after: store.entries),
            listFailed: store.libraryError != nil, extensions: stores.extensions, reading: stores.reading)
    }
    private func loadDubs(refresh: Bool = false) async {
        let key = syncKey
        guard !store.entries.isEmpty else { applyDubs(); return }
        await dubs.load(using: store.dubs, refresh: refresh)
        guard !Task.isCancelled, key == syncKey else { return }
        applyDubs()
    }
    private func applyDubs() {
        let known = Dictionary(store.entries.compactMap { $0.media.map { ($0.id, $0) } }, uniquingKeysWith: { first, _ in first })
        dubEvents = Dictionary(grouping: dubs.snapshot?.events(knownMedia: known).filter { known[$0.anime.id] != nil } ?? [], by: \.anime.id)
        dubProgress = known.compactMapValues { dubs.progress(for: $0) }
    }
}
