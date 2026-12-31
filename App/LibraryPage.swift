import SwiftUI
import AnimeCore

// What every part of My Library stands on: the page, the round buttons over
// its covers, and what the parts keep while one makes way for another.

/// Something the controls were asked for that happens on the page, once they closed.
enum LibraryRequest: Equatable {
    case sync, torBox, settings, connectReading, history, sources
    /// Local answers these itself.
    case categories, checkList, migrate, importLibrary, exportLibrary
}

/// The open controls, the search, and the list each part shows.
@MainActor final class LibraryPageState: ObservableObject {
    @Published var controls = false
    @Published var request: LibraryRequest?
    /// Handed to `request` when the controls have closed.
    var pending: LibraryRequest?
    @Published var query = ""
    @Published var searching = false
    @Published var anime = LibraryStatus(rawValue: LibraryScope.anime.openingStatus()) ?? .watching
    /// A MangaBaka state.
    @Published var reading = LibraryScope.reading.openingStatus()
    /// Local's list in Grid and on its own page: a category, or empty for the first.
    @Published var saved = ""
    /// Whether a search looks through every list of Anime or Manga & Novels. Nil until a list is tapped or "Look in all" is.
    @Published var wide: Bool?
    /// One list opened from its shelf, on iPhone.
    let isList: Bool
    init() { isList = false }
    init(section: LibrarySection, list: String, query: String) {
        isList = true; self.query = query
        switch section {
        case .anime: anime = LibraryStatus(rawValue: list) ?? .watching
        case .written: reading = list
        case .saved: saved = list
        }
    }
    /// A search goes through all of a part, except on one list's own page.
    func looksEverywhere(_ style: LibraryStyle) -> Bool { !query.isEmpty && (wide ?? (style != .list)) }
    func endSearch() {
        if !query.isEmpty { query = "" }
        if searching { searching = false }
    }
    func ask(_ request: LibraryRequest) { pending = request; controls = false }
}

/// Lifts what floats at the bottom of the screen while My Library's bar is there.
@MainActor final class LibraryBarPresence: ObservableObject {
    static let shared = LibraryBarPresence()
    @Published private(set) var shown = false
    private var pages = Set<UUID>()
    func set(_ visible: Bool, page: UUID) {
        if visible { pages.insert(page) } else { pages.remove(page) }
        if shown != !pages.isEmpty { shown = !pages.isEmpty }
    }
}

/// "Select" among the page's buttons, or "Done" while selecting.
struct LibrarySelecting { let title: String; var active = false; let action: () -> Void }

struct LibraryPage<Content: View, Bar: View>: View {
    @ObservedObject var page: LibraryPageState
    /// Whose layout and covers across the view button changes.
    let collection: SeriesCollection
    /// Covers begin at the very top of the screen, under the buttons.
    let startsWithCovers: Bool
    let identifier: String
    /// The list being shown. Another one starts at its own top.
    let list: String
    let lists: LibraryLists
    var selecting: LibrarySelecting? = nil
    /// The list is being synced without a pull.
    var loading = false
    var refresh: (@MainActor () async -> Void)? = nil
    @ViewBuilder let content: (SpotlightViewport) -> Content
    @ViewBuilder let bar: () -> Bar
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.libraryStyle) private var style
    @AppStorage(LibraryMarksLook.storageKey) private var marks = ""
    @AppStorage(LibraryGridLook.countKey) private var gridCount = true
    @AppStorage(LibraryGridLook.titlesKey) private var gridTitles = true
    @AppStorage(LibraryGridLook.marksKey) private var gridMarks = true
    @State private var refreshing = false
    @State private var id = UUID()

    var body: some View {
        Group {
            switch style {
            case .wall: wall
            case .shelves: shelves
            case .list: onePage
            case .grid: cards
            }
        }.environment(\.libraryMarks, LibraryMarksLook(saved: marks)).environment(\.libraryGridLook, LibraryGridLook(count: gridCount, titles: gridTitles, marks: gridMarks)).modifier(LibraryEntryPage())
    }

    // MARK: iPhone

    private var shelves: some View {
        GeometryReader { geometry in
            scroll(SpotlightViewport(geometry)).libraryRefreshStatus()
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { bar() }
        .safeAreaInset(edge: .top, spacing: 0) { PhoneLibraryHeader(refreshing: refreshing || loading, selecting: selecting) { page.controls = true } }
        .background(Theme.background.ignoresSafeArea())
        .navigationTitle("My Library").navigationBarTitleDisplayMode(.inline).toolbar(.hidden, for: .navigationBar)
    }
    private var onePage: some View {
        GeometryReader { geometry in
            ZStack { scroll(SpotlightViewport(geometry)).id(list).transition(.opacity) }
                .animation(AppMotion.catalogSwitch(reduceMotion), value: list).libraryRefreshStatus()
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { bar() }
        .background(Theme.background.ignoresSafeArea())
        .navigationTitle(lists.title).navigationBarTitleDisplayMode(.inline).toolbar(.visible, for: .navigationBar)
        .searchable(text: $page.query, placement: .navigationBarDrawer(displayMode: .always), prompt: L("Search in \(lists.title)"))
        .toolbarTitleMenu {
            ForEach(lists.choices) { choice in
                Button { lists.choose(choice.id) } label: {
                    Text(choice.title)
                    if let count = choice.count { Text(count == 1 ? "1 title" : "\(count) titles") }
                    if choice.id == lists.chosen { Image(systemName: "checkmark") }
                }
            }
        }
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                if let selecting { Button(selecting.title, action: selecting.action).accessibilityIdentifier("saved-series-select") }
                LibraryViewMenu(collection)
                Button("Library options", systemImage: "slider.horizontal.3") { page.controls = true }.accessibilityIdentifier("library-controls")
            }
        }
    }

    // MARK: Grid

    private var cards: some View {
        GeometryReader { geometry in
            ZStack { scroll(SpotlightViewport(geometry)).id(list).transition(.opacity) }
                .animation(AppMotion.catalogSwitch(reduceMotion), value: list).libraryRefreshStatus()
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { bar() }
        .safeAreaInset(edge: .top, spacing: 0) { LibraryGridHeader(page: page, lists: lists, refreshing: refreshing || loading, selecting: selecting) }
        .background(Theme.background.ignoresSafeArea())
        .navigationTitle("My Library").navigationBarTitleDisplayMode(.inline).toolbar(.hidden, for: .navigationBar)
    }

    // MARK: iPad

    private var wall: some View {
        GeometryReader { geometry in
            let viewport = SpotlightViewport(geometry)
            ZStack(alignment: .top) {
                ZStack { scroll(viewport).id(list).transition(.opacity) }
                    .animation(AppMotion.catalogSwitch(reduceMotion), value: list)
                    .libraryRefreshStatus()
                    .safeAreaInset(edge: .bottom, spacing: 0) { bar() }
                header(viewport)
                // The wall stays bright and live above the controls; a tap on it closes them.
                if page.controls { Color.black.opacity(0.001).ignoresSafeArea().onTapGesture { page.controls = false }.accessibilityHidden(true) }
            }
        }
        .background(Theme.background.ignoresSafeArea())
        .navigationTitle("My Library").navigationBarTitleDisplayMode(.inline).toolbar(.hidden, for: .navigationBar)
        .onAppear { LibraryBarPresence.shared.set(true, page: id) }
        .onDisappear { LibraryBarPresence.shared.set(false, page: id) }
    }
    @ViewBuilder private func scroll(_ viewport: SpotlightViewport) -> some View {
        let page = ScrollView {
            // Not lazy: only the wall or list inside is. A lazy grid in a lazy stack
            // can come out blank after more titles load.
            VStack(alignment: .leading, spacing: 0) {
                if style == .shelves { PhoneLibraryTop(page: self.page, lists: lists) }
                content(viewport)
            }
                .frame(width: viewport.width > 0 ? viewport.width : nil, alignment: .topLeading)
                .padding(.top, style == .wall ? (startsWithCovers ? -viewport.top : Spotlight.header) : 0)
                .padding(.bottom, 18)
        }
        .scrollIndicators(style == .wall && startsWithCovers ? .hidden : .automatic).scrollDismissesKeyboard(.interactively)
        .environment(\.keepsArtwork, true).accessibilityIdentifier(identifier)
        if let refresh {
            page.refreshable {
                refreshing = true
                // Switching to another list takes this scroll view away; the refresh goes on.
                await Task { await refresh() }.value
                refreshing = false
            }
        } else { page }
    }
    @ViewBuilder private func header(_ viewport: SpotlightViewport) -> some View {
        if startsWithCovers {
            LibraryCoverHeader(refreshing: refreshing || loading, selecting: selecting) { page.controls = true }
        } else {
            SpotlightHeader(onPicture: false, fill: Theme.background, refreshing: refreshing || loading) {
                SpotlightHeaderTitle(title: L("My Library"))
            } actions: {
                if let selecting {
                    Button(selecting.title, action: selecting.action).font(.body.weight(.semibold)).foregroundStyle(Theme.accent)
                        .frame(minWidth: 44, minHeight: 44).padding(.horizontal, 6).accessibilityIdentifier("saved-series-select")
                }
                Button { page.controls = true } label: { SpotlightHeaderIcon(symbol: "slider.horizontal.3") }
                    .buttonStyle(.plain).accessibilityLabel("Library options").accessibilityIdentifier("library-controls")
            }
        }
    }
}

private struct LibraryMarksKey: EnvironmentKey { static let defaultValue = LibraryMarksLook.cover }
extension EnvironmentValues {
    var libraryMarks: LibraryMarksLook { get { self[LibraryMarksKey.self] } set { self[LibraryMarksKey.self] = newValue } }
}

/// List or covers, and how many go across, one tap away on a list's own page.
struct LibraryViewMenu: View {
    private var layout: SeriesLayoutChoice
    private var density: SeriesGridDensity
    @ObservedObject private var widths = SeriesGridWidths.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    init(_ collection: SeriesCollection) { layout = SeriesLayoutChoice(collection); density = SeriesGridDensity(collection) }
    var body: some View {
        Menu {
            Section {
                MenuChoice(title: L("List"), selected: !layout.isGrid) { change { layout.mode = .list } }.accessibilityIdentifier("library-view-list")
                MenuChoice(title: L("Covers"), selected: layout.isGrid) { change { layout.mode = .grid } }.accessibilityIdentifier("library-view-grid")
            }
            Section("Covers across") {
                MenuChoice(title: L("Automatic"), selected: layout.isGrid && density.preferred == 0) { across(0) }.accessibilityIdentifier("library-view-option-0")
                ForEach(Array(density.choices(width: widths.widths[density.collection])), id: \.self) { count in
                    MenuChoice(title: L("\(count) across"), selected: layout.isGrid && density.preferred == count) { across(count) }.accessibilityIdentifier("library-view-option-\(count)")
                }
            }
        } label: { Image(systemName: layout.isGrid ? "square.grid.2x2" : "list.bullet") }
            .accessibilityLabel("View").accessibilityValue(layout.isGrid ? "Covers, \(density.label)" : "List").accessibilityIdentifier("library-view")
    }
    private func across(_ count: Int) { change { density.set(count); layout.mode = .grid } }
    private func change(_ action: () -> Void) { withAnimation(.snappy(duration: reduceMotion ? 0.12 : 0.28), action) }
}

/// Dark round buttons that stay readable on any cover, and a shade that keeps
/// the status bar readable. Between the buttons, covers can still be tapped.
private struct LibraryCoverHeader: View {
    let refreshing: Bool
    let selecting: LibrarySelecting?
    let controls: () -> Void
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        HStack(spacing: 10) {
            PageCloseButton(onArtwork: true)
            AccountSwitcherButton().foregroundStyle(.white).background { glass(Circle()) }
            Spacer(minLength: 0)
            if refreshing {
                ProgressView().tint(.white).frame(width: 44, height: 44).background { glass(Circle()) }
                    .accessibilityLabel("Refreshing").transition(.scale.combined(with: .opacity))
            }
            if let selecting {
                Button(action: selecting.action) {
                    Text(selecting.title).font(.callout.weight(.semibold)).foregroundStyle(.white).lineLimit(1).fixedSize()
                        .padding(.horizontal, 17).frame(minWidth: 44, minHeight: 44).background { glass(Capsule()) }.contentShape(Capsule())
                }.buttonStyle(.plain).accessibilityIdentifier("saved-series-select")
            }
            Button(action: controls) { SpotlightRound(symbol: "slider.horizontal.3", size: 44, onArtwork: true) }
                .buttonStyle(.plain).accessibilityLabel("Library options").accessibilityIdentifier("library-controls")
        }
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .padding(.horizontal, 16).frame(minHeight: Spotlight.header)
        .background(alignment: .top) { shade.ignoresSafeArea(edges: .top) }
        .animation(.easeOut(duration: 0.2), value: refreshing)
        .accessibilityElement(children: .contain).accessibilityLabel("My Library")
    }
    private func glass(_ shape: some InsettableShape) -> some View {
        SpotlightGlass(shape: shape)
    }
    private var shade: some View {
        let color = scheme == .dark ? Color.black : Theme.background
        return Color.clear.overlay(alignment: .top) {
            LinearGradient(stops: [.init(color: color.opacity(scheme == .dark ? 0.78 : 0.9), location: 0),
                                   .init(color: color.opacity(scheme == .dark ? 0.52 : 0.6), location: 0.42), .init(color: color.opacity(0), location: 1)],
                           startPoint: .top, endPoint: .bottom).frame(height: 132)
        }.allowsHitTesting(false).accessibilityHidden(true)
    }
}

// MARK: Around the wall

/// Lines, notices and lists that aren't covers keep to the page's margins.
struct LibraryColumn<Content: View>: View {
    var alignment = HorizontalAlignment.leading
    @ViewBuilder let content: () -> Content
    var body: some View {
        VStack(alignment: alignment, spacing: 14) { content() }
            .padding(.horizontal, Spotlight.margin).frame(maxWidth: 1040).frame(maxWidth: .infinity)
    }
}

/// An empty list, with something to do about it.
struct LibraryEmpty<Actions: View>: View {
    let title: String
    let symbol: String
    let detail: String
    @ViewBuilder let actions: () -> Actions
    var body: some View {
        ContentUnavailableView {
            Label(title, systemImage: symbol)
        } description: { Text(detail) } actions: { actions() }
            .frame(maxWidth: 520).frame(maxWidth: .infinity).padding(.horizontal, Spotlight.margin).padding(.vertical, 60)
    }
}

/// The last lines of a list: what is still loading, when it was last synced,
/// and who the data is from.
struct LibraryFootnotes<Content: View>: View {
    @ViewBuilder let content: () -> Content
    var body: some View {
        VStack(spacing: 10) { content() }.font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
            .padding(.horizontal, 28).padding(.top, 22).padding(.bottom, 8).frame(maxWidth: 640).frame(maxWidth: .infinity)
    }
}
