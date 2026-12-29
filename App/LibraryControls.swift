import SwiftUI
import AnimeCore

// The sliders button's sheet, the same for the iPhone's and iPad's layout and in
// the style of Explore options: the layout first, then covers, order and the
// tools of one part of My Library. It covers the lower part of the screen, so
// every change shows on the page above it at once.

struct LibraryControls: View {
    @ObservedObject var page: LibraryPageState
    let section: LibrarySection
    /// The library's window is iPad-wide; the sheet itself may not be.
    let regular: Bool
    @State private var detent = Self.half
    @AppStorage(LibraryLook.storageKey) private var look = ""
    static let half = PresentationDetent.fraction(0.74)
    private var shelves: Bool { PhoneDesign.shelves(look) }
    private var grid: Bool { PhoneDesign.library(look) == .grid }

    var body: some View {
        AppNavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 28) {
                    LibraryLayoutControl(page: page)
                    if grid { LibraryGridColumnsControl(collection: section.collection, regular: regular) }
                    else {
                        LibraryColumnsControl(collection: section.collection, regular: regular, detail: shelves
                            ? "For the lists in \(section.title), opened with See all." : "For \(section.title). Each part of My Library keeps its own.")
                    }
                    order
                    if section == .saved { SavedFilterControl() }
                    if grid { LibraryGridCoverControl(section: section) }
                    else {
                        LibraryCoverControl(collection: section.collection)
                        if [.all, .anime].contains(section) { LibraryMarksControl() }
                    }
                    LibraryMoreControls(section: section, shelves: shelves, page: page)
                }.id(section).padding(.horizontal, Spotlight.margin).padding(.top, 14).padding(.bottom, 34)
                    .frame(maxWidth: 700).frame(maxWidth: .infinity)
            }
            // Before the header joins it, so the header's button keeps its own name.
            .accessibilityIdentifier("library-controls-page")
            .safeAreaInset(edge: .top, spacing: 0) {
                EditSheetHeader(title: "Library options", fill: Theme.surface, identifier: "library-controls-done") { page.controls = false }
                    .frame(maxWidth: 700).frame(maxWidth: .infinity).background(Theme.surface)
            }
            .background(Theme.surface.ignoresSafeArea())
            .navigationTitle("Library options").navigationBarTitleDisplayMode(.inline).toolbar(.hidden, for: .navigationBar)
        }
        .presentationDetents([Self.half, .large], selection: $detent).presentationDragIndicator(.visible).presentationCornerRadius(32)
        .presentationBackgroundInteraction(.enabled(upThrough: Self.half)).presentationContentInteraction(.scrolls)
        .presentationBackground(Theme.surface)
    }
    @ViewBuilder private var order: some View {
        switch section {
        case .all: ReadingOrderControl(scope: .combined)
        case .anime: AnimeOrderControl()
        case .written: ReadingOrderControl(scope: .reading)
        case .saved: SavedOrderControl()
        }
    }
}

extension LibrarySection {
    /// Where this part keeps its own layout, covers per row and cover details.
    var collection: SeriesCollection {
        switch self { case .all: return .libraryAll; case .anime: return .libraryAnime; case .written: return .libraryReading; case .saved: return .saved }
    }
}

// MARK: Parts

/// A button in a sheet that scrolls. On iOS 18 a normal button there also fires
/// when a finger that lands on it scrolls the sheet, so this one waits for a
/// real tap: a finger that moves is scrolling.
struct SheetTapStyle: PrimitiveButtonStyle {
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(enabled ? 1 : 0.4)
            .onTapGesture { if enabled { configuration.trigger() } }
            .accessibilityElement(children: .combine).accessibilityAddTraits(.isButton)
            .accessibilityAction { if enabled { configuration.trigger() } }
    }
}

/// The same for a button that keeps a system look, such as `.borderedProminent`:
/// the button is drawn and read aloud as usual, and a clear layer takes the tap.
struct SheetTap<Look: PrimitiveButtonStyle>: PrimitiveButtonStyle {
    let look: Look
    @Environment(\.isEnabled) private var enabled
    init(_ look: Look) { self.look = look }
    func makeBody(configuration: Configuration) -> some View {
        Button(configuration).buttonStyle(look).overlay {
            if enabled {
                Color.clear.contentShape(Rectangle()).onTapGesture { configuration.trigger() }.accessibilityHidden(true)
            }
        }
    }
}

/// A heading, sometimes with a link beside it, over the choices it names.
struct ControlsGroup<Link: View, Content: View>: View {
    let title: String
    var detail: String? = nil
    @ViewBuilder let link: () -> Link
    @ViewBuilder let content: () -> Content
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(title).wideText(21).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                link()
            }.frame(minHeight: 36)
            if let detail { Text(detail).font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true).padding(.bottom, 6) }
            content()
        }
    }
}
extension ControlsGroup where Link == EmptyView {
    init(title: String, detail: String? = nil, @ViewBuilder content: @escaping () -> Content) { self.init(title: title, detail: detail, link: { EmptyView() }, content: content) }
}

private struct ControlsLink: View {
    let title: String
    let symbol: String
    var body: some View {
        Label(title, systemImage: symbol).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accent).lineLimit(1).fixedSize()
            .frame(minHeight: 44).contentShape(Rectangle())
    }
}

/// One choice. Several can be on where it shows a check mark.
struct ControlsChip: View {
    let title: String
    var count: Int? = nil
    let selected: Bool
    var checks = false
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if checks && selected { Image(systemName: "checkmark").font(.footnote.weight(.bold)).accessibilityHidden(true) }
                Text(title)
                if let count { Text(count, format: .number.grouping(.never)).fontWeight(.regular).opacity(0.62) }
            }
            .font(.subheadline.weight(.semibold)).lineLimit(1).foregroundStyle(selected ? Theme.onAccent : Color.primary)
            .padding(.horizontal, 15).frame(minHeight: 44)
            .background(selected ? Theme.accent : Color.primary.opacity(0.085), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }.buttonStyle(SheetTapStyle()).accessibilityLabel(title).accessibilityValue(count.map { "\($0)" } ?? "").accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// A row as in Explore options: its name, what it is set to, and where it leads.
private struct ControlsRow: View {
    let title: String
    var value: String? = nil
    var body: some View {
        HStack(spacing: 10) {
            Text(title).foregroundStyle(Color.primary).multilineTextAlignment(.leading)
            Spacer(minLength: 8)
            if let value { Text(value).fontWeight(.regular).foregroundStyle(.secondary).lineLimit(1) }
            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary).accessibilityHidden(true)
        }.optionRow().contentShape(Rectangle())
    }
}

// MARK: Layout

/// The iPhone's shelves, iPad's wall of covers or the grid, on either device. The page
/// behind the sheet changes at once.
private struct LibraryLayoutControl: View {
    let page: LibraryPageState
    @AppStorage(LibraryLook.storageKey) private var look = ""
    var body: some View {
        ControlsGroup(title: "Layout") {
            HStack(spacing: 9) {
                tile("Shelves", "A row per list", .shelves).accessibilityIdentifier("library-look-shelves")
                tile("Wall", "Edge to edge", .wall).accessibilityIdentifier("library-look-wall")
                tile("Grid", "Big covers", .grid).accessibilityIdentifier("library-look-grid")
            }
        }.sensoryFeedback(.selection, trigger: look)
    }
    private func tile(_ title: String, _ detail: String, _ value: LibraryLook) -> some View {
        let selected = PhoneDesign.library(look) == value
        return Button {
            guard !selected else { return }
            page.endSearch(); look = value.rawValue
        } label: {
            VStack(spacing: 10) {
                LibraryLayoutPicture(look: value).frame(height: 52)
                VStack(spacing: 1) {
                    Text(title).font(.callout.weight(.bold))
                    Text(detail).font(.footnote).opacity(0.72)
                }.lineLimit(1).minimumScaleFactor(0.8)
            }
            .foregroundStyle(selected ? Theme.onAccent : Color.primary)
            .padding(.vertical, 14).padding(.horizontal, 8).frame(maxWidth: .infinity)
            .background(selected ? Theme.accent : Color.primary.opacity(0.085), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }.buttonStyle(SheetTapStyle()).dynamicTypeSize(...DynamicTypeSize.accessibility1)
            .accessibilityLabel(title + " layout, " + detail).accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Rows of covers with a line of words over each, covers side by side, or four rounded ones.
private struct LibraryLayoutPicture: View {
    let look: LibraryLook
    var body: some View {
        if look == .grid {
            VStack(spacing: 4) {
                ForEach(0..<2, id: \.self) { _ in
                    HStack(spacing: 4) { ForEach(0..<2, id: \.self) { _ in RoundedRectangle(cornerRadius: 5, style: .continuous).frame(width: 21, height: 24) } }
                }
            }.accessibilityHidden(true)
        } else if look == .shelves {
            VStack(alignment: .leading, spacing: 5) {
                ForEach(0..<2, id: \.self) { _ in
                    VStack(alignment: .leading, spacing: 3) {
                        Capsule().frame(width: 18, height: 3).opacity(0.6)
                        HStack(spacing: 3) { ForEach(0..<4, id: \.self) { _ in RoundedRectangle(cornerRadius: 2).frame(width: 11, height: 17) } }
                    }
                }
            }.accessibilityHidden(true)
        } else {
            HStack(spacing: 2) {
                RoundedRectangle(cornerRadius: 2).frame(width: 34, height: 51)
                VStack(spacing: 2) {
                    ForEach(0..<2, id: \.self) { _ in
                        HStack(spacing: 2) { ForEach(0..<2, id: \.self) { _ in RoundedRectangle(cornerRadius: 2).frame(width: 16, height: 24.5) } }
                    }
                }
            }.accessibilityHidden(true)
        }
    }
}

// MARK: Covers per row

/// How many covers stand in a row, or a list instead.
private struct LibraryColumnsControl: View {
    private var layout: SeriesLayoutChoice
    private var density: SeriesGridDensity
    private let collection: SeriesCollection
    private let detail: String
    @ObservedObject private var widths = SeriesGridWidths.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    init(collection: SeriesCollection, regular: Bool, detail: String) {
        self.collection = collection; self.detail = detail
        layout = SeriesLayoutChoice(collection); density = SeriesGridDensity(collection, regular: regular)
    }
    var body: some View {
        ControlsGroup(title: layout.isGrid ? "Covers per row" : "Shown as a list", detail: detail) {
            Button { change { layout.mode = layout.isGrid ? .list : .grid } } label: {
                ControlsLink(title: layout.isGrid ? "Show as a list" : "Show covers", symbol: layout.isGrid ? "list.bullet" : "square.grid.2x2")
            }.buttonStyle(SheetTapStyle()).accessibilityIdentifier("library-layout-switch")
        } content: {
            let counts = [0] + Array(density.choices(width: widths.widths[collection]))
            if counts.count <= 6 { HStack(spacing: 8) { ForEach(counts, id: \.self) { tile($0).frame(maxWidth: .infinity) } } }
            else { MangaBakaFlowLayout(spacing: 8) { ForEach(counts, id: \.self) { tile($0).frame(width: 66) } } }
        }.sensoryFeedback(.selection, trigger: density.preferred).sensoryFeedback(.selection, trigger: layout.mode)
    }
    private func tile(_ count: Int) -> some View {
        let selected = layout.isGrid && density.preferred == count
        return Button { change { if !layout.isGrid { layout.mode = .grid }; density.set(count) } } label: {
            VStack(spacing: 7) {
                if count == 0 { Image(systemName: "square.grid.2x2").font(.system(size: 17, weight: .medium)).frame(height: 24) }
                else { LibraryColumnsPicture(count: count).frame(width: 34, height: 24) }
                Text(count == 0 ? "Auto" : "\(count)").font(.footnote.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.7)
            }
            .foregroundStyle(selected ? Theme.onAccent : Color.primary)
            .frame(maxWidth: .infinity, minHeight: 64)
            .background(selected ? Theme.accent : Color.primary.opacity(0.085), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }.buttonStyle(SheetTapStyle()).dynamicTypeSize(...DynamicTypeSize.accessibility1)
            .accessibilityLabel(count == 0 ? "Automatic covers per row" : "\(count) covers per row")
            .accessibilityAddTraits(selected ? .isSelected : []).accessibilityIdentifier("\(prefix)-column-option-\(count)")
    }
    private var prefix: String {
        switch collection { case .libraryAll: return "combined-library"; case .libraryReading: return "reading-library"; case .saved: return "saved-series"; default: return "library" }
    }
    private func change(_ action: () -> Void) { withAnimation(.snappy(duration: reduceMotion ? 0.12 : 0.32), action) }
}

/// Little covers, as many as the choice puts in a row.
private struct LibraryColumnsPicture: View {
    let count: Int
    var body: some View {
        let rows = count > 3 ? 2 : 1
        VStack(spacing: 2.5) {
            ForEach(0..<rows, id: \.self) { _ in
                HStack(spacing: 2.5) { ForEach(0..<count, id: \.self) { _ in RoundedRectangle(cornerRadius: count > 5 ? 1 : 2).frame(maxWidth: .infinity) } }
            }
        }.accessibilityHidden(true)
    }
}

// MARK: Order

private struct AnimeOrderControl: View {
    @AppStorage(AnimeLibrarySort.storageKey) private var saved = AnimeLibrarySort.airing.rawValue
    @AppStorage(AnimeLibrarySort.reversedKey) private var reversed = false
    private var sort: AnimeLibrarySort { AnimeLibrarySort(rawValue: saved) ?? .airing }
    var body: some View {
        LibraryOrderControl(orders: AnimeLibrarySort.allCases.map(\.rawValue), chosen: sort.rawValue, direction: sort.directionLabel(reversed: reversed)) {
            saved = $0; reversed = false
        } turn: { reversed.toggle() }
    }
}

private struct ReadingOrderControl: View {
    let scope: LibraryScope
    @AppStorage private var saved: String
    @AppStorage private var ascending: Bool
    init(scope: LibraryScope) {
        self.scope = scope
        let key = scope == .combined ? "combined.library" : "mangabaka.library"
        let usual: ReadingLibrarySort = scope == .combined ? .title : .updated
        _saved = AppStorage(wrappedValue: usual.rawValue, key + ".sort")
        _ascending = AppStorage(wrappedValue: usual.defaultAscending, key + ".ascending")
    }
    private var sort: ReadingLibrarySort { ReadingLibrarySort(rawValue: saved) ?? (scope == .combined ? .title : .updated) }
    var body: some View {
        LibraryOrderControl(orders: ReadingLibrarySort.allCases.filter { scope != .combined || $0 != .volumes }.map(\.rawValue),
                            chosen: sort.rawValue, direction: sort.directionLabel(ascending: ascending)) {
            saved = $0; ascending = ReadingLibrarySort(rawValue: $0)?.defaultAscending ?? false
        } turn: { ascending.toggle() }
    }
}

private struct SavedOrderControl: View {
    @AppStorage(SavedSeriesOrder.storageKey) private var order = SavedSeriesOrder.recent
    @AppStorage(SavedSeriesOrder.reversedKey) private var reversed = false
    var body: some View {
        LibraryOrderControl(orders: SavedSeriesOrder.allCases.map(\.rawValue), chosen: order.rawValue, direction: order.directionLabel(reversed: reversed)) {
            order = SavedSeriesOrder(rawValue: $0) ?? .recent; reversed = false
        } turn: { reversed.toggle() }
    }
}

private struct LibraryOrderControl: View {
    let orders: [String]
    let chosen: String
    let direction: String
    let choose: (String) -> Void
    /// The other way round.
    let turn: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        ControlsGroup(title: "Order") {
            Button { withAnimation(AppMotion.content(reduceMotion), turn) } label: { ControlsLink(title: direction, symbol: "arrow.up.arrow.down") }
                .buttonStyle(SheetTapStyle()).accessibilityLabel("Direction").accessibilityValue(direction).accessibilityHint("Turns the order around")
                .accessibilityIdentifier("library-order-direction")
        } content: {
            MangaBakaFlowLayout(spacing: 8) {
                ForEach(orders, id: \.self) { order in
                    ControlsChip(title: order, selected: order == chosen) {
                        guard order != chosen else { return }
                        withAnimation(AppMotion.content(reduceMotion)) { choose(order) }
                    }.accessibilityIdentifier("library-order-" + order)
                }
            }
        }.sensoryFeedback(.selection, trigger: chosen + direction)
    }
}

// MARK: Which saved series

private struct SavedFilterControl: View {
    @EnvironmentObject private var reading: MangaReadingStore
    @EnvironmentObject private var account: MangaBakaStore
    @EnvironmentObject private var links: MangaSourceLinkStore
    @EnvironmentObject private var catalog: SavedCatalog
    @EnvironmentObject private var preferences: AppStore
    @AppStorage(SavedSeriesFilter.storageKey) private var filter = SavedSeriesFilter.all
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        let library = SavedLibrary(reading: reading, account: account, links: links, showMature: preferences.mangaBakaContent.allowsMatureSources)
        ControlsGroup(title: "Show") {
            MangaBakaFlowLayout(spacing: 8) {
                ForEach(SavedSeriesFilter.allCases) { value in
                    ControlsChip(title: value.rawValue, count: value == .duplicates ? catalog.pairs(in: library.entries).count : library.count(value), selected: filter == value) {
                        withAnimation(AppMotion.content(reduceMotion)) { filter = value }
                    }.accessibilityIdentifier("saved-filter-" + value.rawValue)
                }
            }
        }.sensoryFeedback(.selection, trigger: filter)
    }
}

// MARK: What covers say

private struct LibraryCoverControl: View {
    private let collection: SeriesCollection
    private var layout: SeriesLayoutChoice
    private var posters = PosterPreferences(.library)
    @AppStorage private var saved: String
    init(collection: SeriesCollection) {
        self.collection = collection
        layout = SeriesLayoutChoice(collection)
        _saved = AppStorage(wrappedValue: "", CoverDetails.key(collection))
    }
    private var details: CoverDetails { CoverDetails(collection, saved: saved) }
    var body: some View {
        if layout.isGrid {
            ControlsGroup(title: "On each cover") {
                MangaBakaFlowLayout(spacing: 8) {
                    ForEach(CoverDetails.offered(collection)) { detail in
                        ControlsChip(title: CoverDetails.title(detail, in: collection), selected: details.shows(detail), checks: true) {
                            var next = details
                            next.set(detail, !next.shows(detail)); saved = next.saved
                        }.accessibilityIdentifier("library-cover-" + detail.rawValue)
                    }
                }
            }.sensoryFeedback(.selection, trigger: saved)
        } else {
            ControlsGroup(title: "Cover width in lists") {
                HStack(spacing: 14) {
                    Slider(value: posters.$listWidth, in: 60...240, step: 4).tint(Theme.accent).accessibilityLabel("Cover width in lists")
                        .accessibilityValue("\(Int(posters.listWidth)) points").accessibilityIdentifier("library-list-size")
                    Text("\(Int(posters.listWidth)) pt").font(.subheadline.monospacedDigit()).foregroundStyle(.secondary).frame(minWidth: 54, alignment: .trailing)
                }.frame(minHeight: 44)
            }
        }
    }
}

/// Where covers and lists say that a show is airing and dubbed.
private struct LibraryMarksControl: View {
    @AppStorage(LibraryMarksLook.storageKey) private var saved = ""
    var body: some View {
        ControlsGroup(title: "Airing and Dub") {
            HStack(spacing: 8) {
                ForEach(LibraryMarksLook.allCases, id: \.self) { look in
                    ControlsChip(title: look.title, selected: LibraryMarksLook(saved: saved) == look) { saved = look.rawValue }
                        .accessibilityIdentifier("library-marks-" + look.rawValue)
                }
            }
        }.sensoryFeedback(.selection, trigger: saved)
    }
}

// MARK: More

/// What isn't on the page itself. Selecting series, a part's search and, on the
/// wall, its categories are.
private struct LibraryMoreControls: View {
    let section: LibrarySection
    let shelves: Bool
    @ObservedObject var page: LibraryPageState
    @EnvironmentObject private var anime: AppStore
    @EnvironmentObject private var books: MangaBakaStore
    @EnvironmentObject private var reading: MangaReadingStore
    @EnvironmentObject private var links: MangaSourceLinkStore
    @EnvironmentObject private var extensions: MangaExtensionStore
    @EnvironmentObject private var categories: SavedCategoryStore
    @AppStorage(LibraryViewPresets.storageKey) private var presets = ""
    @Environment(\.stackNavigator) private var navigator

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Spotlight.line.frame(height: 1).padding(.bottom, 6).accessibilityHidden(true)
            switch section {
            case .all:
                Button { navigator?.open { LibrarySavedViewsPage(page: page) } } label: {
                    ControlsRow(title: "Saved views", value: LibraryViewPresets(saved: presets).items.count.formatted())
                }.buttonStyle(SheetTapStyle()).accessibilityIdentifier("library-saved-views")
                LibraryOpensOnRow(scope: .combined, shelves: shelves)
                ratings
                readingRows
                if anime.isSignedIn || books.connected {
                    row(!books.connected ? "Sync with AniList" : anime.isSignedIn ? "Sync both lists" : "Sync with MangaBaka", .sync).accessibilityIdentifier("library-sync")
                }
            case .anime:
                LibraryOpensOnRow(scope: .anime, shelves: shelves)
                row("TorBox files", .torBox).accessibilityIdentifier("library-torbox-files")
                if anime.isSignedIn { row("Sync with AniList", .sync, value: ago(anime.savedAt)).accessibilityIdentifier("library-sync") }
            case .written:
                LibraryOpensOnRow(scope: .reading, shelves: shelves)
                ratings
                readingRows
                if books.connected { row("Sync with MangaBaka", .sync, value: ago(books.librarySyncedAt)).accessibilityIdentifier("library-sync") }
                else { row("Connect MangaBaka", .connectReading) }
            case .saved: saved
            }
            Spotlight.line.frame(height: 1).padding(.vertical, 6).accessibilityHidden(true)
            Button { page.ask(.settings) } label: {
                Label("Settings", systemImage: "gearshape").font(.callout.weight(.semibold)).foregroundStyle(Theme.accent)
                    .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading).contentShape(Rectangle())
            }.buttonStyle(SheetTapStyle()).accessibilityIdentifier("library-settings")
            if section == .anime {
                Text("Yellow is behind the original broadcast, green is caught up. Countdowns use the original broadcast. Dub means English audio is out.")
                    .font(.footnote).foregroundStyle(.secondary).padding(.top, 10)
            }
        }
    }
    @ViewBuilder private var saved: some View {
        let library = SavedLibrary(reading: reading, account: books, links: links, showMature: anime.mangaBakaContent.allowsMatureSources)
        let missing = library.count(.notInList)
        // The wall has them in its bar.
        if shelves {
            row("Edit categories", .categories, value: categories.categories.isEmpty ? nil : "\(categories.categories.count)")
                .accessibilityIdentifier("saved-series-edit-categories")
        }
        readingRows
        row("Check MangaBaka list", .checkList, value: missing > 0 ? "\(missing) missing" : nil).accessibilityIdentifier("saved-series-check-list")
        row("Move to another source", .migrate).accessibilityIdentifier("saved-series-migrate")
        row("Import from Tachimanga", .importLibrary).accessibilityIdentifier("saved-series-import-tool")
    }
    /// Searching and managing sources are on the page of installed sources.
    @ViewBuilder private var readingRows: some View {
        row("Reading history", .history).accessibilityIdentifier("saved-series-history")
        row("Installed sources", .sources, value: "\(sourceCount)").accessibilityIdentifier("saved-series-sources")
    }
    private var ratings: some View {
        Button { navigator?.open { MangaBakaContentSettingsView().toolbar(.visible, for: .navigationBar) } } label: {
            ControlsRow(title: "Content ratings", value: anime.mangaBakaContent.summary)
        }.buttonStyle(SheetTapStyle()).accessibilityIdentifier("library-content-ratings")
    }
    private var sourceCount: Int {
        let mature = anime.mangaBakaContent.allowsMatureSources
        return extensions.state.installations.filter { $0.enabled && (mature || !$0.descriptor.adult) }.map(\.activeSources.count).reduce(0, +)
    }
    private func row(_ title: String, _ request: LibraryRequest, value: String? = nil) -> some View {
        Button { page.ask(request) } label: { ControlsRow(title: title, value: value) }.buttonStyle(SheetTapStyle())
    }
    private func ago(_ date: Date?) -> String? {
        guard let date else { return nil }
        return Date().timeIntervalSince(date) < 60 ? "Just now" : date.formatted(.relative(presentation: .named, unitsStyle: .abbreviated))
    }
}

/// The list this part of the library opens on, or its first shelf.
private struct LibraryOpensOnRow: View {
    let scope: LibraryScope
    let shelves: Bool
    @AppStorage private var saved: String
    init(scope: LibraryScope, shelves: Bool) {
        self.scope = scope; self.shelves = shelves
        _saved = AppStorage(wrappedValue: scope.initialStatus, scope.defaultStatusKey)
    }
    var body: some View {
        Menu {
            ForEach(scope.statuses) { status in
                MenuChoice(title: name(status), selected: chosen?.id == status.id) { saved = status.id }
                    .accessibilityIdentifier("library-default-choice-" + scope.rawValue + "-" + status.id)
            }
        } label: { ControlsRow(title: shelves ? "First shelf" : "Opens on", value: chosen.map(name)) }
            .buttonStyle(.plain).accessibilityIdentifier("library-default-" + scope.rawValue)
    }
    private func name(_ status: LibraryScope.Status) -> String {
        guard status.id == "all" else { return status.label }
        return shelves ? "Usual order" : "Everything"
    }
    private var chosen: LibraryScope.Status? { scope.statuses.first { $0.id == saved } ?? scope.statuses.first { $0.id == scope.initialStatus } }
}
