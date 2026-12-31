import SwiftUI
import AnimeCore

/// What Local holds, and where each series stands with MangaBaka. The page and
/// its controls count by the same rules.
@MainActor struct SavedLibrary {
    /// A series saved from several linked sources is one entry.
    let entries: [MangaLibraryEntry]
    /// Saved source ID → its MangaBaka link for the connected account.
    private let links: [String: MangaSourceLink]
    private let standing: [String: SeriesTracking]
    private let notInList: Int
    init(reading: MangaReadingStore, account: MangaBakaStore, links store: MangaSourceLinkStore, showMature: Bool) {
        let entries = reading.libraryEntries(showMature: showMature), byTitle = store.linksByTitle
        self.entries = entries
        if account.connected, let id = account.profile?.id {
            links = Dictionary(store.state.links.values.filter { $0.library.accountID == id }.map { ($0.title.id, $0) },
                               uniquingKeysWith: { $0.updatedAt > $1.updatedAt ? $0 : $1 })
        } else { links = [:] }
        standing = byTitle.isEmpty ? [:] : Dictionary(entries.map { ($0.id, account.tracking(memberIDs: $0.memberIDs, byTitle: byTitle)) },
                                                      uniquingKeysWith: { first, _ in first })
        notInList = standing.values.reduce(0) { $0 + ($1.state == .notInList ? 1 : 0) }
    }
    /// The MangaBaka link of any of the series' sources, the open source's first.
    func link(_ entry: MangaLibraryEntry) -> MangaSourceLink? { entry.memberIDs.lazy.compactMap { links[$0] }.first }
    func tracking(_ entry: MangaLibraryEntry) -> SeriesTracking { standing[entry.id] ?? .local }
    func includes(_ entry: MangaLibraryEntry, _ filter: SavedSeriesFilter) -> Bool {
        switch filter {
        case .all, .duplicates: return true
        case .several: return entry.hasSeveralSources
        case .linked: return link(entry) != nil
        case .tracked: return tracking(entry).state.isTracked
        case .notInList: return tracking(entry).state == .notInList
        case .unlinked: return link(entry) == nil
        }
    }
    func count(_ filter: SavedSeriesFilter) -> Int {
        filter == .all ? entries.count : filter == .notInList ? notInList : entries.reduce(0) { $0 + (includes($1, filter) ? 1 : 0) }
    }
}

extension SavedSeriesFilter {
    var symbol: String {
        switch self {
        case .all: return "square.grid.2x2"
        case .several: return "square.stack"
        case .linked: return "link"
        case .tracked: return "checklist"
        case .notInList: return "link.circle"
        case .unlinked: return "link.badge.plus"
        case .duplicates: return "square.on.square"
        }
    }
}

/// My Library's Local part: the last chapters read on top, then what is saved
/// on this device, in the person's own categories.
struct SavedSeriesLibraryView: View {
    @ObservedObject var page: LibraryPageState
    @EnvironmentObject private var reading: MangaReadingStore
    @EnvironmentObject private var account: MangaBakaStore
    @EnvironmentObject private var links: MangaSourceLinkStore
    @EnvironmentObject private var catalog: SavedCatalog
    @EnvironmentObject private var categories: SavedCategoryStore
    @EnvironmentObject private var contentPreferences: AppStore
    @EnvironmentObject private var extensions: MangaExtensionStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.stackNavigator) private var navigator

    @AppStorage(SavedSeriesFilter.storageKey) private var filter = SavedSeriesFilter.all
    @AppStorage(SavedSeriesOrder.storageKey) private var order = SavedSeriesOrder.recent
    @AppStorage(SavedSeriesOrder.reversedKey) private var reversed = false
    @AppStorage("savedSeries.category") private var storedCategory = ""
    @Environment(\.libraryStyle) private var style
    /// On iPhone each list has a page of its own, and the first page holds them all.
    private var categoryID: String {
        get { switch style { case .wall: return storedCategory; case .shelves: return ""; case .list, .grid: return page.saved } }
        nonmutating set { if style == .wall { storedCategory = newValue } else { page.saved = newValue } }
    }
    /// The Grid layout is always covers; the others can be a list.
    private var showsCovers: Bool { layout.isGrid || style == .grid }
    private var showsShelves: Bool { style == .shelves && query.isEmpty && filter == .all && !selecting }
    /// The list of what is in none of the person's categories.
    private static let uncategorized = "none"
    /// Whether a search or filter looks through everything saved. Nil until a list is tapped or "Look in all series" is.
    @State private var wide: Bool?
    private var looksEverywhere: Bool { (!query.isEmpty || filter != .all) && (wide ?? (style != .list)) }
    @AppStorage(CoverDetails.key(.saved)) private var savedDetails = ""
    private var layout = SeriesLayoutChoice(.saved)
    private var posters = PosterPreferences(.library)
    @State private var selecting = false
    @State private var selection = Set<String>()
    @State private var removal: [MangaLibraryEntry] = []
    @State private var linkingSelection: [MangaLibraryEntry] = []
    @State private var sheet: Sheet?
    /// What the sources sheet asked for, and for which series, once it closed.
    @State private var sourceAction: (String, SourceSheetAction)?
    @State private var web: SeriesWebPage?
    /// The "not in your list" count the person dismissed; the notice returns when it changes.
    @AppStorage("savedSeries.trackingNotice.dismissed") private var dismissedMissing = -1
    @StateObject private var sourcesLoader = LinkedSourcesLoader()
    init(page: LibraryPageState) { self.page = page }

    private enum Sheet: Identifiable {
        case importing, exporting, checkingList, editingCategories
        case choosingCategories([String])
        /// A series' sources side by side, by its open source.
        case comparing(String)
        case linking(String)
        /// With series picked already and, from a series' menu, searching.
        case migrating([String], searching: Bool)
        var id: String {
            switch self {
            case .importing: return "import"
            case .exporting: return "export"
            case .checkingList: return "list"
            case .editingCategories: return "categories"
            case .choosingCategories(let ids): return "choose-" + ids.joined(separator: "|")
            case .comparing(let id): return "compare-" + id
            case .linking(let id): return "link-" + id
            case .migrating(let ids, _): return "migrate-" + ids.joined(separator: "|")
            }
        }
    }
    private struct IndexedEntry: Identifiable {
        let index: Int
        let entry: MangaLibraryEntry
        var id: String { entry.id }
    }

    private var query: String { page.query.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var showMature: Bool { contentPreferences.mangaBakaContent.allowsMatureSources }
    /// What the page shows, worked out when something in it changes and not every time it is drawn.
    private struct Titles {
        let library: SavedLibrary
        /// The list on the page. Nil shows everything saved: on the shelves, and while a search or filter looks through it all.
        let list: String?
        let shown: [MangaLibraryEntry]
        let recent: [MangaReadingRecord]
        let choices: [LibraryBarChoice]
        let shelves: [LibraryShelf<IndexedEntry>]
    }
    private struct Key: Equatable {
        let versions: [Int], account: String?, mature: Bool, categories: SavedCategories
        let filter: SavedSeriesFilter, order: SavedSeriesOrder, reversed: Bool, list: String, style: LibraryStyle, everywhere: Bool
    }
    @State private var worked = LastAnswer<Key, Titles>()
    private var titles: Titles {
        func make() -> Titles {
            let library = SavedLibrary(reading: reading, account: account, links: links, showMature: showMature), assigned = categories.value.assignments
            let places = Dictionary(library.entries.map { entry in (entry.id, entry.memberIDs.reduce(into: Set<UUID>()) { $0.formUnion(assigned[$1] ?? []) }) },
                                    uniquingKeysWith: { first, _ in first })
            let choices = choices(places)
            let list = style == .shelves || looksEverywhere ? nil : (choices.first { $0.id == categoryID } ?? choices.first)?.id
            let shown = visible(library, list: list, places: places)
            return Titles(library: library, list: list, shown: shown, recent: recent, choices: choices, shelves: style == .shelves && query.isEmpty && filter == .all ? shelves(shown, choices: choices, places: places) : [])
        }
        // A search also goes by the other names a series is known under, which come in one by one.
        guard query.isEmpty else { return make() }
        let key = Key(versions: [reading.version, links.version, account.trackingVersion], account: account.connected ? account.profile?.id : nil, mature: showMature,
                      categories: categories.value, filter: filter, order: order, reversed: reversed, list: categoryID, style: style, everywhere: looksEverywhere)
        return worked.value(for: key) { make() }
    }
    /// The last chapter read of each series, newest first.
    private var recent: [MangaReadingRecord] {
        guard query.isEmpty, filter != .duplicates else { return [] }
        let read = reading.state.records.filter { $0.lastReadAt != nil && (showMature || !$0.title.source.adult) }
        return Array(reading.onePerSeries(read.sorted { ($0.lastReadAt ?? .distantPast) > ($1.lastReadAt ?? .distantPast) }).prefix(8))
    }

    var body: some View {
        let titles = titles, library = titles.library, shown = titles.shown, recent = titles.recent
        let covers = showsCovers && filter != .duplicates && (reading.loading || !recent.isEmpty || !shown.isEmpty)
        let lists = LibraryLists(choices: titles.choices, chosen: titles.list ?? "", choose: { categoryID = $0; wide = false }, action: editCategories,
                                 searchIdentifier: "saved-series-search", searchPrompt: L("Find a saved series"))
        LibraryPage(page: page, collection: .saved, startsWithCovers: covers, identifier: "manga-library", list: categoryID + filter.rawValue, lists: lists, selecting: selectButton(library),
                    refresh: { refreshSources(shown) }) { viewport in
            content(titles, viewport: viewport)
        } bar: {
            if selecting { selectionBar(shown).transition(.opacity) }
            else {
                LibraryBar(page: page, lists: lists) { if style == .wall { activeFilter } }.transition(.opacity)
            }
        }
        .tint(Theme.accent)
        .animation(AppMotion.content(reduceMotion), value: selecting)
        .sensoryFeedback(.selection, trigger: selection)
        .onChange(of: categories.categories) { _, value in
            if !categoryID.isEmpty, categoryID != Self.uncategorized, !value.contains(where: { $0.id.uuidString == categoryID }) { categoryID = "" }
        }
        .onChange(of: filter) { _, value in
            if value != .all { wide = nil }
            if value == .duplicates { endSelection() }
        }
        .onChange(of: query.isEmpty) { wide = nil }
        .onChange(of: page.request, initial: true) { _, request in if let request { answer(request) } }
        .task {
            async let saved: Void = reading.load()
            async let sources: Void = extensions.load(refreshCatalog: false)
            async let linked: Void = links.load()
            _ = await (saved, sources, linked)
        }
        // Keeps "in your list" current without a request on every visit.
        .task(id: account.connectionID) { await account.checkReadingListIfStale() }
        .sheet(item: $sheet, onDismiss: performSourceAction) { sheetPage($0, library: library) }
        .seriesWebBrowser($web)
        .confirmationDialog(removalTitle, isPresented: Binding(get: { !removal.isEmpty }, set: { if !$0 { removal = [] } }),
                            titleVisibility: .visible) {
            Button(removal.count == 1 ? "Remove from saved" : "Remove \(removal.count) series", role: .destructive) {
                let ids = removal.map(\.primary.id)
                Task { for id in ids { await reading.unsaveSeries(id) } }
                withAnimation { endSelection() }
            }
            Button("Cancel", role: .cancel) {}
        } message: { Text("Reading progress is kept.") }
        .confirmationDialog("Link \(linkingSelection.count) series as one?",
                            isPresented: Binding(get: { !linkingSelection.isEmpty }, set: { if !$0 { linkingSelection = [] } }),
                            titleVisibility: .visible) {
            Button("Link as one series") {
                let chosen = linkingSelection
                Task { await link(chosen) }
                withAnimation { endSelection() }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("They show as one series with every source. Reading progress, bookmarks and categories are kept, and you can unlink a source at any time.")
        }
        .alert("Manga", isPresented: Binding(get: { reading.error != nil }, set: { if !$0 { reading.error = nil } })) {
            Button("OK") { reading.error = nil }
        } message: { Text(reading.error ?? "") }
    }

    // MARK: What it opens

    @ViewBuilder private func sheetPage(_ sheet: Sheet, library: SavedLibrary) -> some View {
        switch sheet {
        case .importing: LibraryImportSheet()
        case .exporting: AppNavigationStack { LibraryExportView() }
        case .checkingList: MangaBakaTrackingCheckView()
        case .editingCategories:
            AppNavigationStack { SavedCategoryEditor(savedIDs: Set(library.entries.map(\.primary.id))) }.presentationDetents([.medium, .large])
        case .choosingCategories(let ids):
            AppNavigationStack { SavedCategoryPicker(seriesIDs: ids, title: L("Categories")) }.presentationDetents([.medium, .large])
        case .comparing(let id): LinkedSourcesSheet(titleID: id, loader: sourcesLoader) { sourceAction = (id, $0) }
        case .linking(let id): LinkSeriesPicker(titleID: id)
        case .migrating(let ids, let searching): SeriesMigrationView(preselected: ids, startsSearching: searching)
        }
    }
    private func performSourceAction() {
        guard let (id, action) = sourceAction else { return }
        sourceAction = nil
        switch action {
        // Here the choice is which source the series opens with.
        case .read(let next): Task { await reading.setPreferred(next.id) }
        case .search: if let title = reading.record(id)?.title { navigator?.open(MangaSearchRoute(options: reading.titleOptions(for: title), origin: title)) }
        case .migrate: sheet = .migrating([id], searching: true)
        case .web(let page): web = page
        // Offered only on a MangaBaka page.
        case .page, .removeLink: break
        }
    }
    /// What the library controls ask of Local.
    private func answer(_ request: LibraryRequest) {
        switch request {
        case .categories: sheet = .editingCategories
        case .checkList: sheet = .checkingList
        case .migrate: sheet = .migrating([], searching: false)
        case .importLibrary: sheet = .importing
        case .exportLibrary: sheet = .exporting
        default: return
        }
        page.request = nil
    }

    // MARK: Which series

    private func matches(_ entry: MangaLibraryEntry) -> Bool {
        if query.isEmpty { return true }
        if entry.sources.contains(where: { $0.title.manga.title.localizedCaseInsensitiveContains(query) }) { return true }
        let key = SavedIdentity.normalize(query)
        guard !key.isEmpty else { return false }
        return entry.memberIDs.contains { id in
            catalog.identities[id]?.titles.contains { SavedIdentity.normalize($0).contains(key) } ?? false
        }
    }
    /// Whether a series in these categories stands in the list.
    private static func holder(_ list: String) -> (Set<UUID>) -> Bool {
        guard list != uncategorized else { return { $0.isEmpty } }
        guard let id = UUID(uuidString: list) else { return { _ in false } }
        return { $0.contains(id) }
    }
    private func visible(_ library: SavedLibrary, list: String?, places: [String: Set<UUID>]) -> [MangaLibraryEntry] {
        let holds = list.map(Self.holder)
        return order.sorted(library.entries.filter { entry in
            if let holds, !holds(places[entry.id] ?? []) { return false }
            return matches(entry) && library.includes(entry, filter)
        }, reversed: reversed)
    }

    // MARK: Bar

    /// The person's own categories, and what is in none of them while there is any. Without categories that is everything saved.
    private func choices(_ places: [String: Set<UUID>]) -> [LibraryBarChoice] {
        let own = categories.categories
        func count(_ list: String) -> Int { places.values.filter(Self.holder(list)).count }
        var all = own.map { LibraryBarChoice(id: $0.id.uuidString, title: $0.name, count: count($0.id.uuidString), identifier: "saved-category-" + $0.id.uuidString) }
        let rest = count(Self.uncategorized)
        // Its own page stays when the last series there gets a category.
        if rest > 0 || own.isEmpty || (style == .list && categoryID == Self.uncategorized) {
            all.append(LibraryBarChoice(id: Self.uncategorized, title: own.isEmpty ? L("Saved series") : L("Uncategorized"), count: rest, identifier: "saved-category-none"))
        }
        return all
    }
    private var editCategories: LibraryBarAction {
        let none = categories.categories.isEmpty
        return LibraryBarAction(title: none ? L("New category") : L("Edit"), symbol: none ? "plus" : "slider.horizontal.3", identifier: "saved-category-edit") { sheet = .editingCategories }
    }
    /// Says why some series are missing, and shows them all again.
    @ViewBuilder private var activeFilter: some View {
        if filter != .all {
            Button { withAnimation(AppMotion.content(reduceMotion)) { filter = .all } } label: {
                HStack(spacing: 7) {
                    Image(systemName: filter.symbol).font(.caption.weight(.bold))
                    Text(tr(filter.rawValue))
                    Image(systemName: "xmark").font(.caption2.weight(.bold)).opacity(0.7)
                }
                .font(.footnote.weight(.semibold)).foregroundStyle(Theme.accent).padding(.horizontal, 13).frame(minHeight: 34)
                .background(Theme.accent.opacity(0.14), in: Capsule()).frame(minHeight: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain).padding(.horizontal, 16).padding(.vertical, -5).accessibilityLabel("Showing \(tr(filter.rawValue)). Show all series")
            .accessibilityIdentifier("saved-filter-clear").transition(.opacity)
        }
    }
    private func selectButton(_ library: SavedLibrary) -> LibrarySelecting? {
        guard !library.entries.isEmpty, filter != .duplicates else { return nil }
        return LibrarySelecting(title: selecting ? L("Done") : L("Select"), active: selecting) {
            withAnimation(AppMotion.content(reduceMotion)) { if selecting { endSelection() } else { selecting = true } }
        }
    }

    // MARK: Content

    @ViewBuilder
    private func content(_ titles: Titles, viewport: SpotlightViewport) -> some View {
        let library = titles.library, shown = titles.shown, recent = titles.recent
        if reading.loading {
            if showsCovers { CoverWallPlaceholder(collection: .saved, viewport: viewport, leads: false) }
            else { ProgressView().frame(maxWidth: .infinity).padding(.vertical, 60) }
        } else {
            if style != .wall { activeFilter.padding(.top, 14) }
            if style == .shelves {
                if let last = recent.first, !selecting { PhoneContinueReading(record: last) }
            } else if style == .grid {
                if let last = recent.first, !selecting { LibraryGridContinue(record: last) }
            } else if style == .wall, !recent.isEmpty {
                // Dimmed, not removed, while selecting: nothing below it moves.
                SavedContinueRow(records: recent, viewport: viewport, underHeader: showsCovers, showsSource: CoverDetails(.saved, saved: savedDetails).shows(.source))
                    .disabled(selecting).opacity(selecting ? 0.4 : 1).padding(.bottom, CGFloat(CoverWallLayout.gap))
            }
            if filter == .duplicates { LibraryColumn { comparisons(library) }.padding(.top, 14) }
            else if shown.isEmpty { emptyState(titles) }
            else if showsShelves { shelves(titles) }
            else if showsCovers { wall(shown, library: library, width: viewport.width, underHeader: recent.isEmpty) }
            else { rows(shown, library: library, width: min(viewport.width, 1040) - Spotlight.margin * 2) }
        }
    }
    /// A shelf for each list that holds something.
    private func shelves(_ shown: [MangaLibraryEntry], choices: [LibraryBarChoice], places: [String: Set<UUID>]) -> [LibraryShelf<IndexedEntry>] {
        let items = shown.enumerated().map { IndexedEntry(index: $0.offset, entry: $0.element) }
        return choices.compactMap { choice in
            let holds = Self.holder(choice.id), values = items.filter { holds(places[$0.entry.id] ?? []) }
            return values.isEmpty ? nil : LibraryShelf(id: choice.id, title: choice.title, items: values, identifier: choice.identifier)
        }
    }
    private func shelves(_ titles: Titles) -> some View {
        let library = titles.library, details = CoverDetails(.saved, saved: savedDetails)
        return VStack(alignment: .leading, spacing: 0) {
            if let missing = missing(library) { notice(missing).padding(.horizontal, Spotlight.margin).padding(.top, 18) }
            LibraryShelves(shelves: titles.shelves, section: .saved) { item, place in
                cell(item.entry, library: library) {
                    SavedSeriesTile(record: item.entry.primary, tracking: library.tracking(item.entry), sources: item.entry.sources.count, place: place, details: details,
                                    selecting: false, selected: false)
                }.accessibilityIdentifier("manga-saved-title-\(item.index)")
            }
        }
    }
    /// Linked series that aren't in the MangaBaka list, once the list was checked.
    private func missing(_ library: SavedLibrary) -> Int? {
        let count = library.count(.notInList)
        return count > 0 && count != dismissedMissing && !selecting && query.isEmpty ? count : nil
    }
    private func missingText(_ count: Int) -> String {
        count == 1 ? L("1 linked series isn’t in your MangaBaka list") : L("\(count) linked series aren’t in your MangaBaka list")
    }
    private func wall(_ shown: [MangaLibraryEntry], library: SavedLibrary, width: CGFloat, underHeader: Bool) -> some View {
        let missing = missing(library), details = CoverDetails(.saved, saved: savedDetails)
        return CoverWall(shown.enumerated().map { IndexedEntry(index: $0.offset, entry: $0.element) }, collection: .saved, width: width, leads: false,
                         underHeader: underHeader, identifier: "saved-series-grid", extraIndex: missing == nil ? nil : 5,
                         ahead: CoversToCome(extensions: extensions) { .source($0.entry.primary.title) }) { item, place in
            cell(item.entry, library: library) {
                SavedSeriesTile(record: item.entry.primary, tracking: library.tracking(item.entry), sources: item.entry.sources.count, place: place, details: details,
                                selecting: selecting, selected: selection.contains(item.entry.id))
            }.accessibilityIdentifier("manga-saved-title-\(item.index)")
        } extra: { place in
            if let missing {
                Button { sheet = .checkingList } label: {
                    CoverWallNotice(title: missingText(missing), action: L("Review"), symbol: "link", tint: Color(red: 0.50, green: 0.91, blue: 0.78), place: place)
                }.buttonStyle(.plain).accessibilityIdentifier("saved-series-tracking-notice")
                    .overlay(alignment: .topTrailing) {
                        Button { withAnimation(AppMotion.content(reduceMotion)) { dismissedMissing = missing } } label: {
                            Image(systemName: "xmark").font(.footnote.weight(.bold)).foregroundStyle(.black.opacity(0.6)).frame(width: 44, height: 44).contentShape(Rectangle())
                        }.buttonStyle(.plain).accessibilityLabel("Hide this notice").padding(.top, place.isTop ? 96 : 0)
                    }
            }
        }
    }
    private func rows(_ shown: [MangaLibraryEntry], library: SavedLibrary, width: CGFloat) -> some View {
        LibraryColumn {
            if let missing = missing(library) { notice(missing) }
            SeriesList(items: shown.enumerated().map { IndexedEntry(index: $0.offset, entry: $0.element) }, identifier: "saved-series-list") { item in
                cell(item.entry, library: library) {
                    SavedSeriesRow(record: item.entry.primary, tracking: library.tracking(item.entry), sources: item.entry.sources.count,
                                   posterWidth: posters.seriesRowWidth(in: width, accessible: textSize.isAccessibilitySize),
                                   selecting: selecting, selected: selection.contains(item.entry.id))
                }.accessibilityIdentifier("manga-saved-title-\(item.index)")
            }
        }.padding(.top, 14)
    }
    private func notice(_ missing: Int) -> some View {
        HStack(spacing: 12) {
            Button { sheet = .checkingList } label: {
                HStack(spacing: 12) {
                    Image(systemName: "link").font(.subheadline.weight(.bold)).foregroundStyle(LinkStyle.tint)
                        .frame(width: 32, height: 32).background(LinkStyle.tint.opacity(0.14), in: Circle())
                    VStack(alignment: .leading, spacing: 2) {
                        Text(missingText(missing)).font(.subheadline.weight(.semibold)).multilineTextAlignment(.leading)
                        Text("Review and choose which to add").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundStyle(.tertiary)
                }.contentShape(Rectangle())
            }
            .buttonStyle(.plain).accessibilityIdentifier("saved-series-tracking-notice")
            Button { withAnimation(AppMotion.content(reduceMotion)) { dismissedMissing = missing } } label: {
                Image(systemName: "xmark").font(.caption.weight(.bold)).foregroundStyle(.secondary).frame(width: 36, height: 44).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityLabel("Hide this notice")
        }
        .padding(12).background(Theme.surface, in: RoundedRectangle(cornerRadius: 16)).transition(.opacity)
    }

    /// A series with its touch-and-hold actions, or something to tick while selecting.
    @ViewBuilder
    private func cell<Card: View>(_ entry: MangaLibraryEntry, library: SavedLibrary, @ViewBuilder card: () -> Card) -> some View {
        let card = card()
        if selecting {
            Button { toggle(entry.id) } label: { card }.buttonStyle(.plain)
        } else {
            SavedSeriesLink(title: entry.primary.title, link: library.link(entry)) { card }
                .buttonStyle(.plain)
                .contextMenu { actions(entry, linked: library.link(entry) != nil) } preview: {
                    // The system hosts the preview away from this screen: give it what it reads.
                    SavedSeriesPreview(entry: entry, tracking: library.tracking(entry))
                        .environmentObject(extensions)
                        .environment(\.keepsArtwork, true)
                }
        }
    }
    @ViewBuilder private func actions(_ entry: MangaLibraryEntry, linked: Bool) -> some View {
        NavigationLink(value: MangaTitleRoute(title: entry.primary.title, resume: true)) { Label("Continue reading", systemImage: "play.fill") }
        if linked {
            NavigationLink(value: MangaTitleRoute(title: entry.primary.title)) { Label("Open \(entry.primary.title.source.name) page", systemImage: "book") }
        }
        if entry.hasSeveralSources {
            Button("Compare \(entry.sources.count) sources", systemImage: "square.stack") { sheet = .comparing(entry.primary.id) }
        }
        Button(entry.hasSeveralSources ? "Link another source…" : "Link with another series…", systemImage: "link.badge.plus") { sheet = .linking(entry.primary.id) }
            .disabled(entry.sources.count >= MangaSeriesGroup.maximumMembers)
        SavedCategoryMenu(seriesIDs: entry.memberIDs) { sheet = .choosingCategories(entry.memberIDs) }
        Button("Migrate to another source…", systemImage: "arrow.triangle.swap") { sheet = .migrating([entry.id], searching: true) }
        Button("Select series", systemImage: "checkmark.circle") { withAnimation { selecting = true; selection = [entry.id] } }
        Divider()
        Button("Remove from saved", systemImage: "bookmark.slash", role: .destructive) { removal = [entry] }
    }

    @ViewBuilder private func emptyState(_ titles: Titles) -> some View {
        if titles.library.entries.isEmpty {
            LibraryEmpty(title: L("Your next story belongs here"), symbol: "books.vertical",
                         detail: L("Save series from a source to keep their covers and reading progress together, or bring your library over from another app.")) {
                NavigationLink("Browse sources", value: MangaReadingDestination.sources).buttonStyle(.borderedProminent).foregroundStyle(Theme.onAccent)
                Button("Import library", systemImage: "tray.and.arrow.down") { sheet = .importing }.buttonStyle(.bordered)
                    .accessibilityIdentifier("saved-series-import")
            }
        } else if !query.isEmpty {
            LibraryEmpty(title: L("No results for “\(query)”"), symbol: "magnifyingglass", detail: L("Check the spelling or try another title.")) {
                if titles.list != nil || filter != .all {
                    LibraryLookWider(title: L("Look in all series")) { filter = .all; wide = true }
                }
            }
        } else if let category = categories.categories.first(where: { $0.id.uuidString == titles.list }), filter == .all {
            LibraryEmpty(title: L("Nothing in \(category.name) yet"), symbol: "folder", detail: L("Touch and hold a series, or tap Select, to add series to this category.")) {}
        } else if filter == .all {
            LibraryEmpty(title: L("Nothing here now"), symbol: "tray", detail: L("Every saved series is in a category.")) {}
        } else if filter == .several {
            LibraryEmpty(title: L("No series with several sources"), symbol: "square.stack",
                         detail: L("When you save a series you already have from another source, choose Link to read both from one entry. You can also select series here and tap Link.")) {
                Button("Clear filter") { filter = .all }.buttonStyle(.bordered)
            }
        } else {
            LibraryEmpty(title: L("No series here"), symbol: filter.symbol, detail: L("No saved series match “\(tr(filter.rawValue))”.")) {
                Button("Clear filter") { filter = .all }.buttonStyle(.bordered)
            }
        }
    }

    // MARK: Refreshing and linking

    /// Pull to refresh: the saved list is local, so only its sources are checked.
    private func refreshSources(_ shown: [MangaLibraryEntry]) {
        LibraryRefreshCenter.shared.check(sources: shown.flatMap { $0.sources.map(\.title) }, covers: [], extensions: extensions, reading: reading)
    }
    private func comparisons(_ library: SavedLibrary) -> some View {
        DuplicateReviewList(
            pairs: catalog.pairs(in: library.entries).filter { matches($0.first) || matches($0.second) },
            link: { library.link($0) },
            linkPair: { chosen in Task { await link(chosen) } },
            linkAll: { chosen in Task { await linkAll(chosen) } },
            ignore: { pair in withAnimation(AppMotion.content(reduceMotion)) { catalog.ignore(pair) } },
            remove: { removal = [$0] })
    }

    /// Links every confirmed pair; pairs that share a series become one series.
    private func linkAll(_ pairs: [SeriesMatchPair]) async {
        var parent: [String: String] = [:]
        func root(_ id: String) -> String {
            var id = id
            while let next = parent[id], next != id { id = next }
            return id
        }
        var entries: [String: MangaLibraryEntry] = [:]
        for pair in pairs {
            entries[pair.first.id] = pair.first; entries[pair.second.id] = pair.second
            let a = root(pair.first.id), b = root(pair.second.id)
            if a != b { parent[b] = a }
        }
        let groups = Dictionary(grouping: entries.values, by: { root($0.id) }).values
        for group in groups {
            // The series read most recently keeps its source as the one that opens.
            let ordered = group.sorted { ($0.lastReadAt ?? .distantPast) > ($1.lastReadAt ?? .distantPast) }
            guard ordered.reduce(0, { $0 + $1.sources.count }) <= MangaSeriesGroup.maximumMembers else { continue }
            await link(ordered)
        }
    }

    /// Links whole series as one, keeping the first one's preferred source and every category.
    private func link(_ chosen: [MangaLibraryEntry]) async {
        let ids = chosen.flatMap(\.memberIDs)
        guard ids.count > 1, ids.count <= MangaSeriesGroup.maximumMembers else { return }
        let preferred = chosen.first?.primary.id
        if await reading.link(ids, preferred: preferred) {
            withAnimation(AppMotion.content(reduceMotion)) { categories.merge(ids) }
        }
    }

    // MARK: Selection

    /// Takes the bar's place while selecting: how many, and what can be done with them.
    private func selectionBar(_ shown: [MangaLibraryEntry]) -> some View {
        let chosen = shown.filter { selection.contains($0.id) }
        let sourceCount = chosen.reduce(0) { $0 + $1.sources.count }, tooMany = sourceCount > MangaSeriesGroup.maximumMembers
        let hint = chosen.isEmpty ? L("Tap series to select them") : chosen.count == 1 ? L("Select another to link them as one")
            : tooMany ? L("One series can link up to \(MangaSeriesGroup.maximumMembers) sources") : L("Link as one series with \(sourceCount) sources")
        return VStack(spacing: 12) {
            HStack(spacing: 12) {
                Button { withAnimation(AppMotion.content(reduceMotion)) { endSelection() } } label: { SpotlightRound(symbol: "xmark", size: 44) }
                    .buttonStyle(.plain).accessibilityLabel("Done selecting").accessibilityIdentifier("saved-selection-done")
                VStack(alignment: .leading, spacing: 1) {
                    Text(chosen.isEmpty ? "Select series" : "\(chosen.count) selected").narrowText(21, relativeTo: .headline).monospacedDigit().contentTransition(.numericText())
                    Text(hint).font(.caption).foregroundStyle(tooMany ? StatusPalette.orange : .secondary).lineLimit(1).minimumScaleFactor(0.8)
                }.frame(maxWidth: .infinity, alignment: .leading).accessibilityElement(children: .combine)
                Button(!shown.isEmpty && chosen.count == shown.count ? "Deselect all" : "Select all") { toggleAll(shown) }
                    .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accent).frame(minHeight: 44).disabled(shown.isEmpty).accessibilityIdentifier("saved-selection-all")
            }
            HStack(spacing: 6) {
                SelectionAction(title: L("Link"), symbol: "link", prominent: chosen.count >= 2 && !tooMany) { linkingSelection = chosen }
                    .disabled(chosen.count < 2 || tooMany).accessibilityHint("Links the selected series as one series with several sources")
                    .accessibilityIdentifier("saved-selection-link")
                Group {
                    SelectionAction(title: L("Categories"), symbol: "folder") { sheet = .choosingCategories(chosen.flatMap(\.memberIDs)) }
                        .accessibilityIdentifier("saved-selection-categories")
                    SelectionAction(title: L("Migrate"), symbol: "arrow.left.arrow.right") {
                        withAnimation(AppMotion.content(reduceMotion)) { endSelection() }
                        sheet = .migrating(chosen.map(\.id), searching: true)
                    }.accessibilityHint("Moves the selected series to another source").accessibilityIdentifier("saved-selection-migrate")
                    SelectionAction(title: L("Update"), symbol: "arrow.clockwise") {
                        refreshSources(chosen)
                        withAnimation(AppMotion.content(reduceMotion)) { endSelection() }
                    }.accessibilityHint("Checks the selected series for new chapters").accessibilityIdentifier("saved-selection-update")
                    SelectionAction(title: L("Remove"), symbol: "bookmark.slash", destructive: true) { removal = chosen }
                        .accessibilityIdentifier("saved-selection-remove")
                }.disabled(chosen.isEmpty)
            }
        }
        .padding(.horizontal, 16).padding(.top, 12).padding(.bottom, 10).frame(maxWidth: 640).frame(maxWidth: .infinity)
        .background { LibraryBarGround() }
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .animation(.snappy(duration: reduceMotion ? 0.12 : 0.25), value: chosen.count)
        .accessibilityElement(children: .contain).accessibilityIdentifier("saved-selection-bar")
    }
    private func toggle(_ id: String) {
        if selection.contains(id) { selection.remove(id) } else { selection.insert(id) }
    }
    private func toggleAll(_ shown: [MangaLibraryEntry]) {
        let ids = Set(shown.map(\.id))
        if !ids.isEmpty && ids.isSubset(of: selection) { selection.subtract(ids) } else { selection.formUnion(ids) }
    }
    private func endSelection() { selecting = false; selection = [] }
    private var removalTitle: String {
        removal.count == 1 ? L("Remove “\(removal[0].primary.title.manga.title)” from saved?") : L("Remove \(removal.count) series from saved?")
    }
}

/// One of the things to do with the selected series.
private struct SelectionAction: View {
    let title: String
    let symbol: String
    /// The main action, once it can run.
    var prominent = false
    var destructive = false
    let action: () -> Void
    @Environment(\.isEnabled) private var enabled
    var body: some View {
        Button(action: action) {
            VStack(spacing: 5) {
                Image(systemName: symbol).font(.system(size: 17, weight: .semibold)).frame(height: 20)
                Text(title).font(.caption.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.7)
            }
            .foregroundStyle(prominent ? Theme.onAccent : destructive ? Color.red : Color.primary)
            .padding(.horizontal, 4).frame(maxWidth: .infinity, minHeight: 56)
            .background(prominent ? Theme.accent : Color.primary.opacity(0.10), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .opacity(enabled ? 1 : 0.4).contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }.buttonStyle(.plain).accessibilityLabel(title)
    }
}

// MARK: Continue reading

/// The last chapters read, wide, at the top of Local. The history ends the row.
private struct SavedContinueRow: View {
    let records: [MangaReadingRecord]
    let viewport: SpotlightViewport
    let underHeader: Bool
    let showsSource: Bool
    var body: some View {
        let gap = CGFloat(CoverWallLayout.gap), width = viewport.isWide ? min(480, viewport.width * 0.46) : (viewport.width * 0.802).rounded()
        // Below a header there is no status bar to stand under.
        let height: CGFloat = underHeader ? (viewport.isWide ? 330 : max(236, (viewport.width * 0.628).rounded())) : 200
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(spacing: gap) {
                ForEach(Array(records.enumerated()), id: \.element.id) { index, record in
                    NavigationLink(value: MangaTitleRoute(title: record.title, resume: true)) {
                        SavedContinueCard(record: record, showsSource: showsSource, width: width, height: height)
                    }.buttonStyle(.plain).accessibilityIdentifier("saved-continue-\(index)")
                }
                NavigationLink(value: MangaReadingDestination.history) {
                    VStack(spacing: 10) {
                        Image(systemName: "clock.arrow.circlepath").font(.system(size: 24, weight: .medium))
                        Text("Reading history").font(.subheadline.weight(.semibold)).multilineTextAlignment(.center)
                    }.foregroundStyle(Theme.accent).padding(.horizontal, 10).padding(.top, underHeader ? viewport.top : 0)
                        .frame(width: max(116, viewport.width - width * CGFloat(records.count) - gap * CGFloat(records.count)), height: height)
                        .background(Color.primary.opacity(0.07)).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityIdentifier("saved-continue-history")
            }.scrollTargetLayout()
        }
        .scrollTargetBehavior(.viewAligned).frame(height: height)
        .visualEffect { [underHeader] content, proxy in
            content.scaleEffect(underHeader ? 1 + max(0, proxy.frame(in: .global).minY) / max(1, proxy.size.height) : 1, anchor: .bottom)
        }
        .accessibilityElement(children: .contain).accessibilityLabel("Continue reading").accessibilityIdentifier("saved-continue")
    }
}

private struct SavedContinueCard: View {
    let record: MangaReadingRecord
    let showsSource: Bool
    let width: CGFloat
    let height: CGFloat
    private var position: MangaReadingPosition? { record.lastChapterURL.flatMap { record.position(for: $0) } }
    var body: some View {
        let position = position
        ZStack(alignment: .bottomLeading) {
            MangaCover(title: record.title, width: width).frame(width: width, height: height).clipped()
            LinearGradient(stops: [.init(color: .clear, location: 0.25), .init(color: .black.opacity(0.55), location: 0.65), .init(color: .black.opacity(0.88), location: 1)],
                           startPoint: .top, endPoint: .bottom)
            HStack(alignment: .center, spacing: 14) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(record.title.manga.title).narrowText(PhoneDesign.isOn ? 23 : 31, relativeTo: .title).lineLimit(2).minimumScaleFactor(0.72).multilineTextAlignment(.leading)
                    if let position { Text(CoverCaption.place(position)).font(.subheadline).foregroundStyle(.white.opacity(0.88)).lineLimit(1).minimumScaleFactor(0.8) }
                    if showsSource { Text(record.title.source.name).font(.footnote).foregroundStyle(.white.opacity(0.7)).lineLimit(1) }
                }.frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "play.fill").font(.system(size: 19, weight: .bold)).foregroundStyle(Theme.onAccent).offset(x: 1.5)
                    .frame(width: PhoneDesign.isOn ? 44 : 50, height: PhoneDesign.isOn ? 44 : 50).background(Theme.accent, in: Circle()).accessibilityHidden(true)
            }
            .foregroundStyle(.white).padding(.horizontal, 16).padding(.bottom, 20)
            if let position, position.pageCount > 0 {
                let done = position.completed ? 1 : min(1, CGFloat(position.pageIndex + 1) / CGFloat(position.pageCount))
                ZStack(alignment: .leading) {
                    Rectangle().fill(.black.opacity(0.5))
                    Rectangle().fill(.white.opacity(0.24))
                    Rectangle().fill(Theme.accent).frame(width: width * done)
                }.frame(height: 4).accessibilityHidden(true)
            }
        }
        .frame(width: width, height: height).clipped().contentShape(Rectangle())
        .dynamicTypeSize(...DynamicTypeSize.accessibility1).environment(\.colorScheme, .dark)
        .accessibilityElement(children: .combine).accessibilityHint("Continues reading")
    }
}
