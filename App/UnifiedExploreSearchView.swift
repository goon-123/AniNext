import SwiftUI
import AnimeCore

/// What is asked. What the results are narrowed to isn't part of it, so
/// going from All to Manga and back keeps what was found.
private struct UnifiedSearchKey: Hashable {
    let text: String
    let adult: Bool
    let contentFilter: MangaBakaContentFilter
    /// The filters, and the format when only novels are looked for.
    let books: MangaBakaQuery
}

private struct UnifiedSearchTask: Hashable { let key: UnifiedSearchKey; let scope: StorySearchScope }

@MainActor
private final class UnifiedExploreSearchModel: ObservableObject {
    enum Provider: String, CaseIterable { case anime, reading }
    @Published var anime: [Anime] = []
    @Published var reading: [MangaBakaSeries] = []
    @Published var loading = Set<Provider>()
    @Published var errors: [Provider: String] = [:]
    @Published var more = Set<Provider>()
    private var pages: [Provider: Int] = [:]
    func page(_ provider: Provider) -> Int { pages[provider] ?? 0 }
    private var key: UnifiedSearchKey?
    private var generation = UUID()
    /// False when it is the search that is already on the page.
    @discardableResult func prepare(_ key: UnifiedSearchKey) -> Bool {
        // Whatever is still on its way belongs to the task before this one.
        generation = UUID(); loading = []
        guard self.key != key else { return false }
        self.key = key
        anime = []; reading = []; pages = [:]; more = []; errors = [:]
        return true
    }
    func load(_ provider: Provider, key: UnifiedSearchKey, api: AniListClient, books: MangaBakaClient, next: Bool = false, refresh: Bool = false) async {
        guard self.key == key, !Task.isCancelled, !loading.contains(provider),
              !next || more.contains(provider), next || refresh || pages[provider] == nil else { return }
        let attempt = generation, page = next ? (pages[provider] ?? 0) + 1 : 1
        loading.insert(provider); errors[provider] = nil
        defer { if generation == attempt { loading.remove(provider) } }
        do {
            let hasMore: Bool
            switch provider {
            case .anime:
                let response = try await api.search(key.text, page: page, includeAdult: key.adult, refresh: refresh)
                try Task.checkCancellation(); guard attempt == generation else { return }
                var known = Set(next ? anime.map(\.id) : [])
                let values = (response.media ?? []).filter { known.insert($0.id).inserted }
                hasMore = response.pageInfo?.hasNextPage == true
                guard !next || !values.isEmpty || !hasMore else { throw ServiceError.message(L("No new anime on this page. Retry or change your search.")) }
                anime = next ? anime + values : values
            case .reading:
                let response = try await books.browse(key.books, page: page, limit: 24, contentFilter: key.contentFilter, refresh: refresh)
                try Task.checkCancellation(); guard attempt == generation else { return }
                var known = Set(next ? reading.map(\.id) : [])
                let values = response.items.filter { known.insert($0.id).inserted }
                hasMore = response.hasNext
                guard !next || !values.isEmpty || !hasMore else { throw ServiceError.message(L("No new books on this page. Retry or change your search.")) }
                reading = next ? reading + values : values
            }
            pages[provider] = page
            if hasMore { more.insert(provider) } else { more.remove(provider) }
        } catch is CancellationError {} catch {
            if attempt == generation && !Task.isCancelled { errors[provider] = error.localizedDescription }
        }
    }
}

/// Search on iPhone and iPad. The page's title is where it looks: manga and
/// novels with the installed sources, or everything. One row under the field
/// narrows it down. Anime has a page of its own, `DiscoveryBrowseView`.
struct UnifiedExploreSearchView: View {
    @EnvironmentObject private var anime: AppStore
    @EnvironmentObject private var reading: MangaBakaStore
    @Environment(\.stackNavigator) private var navigator
    @StateObject private var model = UnifiedExploreSearchModel()
    @State private var text: String
    @State private var place: StorySearchScope
    @State private var part: StorySearchScope
    /// Genres, tags, format and status. Its text stays empty: the field has it.
    @State private var filters = MangaBakaQuery()
    @State private var showFilters = false
    @State private var managing = false
    @State private var focusedOnce: Bool
    @State private var sourceRefresh = 0
    @State private var modelKey: UnifiedSearchKey?
    @FocusState private var searching: Bool
    @AppStorage(RecentSearches.storageKey) private var recentSearches = ""
    @AppStorage(MangaBulkSearch.pinnedOnlyKey) private var pinnedOnly = false
    @AppStorage("search.everything.sources.v1") private var everythingHasSources = false

    init(initialScope: StorySearchScope = .catalogs, initialText: String = "") {
        let place = initialScope.place == .reading ? StorySearchScope.reading : .catalogs
        _place = State(initialValue: place)
        _part = State(initialValue: place.parts.contains(initialScope) ? initialScope : place)
        _text = State(initialValue: initialText)
        // Results that are already there matter more than the keyboard.
        _focusedOnce = State(initialValue: !initialText.isEmpty)
    }
    private var scope: StorySearchScope { part == .catalogs && everythingHasSources ? .all : part }
    private var words: String { String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(300)) }
    /// Filters are MangaBaka's, so only the search for manga and novels has them.
    private var filterable: Bool { place == .reading && part != .sources }
    private var filterCount: Int { filterable ? filters.filterCount : 0 }
    private var key: UnifiedSearchKey {
        var books = filterable ? filters : MangaBakaQuery()
        books.text = words
        if part == .novels { books.format = .novel }
        return .init(text: words, adult: anime.includeAdult, contentFilter: anime.mangaBakaContent, books: books)
    }
    private var results: [ExploreStory] {
        ExploreStory.mix(anime: scope.needsAnime ? model.anime : [], reading: scope.needsReading ? model.reading : [],
                         includeAdult: anime.includeAdult, contentFilter: anime.mangaBakaContent).filter(scope.includes)
    }
    private var recent: RecentSearches { RecentSearches(saved: recentSearches) }
    private var prompt: String { place == .reading ? L("Search manga & novels") : L("Search anime, manga & novels") }
    private var hint: String {
        switch scope {
        case .sources: return L("Looks in all your sources at once.")
        case .reading: return L("Looks in MangaBaka and your sources at once.")
        case .manga, .novels: return L("Looks in MangaBaka.")
        case .anime: return L("Looks in AniList.")
        case .all: return L("Looks in AniList, MangaBaka and your sources at once.")
        case .catalogs: return L("Looks in AniList and MangaBaka at once.")
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                if filterCount > 0 { CatalogFilterChips(items: chips) }
                if words.isEmpty && filterCount == 0 { start } else { found }
            }.padding(.horizontal, Spotlight.margin).padding(.top, 12).padding(.bottom, 24).frame(maxWidth: 1180).frame(maxWidth: .infinity)
        }.accessibilityIdentifier("unified-search")
            .scrollDismissesKeyboard(.immediately)
            .safeAreaInset(edge: .top, spacing: 0) { controls }
            .background(Theme.background).navigationTitle("Search").navigationBarTitleDisplayMode(.inline)
            .toolbar(.visible, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .principal) { PhoneSearchPlaceMenu(place: place, open: move) }
                ToolbarItem(placement: .topBarTrailing) { options }
            }
            .sheet(isPresented: $showFilters) { MangaBakaFilterSheet(query: $filters) }
            .sheet(isPresented: $managing) { MangaExtensionSheet() }
            .onChange(of: part) { _, _ in fitFormat(changedPart: true) }
            .onChange(of: filters.format) { _, _ in fitFormat(changedPart: false) }
            .onDisappear { if !results.isEmpty { remember() } }
            .task {
                guard !focusedOnce else { return }
                // Wait for the push to end, or the keyboard cuts it short.
                do { try await Task.sleep(for: .milliseconds(350)) } catch { return }
                focusedOnce = true
                searching = true
            }
            .task(id: UnifiedSearchTask(key: key, scope: scope)) {
                let requested = key
                if model.prepare(requested) { modelKey = nil }
                guard !activeProviders.isEmpty else { return }
                if modelKey == nil {
                    do { try await Task.sleep(for: .milliseconds(350)); try Task.checkCancellation() } catch { return }
                    modelKey = requested
                }
                async let shows: Void = load(.anime)
                async let written: Void = load(.reading)
                _ = await (shows, written)
            }
            .refreshable {
                guard !words.isEmpty || filterCount > 0 else { return }
                sourceRefresh += 1
                async let shows: Void = load(.anime, refresh: true)
                async let written: Void = load(.reading, refresh: true)
                _ = await (shows, written)
            }
    }

    // MARK: The field and what is under it

    private var controls: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                CatalogSearchField(text: $text, prompt: prompt, identifier: "story-search-field", clear: L("Clear search"), searching: $searching, submit: remember)
                if filterable {
                    CatalogFilterButton(count: filterCount, identifier: "story-search-filters") { searching = false; showFilters = true }
                }
            }
            Picker("Show", selection: $part) {
                ForEach(place.parts) { Text($0.partTitle).tag($0) }
            }.pickerStyle(.segmented).frame(maxWidth: 560).accessibilityIdentifier("search-parts")
        }.padding(.horizontal, Spotlight.margin).padding(.top, 4).padding(.bottom, 10).frame(maxWidth: 1180).frame(maxWidth: .infinity)
            .background { Theme.background.ignoresSafeArea(edges: [.top, .horizontal]) }
    }
    private var options: some View {
        Menu {
            Toggle("Only pinned sources", systemImage: "pin", isOn: $pinnedOnly).accessibilityIdentifier("manga-search-pinned-only")
            if place == .catalogs {
                Toggle("Include sources in All", systemImage: "square.stack.3d.up", isOn: $everythingHasSources).accessibilityIdentifier("search-include-sources")
            }
            Button("Manage sources", systemImage: "puzzlepiece.extension") { managing = true }
        } label: { Image(systemName: "ellipsis").frame(minWidth: 44, minHeight: 44).contentShape(Rectangle()) }
            .accessibilityLabel("Search options").accessibilityIdentifier("search-options")
    }
    private func move(to value: StorySearchScope) {
        // Anime's search has filters and lists of its own, so it is a page of its own.
        guard value != .anime else {
            navigator?.open(DiscoveryRoute(category: .trending, titleOverride: DiscoveryRoute.search.titleOverride, initialQuery: words))
            return
        }
        place = value
        if !value.parts.contains(part) || part.place == part { part = value }
    }
    /// The format picked in Filters and the row under the field never contradict each other.
    private func fitFormat(changedPart: Bool) {
        guard place == .reading, let format = filters.format, part == .manga || part == .novels else { return }
        guard (format == .novel) != (part == .novels) else { return }
        if changedPart { filters.format = nil } else { part = format == .novel ? .novels : .manga }
    }
    private var chips: [CatalogFilterChips.Item] {
        func chip(_ id: String, _ title: String, _ remove: @escaping () -> Void) -> CatalogFilterChips.Item { .init(id: "story-filter-active-" + id, title: title, remove: remove) }
        var items: [CatalogFilterChips.Item] = []
        if let format = filters.format { items.append(chip("format", format.label) { filters.format = nil }) }
        if let status = filters.status { items.append(chip("status", PublicationStatus(name: status).label) { filters.status = nil }) }
        items += filters.genres.map { genre in chip("genre-" + genre.value, genre.shown) { filters.genres.removeAll { $0.value == genre.value } } }
        items += filters.tags.map { tag in chip("tag-" + tag.name, tag.label) { filters.tags.removeAll { $0 == tag } } }
        items += filters.excludedTags.map { tag in chip("without-" + tag.name, L("No \(tag.label)")) { filters.excludedTags.removeAll { $0 == tag } } }
        return items
    }

    // MARK: Before anything is typed

    @ViewBuilder private var start: some View {
        let items = recent.items
        if items.isEmpty {
            ContentUnavailableView(prompt, systemImage: "magnifyingglass", description: Text(hint)).padding(.top, 24)
        } else {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text("Recent").font(.headline).accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 8)
                    Button { recentSearches = "" } label: { SpotlightLink(title: L("Clear")) }.buttonStyle(.plain)
                        .accessibilityLabel("Clear recent searches").accessibilityIdentifier("search-recent-clear")
                }
                ForEach(items, id: \.self) { item in
                    Button { searching = false; text = item } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "clock.arrow.circlepath").foregroundStyle(.secondary).accessibilityHidden(true)
                            Text(item).lineLimit(1)
                            Spacer(minLength: 0)
                        }.frame(minHeight: 48).contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityIdentifier("search-recent-" + item)
                        .contextMenu {
                            Button("Remove", systemImage: "trash", role: .destructive) { var value = recent; value.remove(item); recentSearches = value.saved }
                        }
                    if item != items.last { Rectangle().fill(Spotlight.line).frame(height: 0.5) }
                }
            }
        }
    }
    private func remember() {
        var value = recent
        value.add(words)
        if value != recent { recentSearches = value.saved }
    }

    // MARK: Results

    @ViewBuilder private var found: some View {
        let results = self.results
        let hasSources = scope.needsInstalledSources && !words.isEmpty
        if hasSources {
            InstalledMangaSearchView(query: words, compact: scope != .sources, plain: true, refresh: sourceRefresh) { part = .sources }
        }
        if scope == .sources {
            if words.isEmpty { ContentUnavailableView("Search your sources", systemImage: "magnifyingglass", description: Text(hint)).padding(.top, 24) }
        } else {
            VStack(alignment: .leading, spacing: 14) {
                SeriesControlsRow(.search, identifier: "unified-search-layout", columnsIdentifier: "unified-search-columns") {
                    VStack(alignment: .leading, spacing: 2) {
                        if hasSources { Text(scope == .all ? "AniList & MangaBaka" : "MangaBaka").font(.headline).accessibilityAddTraits(.isHeader) }
                        Text(count(results)).font(.subheadline).foregroundStyle(.secondary).monospacedDigit().accessibilityIdentifier("unified-search-counts")
                    }
                }
                ForEach(activeProviders, id: \.self) { provider in
                    if let error = model.errors[provider] {
                        NoticeView(message: (provider == .anime ? L("Anime: ") : L("Manga & novels: ")) + error) {
                            Task { await load(provider, next: model.more.contains(provider), refresh: true) }
                        }.accessibilityIdentifier("unified-search-error-" + provider.rawValue)
                    }
                }
                ExploreStoryGrid(items: results)
                if !model.loading.isEmpty { ProgressView().accessibilityLabel("Searching").frame(maxWidth: .infinity).padding() }
                if results.isEmpty && model.loading.isEmpty && model.errors.isEmpty && key == modelKey {
                    if hasSources { Text("No matches here.").font(.subheadline).foregroundStyle(.secondary) }
                    else if words.isEmpty { ContentUnavailableView("No titles match", systemImage: "magnifyingglass", description: Text("Take out a filter to see more.")) }
                    else { ContentUnavailableView.search(text: words) }
                }
            }
            ForEach(activeProviders, id: \.self) { provider in
                AutomaticPageFooter(cursor: model.page(provider),
                    ready: key == modelKey && model.more.contains(provider) && !model.loading.contains(provider) && model.errors[provider] == nil) {
                    await load(provider, next: true)
                }.id(UnifiedSearchTask(key: key, scope: scope)).id(sourceRefresh)
            }
            if scope.needsReading && !model.reading.isEmpty { MangaBakaAttribution() }
        }
    }
    private func count(_ results: [ExploreStory]) -> String {
        if results.isEmpty { return model.loading.isEmpty && key == modelKey ? L("No titles") : L("Searching…") }
        let shows = results.filter { if case .anime = $0 { return true }; return false }.count, books = results.count - shows
        var parts: [String] = []
        if shows > 0 { parts.append(L("\(shows) anime")) }
        if books > 0 { parts.append(scope == .manga ? L("\(books) manga") : scope == .novels ? L(books, "1 novel", "\(books) novels") : L("\(books) manga & novels")) }
        return parts.joined(separator: " · ")
    }
    private var activeProviders: [UnifiedExploreSearchModel.Provider] {
        UnifiedExploreSearchModel.Provider.allCases.filter {
            $0 == .anime ? scope.needsAnime && !words.isEmpty : scope.needsReading && (!words.isEmpty || filterCount > 0)
        }
    }
    private func load(_ provider: UnifiedExploreSearchModel.Provider, next: Bool = false, refresh: Bool = false) async {
        guard activeProviders.contains(provider) else { return }
        await model.load(provider, key: key, api: anime.aniList, books: reading.api, next: next, refresh: refresh)
    }
}
