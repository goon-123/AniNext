import SwiftUI
import UIKit
import AnimeCore

/// What Explore's options open once they have closed.
enum ExploreOptionsRequest { case dubFilters, display, ratings, settings }

/// Everything about one of Explore's pages on one sheet: its options, what is on
/// the page in order, and what is turned off. Settings has the same page without
/// the options, which are rows of its own there.
struct ExploreCustomizationView: View {
    let surface: ExploreSurface
    /// Closes the sheet. Nil inside Settings, which goes back instead.
    private let done: ((ExploreOptionsRequest?) -> Void)?
    init(surface: ExploreSurface, done: ((ExploreOptionsRequest?) -> Void)? = nil) {
        self.surface = surface; self.done = done; _saved = AppStorage(wrappedValue: "", surface.storageKey)
    }
    @AppStorage private var saved: String
    @AppStorage(DiscoveryFeeds.storageKey) private var savedFeeds = ""
    /// Which feeds are inside For you, for both devices.
    @AppStorage("explore.layout.reading.v1") private var savedPins = ""
    @AppStorage(HomePageColor.storageKey) private var takesColor = true
    @AppStorage(ExplorePageColor.anime) private var animeColor = ""
    @AppStorage(ExplorePageColor.reading) private var readingColor = ""
    @AppStorage(SeasonTilesLook.storageKey) private var seasonLook = ""
    @AppStorage(ReadingPageLook.storageKey) private var readingLook = ""
    @EnvironmentObject private var dubFilters: DiscoveryFilterStore
    @Environment(\.colorScheme) private var scheme
    @Environment(\.stackNavigator) private var navigator
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var confirmReset = false
    private var preferences: ExplorePreferences { ExplorePreferences(surface: surface, saved: saved) }
    private var fill: Color {
        guard done != nil, takesColor, surface.offersPicture, let color = PosterAccent(hex: surface.shared == .anime ? animeColor : readingColor) else { return Theme.background }
        return color.pageTint(dark: scheme == .dark).color
    }

    var body: some View {
        let preferences = self.preferences, page = preferences.arranged(feeds: []), off = preferences.turnedOff
        List {
            if let done { Section { options(done) }.listSectionSeparator(.hidden) }
            Section {
                heading("On this page", detail: page.isEmpty ? "Nothing. Turn on what you want to see below." : "Hold a row and drag to move it.")
                if preferences.showsPicture { row(ExploreBlock([.catalog(.spotlight)]), preferences, page) }
                ForEach(page) { block in row(block, preferences, page) }
                    .onMove { offsets, destination in update { $0.arrange(feeds: [], fromOffsets: offsets, toOffset: destination) } }
            }.listSectionSeparator(.hidden)
            if !off.isEmpty {
                Section {
                    heading("Turned off", detail: nil)
                    ForEach(off) { block in hiddenRow(block) }
                }.listSectionSeparator(.hidden)
            }
            Section { foot(off) }.listSectionSeparator(.hidden)
        }.listStyle(.plain).scrollContentBackground(.hidden).background(fill.ignoresSafeArea())
            // Before the header joins it, or the header's own names would be lost.
            .accessibilityIdentifier("explore-edit-sheet")
            .environment(\.defaultMinListRowHeight, 0)
            .safeAreaInset(edge: .top, spacing: 0) { if let done { EditSheetHeader(title: "Explore options", fill: fill, identifier: "explore-options-done") { done(nil) } } }
            .navigationTitle(surface.shared == .anime ? "Anime page" : "Manga & Novels page").navigationBarTitleDisplayMode(.inline)
            .toolbar(done == nil ? .visible : .hidden, for: .navigationBar)
            .confirmationDialog("Restore this page?", isPresented: $confirmReset, titleVisibility: .visible) {
                Button("Restore this page") { withAnimation(AppMotion.content(reduceMotion)) { saved = ExplorePreferences(surface: surface).saved } }
            } message: { Text("This brings back the order, rows and sizes this page came with. Your feeds are kept.") }
    }
    private func heading(_ title: String, detail: String?) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).wideText(21).accessibilityAddTraits(.isHeader)
            if let detail { Text(detail).font(.subheadline).foregroundStyle(.secondary) }
        }.editRow(top: 18, bottom: 6)
    }

    // MARK: Options

    @ViewBuilder private func options(_ done: @escaping (ExploreOptionsRequest?) -> Void) -> some View {
        if surface.shared == .anime {
            option("Dub filters", value: dubFilters.selection.isActive ? dubFilters.selection.summary : "Off", "explore-dub-filter-toolbar") { done(.dubFilters) }
            option("Display options", "explore-display-options") { done(.display) }
            if PhoneDesign.isOn {
                Picker("Season tiles", selection: Binding(get: { SeasonTilesLook(saved: seasonLook) }, set: { seasonLook = $0.rawValue })) {
                    ForEach(SeasonTilesLook.allCases, id: \.self) { Text($0.title).tag($0) }
                }.optionRow().accessibilityIdentifier("explore-season-tiles").editRow(top: 0, bottom: 0)
            }
        } else {
            option("Content ratings", "explore-content-ratings") { done(.ratings) }
            Picker("Page style", selection: Binding(get: { PhoneDesign.phoneReading(readingLook) }, set: { readingLook = ($0 ? ReadingPageLook.phone : .tablet).rawValue })) {
                Text("iPhone").tag(true); Text("iPad").tag(false)
            }.optionRow().accessibilityIdentifier("explore-page-style").editRow(top: 0, bottom: 0)
        }
    }
    private func option(_ title: String, value: String? = nil, _ identifier: String, _ run: @escaping () -> Void) -> some View {
        Button(action: run) {
            HStack(spacing: 10) {
                Text(title).foregroundStyle(Color.primary)
                Spacer(minLength: 8)
                if let value { Text(value).fontWeight(.regular).foregroundStyle(.secondary).lineLimit(1) }
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary).accessibilityHidden(true)
            }.optionRow().contentShape(Rectangle())
        }.buttonStyle(.borderless).accessibilityIdentifier(identifier).editRow(top: 0, bottom: 0)
    }
    @ViewBuilder private func foot(_ off: [ExploreBlock]) -> some View {
        Spotlight.line.frame(height: 1).editRow(top: 10, bottom: 4).accessibilityHidden(true)
        if surface.offersPicture {
            Toggle("Color pages from the picture", isOn: $takesColor).optionRow().accessibilityIdentifier("explore-page-color").editRow(top: 0, bottom: 0)
        }
        action("Restore this page", "arrow.clockwise", "explore-restore") { confirmReset = true }
        if !off.isEmpty { action("Turn everything on", "eye", "explore-show-all") { update { $0.setAllVisible(true) } } }
        if let done { action("Settings", "gearshape", "explore-settings") { done(.settings) } }
        Color.clear.frame(height: 24).editRow(top: 0, bottom: 0).accessibilityHidden(true)
    }
    private func action(_ title: String, _ symbol: String, _ identifier: String, _ run: @escaping () -> Void) -> some View {
        Button(action: run) {
            Label(title, systemImage: symbol).font(.callout.weight(.semibold)).foregroundStyle(Theme.accent).frame(maxWidth: .infinity, minHeight: 48, alignment: .leading).contentShape(Rectangle())
        }.buttonStyle(.borderless).accessibilityIdentifier(identifier).editRow(top: 0, bottom: 0)
    }

    // MARK: Rows

    private func row(_ block: ExploreBlock, _ preferences: ExplorePreferences, _ page: [ExploreBlock]) -> some View {
        let title = surface.title(block), index = page.firstIndex(of: block)
        return HStack(spacing: 4) {
            label(block, title, preferences).accessibilityElement(children: .combine).accessibilityIdentifier("explore-visible-" + block.id)
                .accessibilityActions {
                    if let index, index > 0 { Button("Move up") { move(index, to: index - 1) } }
                    if let index, index + 1 < page.count { Button("Move down") { move(index, to: index + 2) } }
                }
            if hasOptions(block, preferences) {
                Button { navigator?.open { [surface] in ExploreRowOptions(surface: surface, block: block) } } label: {
                    Image(systemName: "slider.horizontal.3").font(.body.weight(.semibold)).foregroundStyle(Theme.accent).frame(width: 44, height: 44).contentShape(Rectangle())
                }.buttonStyle(.borderless).accessibilityLabel("Options for " + title).accessibilityIdentifier("explore-options-" + block.id)
            }
            Button { update { value in block.rows.forEach { value.setVisible($0, false) } } } label: { mark("minus") }
                .buttonStyle(.borderless).accessibilityLabel("Turn off " + title).accessibilityIdentifier("explore-hide-" + block.id)
        }.frame(minHeight: 52).editRow(top: 6, bottom: 6, trailing: Spotlight.margin - 10, line: true)
    }
    private func hiddenRow(_ block: ExploreBlock) -> some View {
        let title = surface.title(block)
        return HStack(spacing: 4) {
            label(block, title, preferences).opacity(0.6).accessibilityElement(children: .combine).accessibilityIdentifier("explore-hidden-" + block.id)
            Button { update { $0.turnOn(block.rows) } } label: { mark("plus") }
                .buttonStyle(.borderless).accessibilityLabel("Turn on " + title).accessibilityIdentifier("explore-show-" + block.id)
        }.frame(minHeight: 52).editRow(top: 6, bottom: 6, trailing: Spotlight.margin - 10, line: true)
    }
    private func label(_ block: ExploreBlock, _ title: String, _ preferences: ExplorePreferences) -> some View {
        HStack(spacing: 14) {
            Image(systemName: block.symbol).font(.title3).foregroundStyle(Theme.accent).frame(width: 44, height: 44)
                .background(Spotlight.panel, in: RoundedRectangle(cornerRadius: 12, style: .continuous)).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.callout.weight(.bold)).lineLimit(2)
                if let detail = detail(block, preferences) { Text(detail).font(.subheadline).foregroundStyle(.secondary).lineLimit(2) }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
    }
    private func mark(_ symbol: String) -> some View {
        Image(systemName: symbol).font(.footnote.weight(.heavy)).foregroundStyle(Color.primary).frame(width: 26, height: 26).background(Color.primary.opacity(0.16), in: Circle())
            .frame(width: 44, height: 44).contentShape(Rectangle())
    }
    private func hasOptions(_ block: ExploreBlock, _ preferences: ExplorePreferences) -> Bool {
        if preferences.choices(for: block).count > 1 { return true }
        switch block.rows.first {
        case .catalog(let catalog)?: return catalog.supportsCardSize || catalog == .personal
        case .widget(let section)?: return section == .featureLinks || !section.styles.isEmpty || section.supportsLayout || section.supportsItemLimit
        default: return false
        }
    }
    private func detail(_ block: ExploreBlock, _ preferences: ExplorePreferences) -> String? {
        if !block.shelves.isEmpty, surface.groupsLists { return block.rows.count > 1 ? block.shelves.map(\.word).joined(separator: ", ") : "One of MangaBaka's lists" }
        if block.rows.count > 1 { return nil }
        switch block.rows.first {
        case .catalog(.spotlight)?: return "Always first"
        case .catalog(.personal)?:
            let known = Set(DiscoveryFeeds(saved: savedFeeds).items.map(\.id)), count = ExplorePreferences(surface: .reading, saved: savedPins).feeds.filter(known.contains).count
            return count == 0 ? "Picks for you" : "Picks for you and \(count) feed\(count == 1 ? "" : "s")"
        case .catalog(let catalog)?: return catalog.supportsCardSize ? preferences.cardSize(for: catalog).title + " cards" : nil
        case .widget(let section)?: return section.detail
        default: return nil
        }
    }
    private func move(_ index: Int, to destination: Int) { update { $0.arrange(feeds: [], fromOffsets: IndexSet(integer: index), toOffset: destination) } }
    private func update(_ change: (inout ExplorePreferences) -> Void) {
        var value = preferences; change(&value)
        withAnimation(AppMotion.content(reduceMotion)) { saved = value.saved }
    }
}

private extension ExploreSurface {
    /// What a part of the page is called where the page is arranged.
    func title(_ block: ExploreBlock) -> String {
        guard block.rows.count > 1 else { return block.rows.first.map(title) ?? "" }
        return block.shelves.isEmpty ? "Formats and genres" : "Lists"
    }
}
private extension ExploreBlock {
    var symbol: String {
        if rows.count > 1, !shelves.isEmpty { return "rectangle.stack" }
        switch rows.first {
        case .widget(let section)?: return section.symbol
        case .catalog(let row)?:
            switch row {
            case .spotlight: return "photo"
            case .animeFormats, .formats: return "square.grid.2x2"
            case .topTen: return "list.number"
            case .seasonal: return "calendar"
            case .previousSeason: return "clock.arrow.circlepath"
            case .upcoming: return "sunrise"
            case .topAnime, .topReading: return "star"
            case .trending, .readingTrending: return "flame"
            case .animeGenres, .genres: return "tag"
            case .studios: return "building.2"
            case .stacks: return "square.stack.3d.up"
            case .yourReading: return "puzzlepiece.extension"
            case .personal: return "sparkles"
            case .rising: return "chart.line.uptrend.xyaxis"
            case .popular: return "heart"
            case .gems: return "diamond"
            case .newReleases, .recentlyAdded: return "clock"
            }
        default: return "square"
        }
    }
}

/// The choices of one part of a page: which lists are its tabs, the size of its
/// cards, the feeds inside For you, or how a widget looks.
private struct ExploreRowOptions: View {
    let surface: ExploreSurface
    let block: ExploreBlock
    @AppStorage private var saved: String
    init(surface: ExploreSurface, block: ExploreBlock) {
        self.surface = surface; self.block = block; _saved = AppStorage(wrappedValue: "", surface.storageKey)
    }
    private var preferences: ExplorePreferences { ExplorePreferences(surface: surface, saved: saved) }
    var body: some View {
        switch block.rows.first {
        case .widget(let section)?: ExploreWidgetOptionsPage(surface: surface, section: section)
        case .catalog(.personal)?: DiscoveryFeedPinPicker(place: .explore)
        case .catalog(let catalog)? where catalog.supportsCardSize: size(catalog)
        default: ExploreBlockChoices(surface: surface, start: preferences.choices(for: block), title: surface.title(block), moves: !block.shelves.isEmpty)
        }
    }
    private func size(_ catalog: ExploreCatalogRow) -> some View {
        Form {
            Section("Card size") {
                Picker("Card size", selection: Binding(get: { preferences.cardSize(for: catalog) }, set: { size in
                    var value = preferences; value.setCardSize(size, for: catalog); saved = value.saved
                })) { ForEach(ExploreCollectionSize.allCases) { Text($0.title).tag($0) } }
                    .pickerStyle(.segmented).accessibilityIdentifier("explore-card-size-" + catalog.rawValue)
            }
        }.navigationTitle(surface.title(block)).navigationBarTitleDisplayMode(.inline)
    }
}

/// Which lists are tabs, and their order.
private struct ExploreBlockChoices: View {
    let surface: ExploreSurface
    let title: String
    let moves: Bool
    @AppStorage private var saved: String
    /// The rows this page is about. Turning one off doesn't take it out of here.
    @State private var members: Set<ExploreRow>
    init(surface: ExploreSurface, start: [ExploreRow], title: String, moves: Bool) {
        self.surface = surface; self.title = title; self.moves = moves
        _saved = AppStorage(wrappedValue: "", surface.storageKey); _members = State(initialValue: Set(start))
    }
    private var preferences: ExplorePreferences { ExplorePreferences(surface: surface, saved: saved) }
    var body: some View {
        let preferences = self.preferences, rows = preferences.order.filter(members.contains)
        List {
            Section {
                ForEach(rows) { row in
                    Toggle(surface.title(row), isOn: Binding(get: { !preferences.hidden.contains(row) }, set: { shown in
                        update { if shown { $0.turnOn([row]) } else { $0.setVisible(row, false) } }
                    })).tint(Theme.accent).accessibilityIdentifier("explore-list-" + row.id)
                }.onMove { offsets, destination in update { $0.arrange(rows, fromOffsets: offsets, toOffset: destination) } }
                    .moveDisabled(!moves)
            } footer: { if moves { Text("Hold a list and drag to change the order of the tabs.") } }
        }.navigationTitle(title).navigationBarTitleDisplayMode(.inline)
    }
    private func update(_ change: (inout ExplorePreferences) -> Void) { var value = preferences; change(&value); saved = value.saved }
}

/// One widget's look on this Explore layout, separate from Home's.
private struct ExploreWidgetOptionsPage: View {
    let surface: ExploreSurface
    let section: HomeSection
    @AppStorage private var saved: String
    init(surface: ExploreSurface, section: HomeSection) {
        self.surface = surface; self.section = section; _saved = AppStorage(wrappedValue: "", surface.storageKey)
    }
    var body: some View {
        let options = ExplorePreferences(surface: surface, saved: saved).widgetOptions.saved
        Form {
            Section { HomeWidgetLivePreview(slot: .section(section), saved: options).listRowBackground(Theme.background) }
            HomeWidgetOptions(slot: .section(section), saved: Binding(get: { options }, set: { json in
                var value = ExplorePreferences(surface: surface, saved: saved)
                value.widgetOptions = HomePreferences(saved: json); saved = value.saved
            }), offersWidth: false)
        }.navigationTitle(section.title).navigationBarTitleDisplayMode(.inline)
    }
}

/// Catalog rows and widgets in the one saved order of a page.
/// On the anime and the manga page the picture stands above them, and lists next
/// to each other share one place.
struct ExploreRows<Controls: View, Content: View>: View {
    let surface: ExploreSurface
    @AppStorage private var saved: String
    @Environment(\.exploreWidgetActivation) private var activationID
    let refreshID: Int
    let widgetInset: CGFloat
    let controls: () -> Controls
    let content: ([ExploreCatalogRow]) -> Content
    @AppStorage(DiscoveryFeeds.storageKey) private var savedFeeds = ""
    @State private var editor: DiscoveryFeedEditorRequest?
    @State private var width: CGFloat = 0
    /// `controls` stand right under the picture, after a season countdown that is one line there.
    init(surface: ExploreSurface, refreshID: Int, widgetInset: CGFloat = 0,
         @ViewBuilder controls: @escaping () -> Controls, @ViewBuilder content: @escaping ([ExploreCatalogRow]) -> Content) {
        self.surface = surface; self.refreshID = refreshID; self.widgetInset = widgetInset
        self.controls = controls; self.content = content
        _saved = AppStorage(wrappedValue: "", surface.storageKey)
    }
    private var preferences: ExplorePreferences { ExplorePreferences(surface: surface, saved: saved) }
    private var widgetOptions: Binding<String> {
        Binding(get: { preferences.widgetOptions.saved }, set: { json in update { $0.widgetOptions = HomePreferences(saved: json) } })
    }
    /// Feeds with a row of their own.
    private func known(_ feeds: DiscoveryFeeds) -> Set<UUID> { surface.feedsInForYou ? [] : Set(feeds.items.map(\.id)) }
    private func blocks(_ preferences: ExplorePreferences, _ feeds: DiscoveryFeeds) -> [ExploreBlock] {
        preferences.arranged(feeds: known(feeds))
    }
    var body: some View {
        let feeds = DiscoveryFeeds(saved: savedFeeds), preferences = self.preferences
        let blocks = self.blocks(preferences, feeds)
        let leads = blocks.first?.rows == [.widget(.seasonCountdown)] && preferences.widgetOptions.layout(for: .seasonCountdown) == .compact
        let spacing: CGFloat = surface.hasPicture || surface.isPhone ? Spotlight.gap : 26
        Group {
            // iPhone's reading page is a few rows, so they all stay laid out. A lazy stack kept
            // adding and dropping the genres at the edge of the screen on iPad, and the app froze.
            if surface == .phoneReading { VStack(alignment: .leading, spacing: spacing) { rows(blocks, leads: leads, feeds: feeds, preferences: preferences) } }
            else { LazyVStack(alignment: .leading, spacing: spacing) { rows(blocks, leads: leads, feeds: feeds, preferences: preferences) } }
        }.onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
            .discoveryFeedEditor($editor)
    }
    @ViewBuilder private func rows(_ blocks: [ExploreBlock], leads: Bool, feeds: DiscoveryFeeds, preferences: ExplorePreferences) -> some View {
        if surface.hasPicture {
            VStack(alignment: .leading, spacing: 22) {
                if leads, let block = blocks.first { row(block, feeds: feeds, preferences: preferences, blocks: blocks) }
                controls()
            }
        }
        ForEach(leads ? Array(blocks.dropFirst()) : blocks) { block in row(block, feeds: feeds, preferences: preferences, blocks: blocks) }
        if preferences.visible.isEmpty {
            ContentUnavailableView("Nothing on this page", systemImage: "rectangle.stack",
                description: Text("Open Explore options and turn on what you want to see."))
                .accessibilityIdentifier("explore-empty-layout")
        }
    }
    private func row(_ block: ExploreBlock, feeds: DiscoveryFeeds, preferences: ExplorePreferences, blocks: [ExploreBlock]) -> some View {
        let feedID = block.rows.first?.feedID
        return blockContent(block, feeds: feeds, preferences: preferences).contextMenu {
            if let feedID, let feed = feeds[feedID] {
                DiscoveryFeedMenu(feed: feed) { editor = .edit(feed) }
                Divider()
            }
            ForEach(block.rows) { row in
                if case .catalog(let catalog) = row, catalog.supportsCardSize {
                    Picker(surface.hasPicture ? "Size" : "Card size", selection: Binding(get: { preferences.cardSize(for: catalog) }, set: { size in update { $0.setCardSize(size, for: catalog) } })) {
                        ForEach(ExploreCollectionSize.allCases) { size in Text(size.title).tag(size) }
                    }
                }
            }
            Button("Move up", systemImage: "arrow.up") { move(block, by: -1) }.disabled(blocks.first == block)
            Button("Move down", systemImage: "arrow.down") { move(block, by: 1) }.disabled(blocks.last == block)
            if let feedID {
                Button("Unpin feed", systemImage: "pin.slash") { DiscoveryFeedPins.setExplore(feedID, false) }
            } else if block.rows.count > 1 {
                Menu("Hide", systemImage: "eye.slash") {
                    ForEach(block.rows) { row in Button(surface.title(row)) { update { $0.setVisible(row, false) } } }
                }
            } else {
                Button("Hide row", systemImage: "eye.slash") { update { value in block.rows.forEach { value.setVisible($0, false) } } }
            }
        }.accessibilityIdentifier(ifPresent: feedID == nil ? "explore-row-" + block.id : nil)
    }
    @ViewBuilder private func blockContent(_ block: ExploreBlock, feeds: DiscoveryFeeds, preferences: ExplorePreferences) -> some View {
        switch block.rows.first {
        case .catalog(let first)?:
            content(block.rows.compactMap { if case .catalog(let row) = $0 { return row }; return nil })
                .environment(\.exploreCollectionSize, preferences.cardSize(for: first))
        case .widget(let section)?:
            HomeWidgetContent(section: section, saved: widgetOptions, refreshID: refreshID, activationID: activationID)
                // Widgets fit the width they get; artwork keeps Explore's own size.
                .environment(\.homeVisuals, HomeVisualMetrics(availableWidth: max(0, width - widgetInset * 2)))
                .environment(\.homeShelfInset, widgetInset)
                .padding(.horizontal, widgetInset)
        case .feed(let id)?:
            if let feed = feeds[id] { DiscoveryFeedSection(feed: feed, inset: widgetInset, hostMenu: true) }
        case nil: EmptyView()
        }
    }
    private func move(_ block: ExploreBlock, by offset: Int) {
        let known = self.known(DiscoveryFeeds(saved: savedFeeds)), paged = surface.groupsLists
        update { value in
            if paged { value.move(block, by: offset, feeds: known) } else if let row = block.rows.first { value.move(row, by: offset) }
        }
    }
    private func update(_ change: (inout ExplorePreferences) -> Void) { var value = preferences; change(&value); saved = value.saved }
}
extension ExploreRows where Controls == EmptyView {
    init(surface: ExploreSurface, refreshID: Int, widgetInset: CGFloat = 0, @ViewBuilder content: @escaping ([ExploreCatalogRow]) -> Content) {
        self.init(surface: surface, refreshID: refreshID, widgetInset: widgetInset, controls: { EmptyView() }, content: content)
    }
}

private struct ExploreWidgetActivationKey: EnvironmentKey { static let defaultValue = 0 }
private struct ExploreCollectionSizeKey: EnvironmentKey { static let defaultValue = ExploreCollectionSize.small }
extension EnvironmentValues {
    var exploreCollectionSize: ExploreCollectionSize {
        get { self[ExploreCollectionSizeKey.self] }
        set { self[ExploreCollectionSizeKey.self] = newValue }
    }
}
extension EnvironmentValues {
    var exploreWidgetActivation: Int { get { self[ExploreWidgetActivationKey.self] } set { self[ExploreWidgetActivationKey.self] = newValue } }
}

/// Shared stores are loaded once per Explore page, even when several widgets use them.
struct ExploreWidgetSupport: ViewModifier {
    let surface: ExploreSurface
    let refreshID: Int
    @AppStorage private var saved: String
    @AppStorage(HomeArtworkSize.storageKey) private var artworkSize = HomeArtworkSize.large.rawValue
    @EnvironmentObject private var anime: AppStore
    @EnvironmentObject private var books: MangaBakaStore
    @EnvironmentObject private var reading: MangaReadingStore
    @EnvironmentObject private var links: MangaSourceLinkStore
    @EnvironmentObject private var extensions: MangaExtensionStore
    @EnvironmentObject private var week: WeeklyScheduleStore
    @EnvironmentObject private var dubs: ExploreDubStore
    @Environment(\.scenePhase) private var scene
    @State private var width: CGFloat = 380
    @State private var activation = 0
    @State private var appeared = false
    init(surface: ExploreSurface, refreshID: Int) { self.surface = surface; self.refreshID = refreshID; _saved = AppStorage(wrappedValue: "", surface.storageKey) }
    private var hasWidgets: Bool { ExplorePreferences(surface: surface, saved: saved).hasWidgets }
    func body(content: Content) -> some View {
        content.environment(\.homeVisuals, HomeVisualMetrics(isPad: !PhoneDesign.isOn,
                    availableWidth: max(0, min(width, 1180) - 40), artworkSize: HomeArtworkSize(rawValue: artworkSize) ?? .large))
            .environment(\.exploreWidgetActivation, activation)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
            .onAppear { if appeared { activation += 1 }; appeared = true }
            .onChange(of: scene) { previous, current in if current == .active && previous != .active { activation += 1 } }
            .task(id: "\(hasWidgets)-\(books.connected)-\(books.connectionID)-\(books.revision)") {
                guard hasWidgets else { return }
                await reading.load(); await links.load()
                if !reading.state.records.isEmpty { await extensions.load() }
                if books.connected { await books.loadLibrary(state: nil) }
                await anime.refreshLibraryIfNeeded()
            }
            .task(id: refreshID) {
                guard hasWidgets, refreshID > 0 else { return }
                async let shows: Void = refreshAnime()
                async let titles: Void = refreshBooks()
                async let releases: Void = refreshWeek()
                _ = await (shows, titles, releases)
            }
    }
    private func refreshAnime() async { if anime.isSignedIn { await anime.reloadLibrary() } }
    private func refreshBooks() async { if books.connected { await books.loadLibrary(state: nil, refresh: true) } }
    private func refreshWeek() async {
        let rows = ExplorePreferences(surface: surface, saved: saved).visible
        guard anime.isSignedIn, rows.contains(.widget(.weekly)) || rows.contains(.widget(.today)) else { return }
        async let original: Void = week.load(in: ScheduleWeek(containing: ScheduleClock.now, firstWeekday: 1).window, using: anime.aniList, refresh: true)
        async let dubbed: Void = dubs.load(using: anime.dubs, refresh: true)
        _ = await (original, dubbed)
    }
}
