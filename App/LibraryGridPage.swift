import SwiftUI
import AnimeCore

// My Library's third layout, on iPhone and iPad alike: big rounded covers with
// the title on the picture and what is left in the corner. The part of the
// library is the page's title, and its lists stand in one row under it.

private struct LibraryGridLookKey: EnvironmentKey { static let defaultValue = LibraryGridLook() }
extension EnvironmentValues {
    var libraryGridLook: LibraryGridLook { get { self[LibraryGridLookKey.self] } set { self[LibraryGridLookKey.self] = newValue } }
}

/// How many covers this layout puts in a row, apart from the other layouts' choice.
struct LibraryGridColumns: DynamicProperty {
    @AppStorage(LibraryGridLook.columnsKey(regular: false)) private var compact = 0
    @AppStorage(LibraryGridLook.columnsKey(regular: true)) private var regular = 0
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.dynamicTypeSize) private var textSize
    private let forcedRegular: Bool?
    init(regular: Bool? = nil) { forcedRegular = regular }
    var isRegular: Bool { forcedRegular ?? (sizeClass == .regular) }
    func columns(width: CGFloat) -> Int {
        LibraryGridLook.columns(width: Double(width), preferred: isRegular ? regular : compact, accessible: textSize.isAccessibilitySize)
    }
    func set(_ value: Int) { if isRegular { regular = value } else { compact = value } }
}

// MARK: On top of the page

/// The title that changes the part, search, options and the account, with the
/// lists below. It stays while the covers scroll.
struct LibraryGridHeader: View {
    @ObservedObject var page: LibraryPageState
    let lists: LibraryLists
    let refreshing: Bool
    let selecting: LibrarySelecting?
    @AppStorage(LibrarySection.storageKey) private var mode = LibrarySection.anime.rawValue
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var focused: Bool
    private var section: LibrarySection { LibrarySection(saved: mode) }
    private var searching: Bool { !lists.choices.isEmpty && (page.searching || !page.query.isEmpty) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if searching { search.transition(.opacity) } else { top.transition(.opacity) }
            if !lists.choices.isEmpty { LibraryGridLists(lists: lists) }
        }
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .padding(.horizontal, CGFloat(LibraryGridLook.margin)).padding(.top, 6).padding(.bottom, 10)
        .background { Theme.background.ignoresSafeArea(edges: .top).contentShape(Rectangle()).onTapGesture {}.accessibilityHidden(true) }
        .animation(AppMotion.catalogSwitch(reduceMotion), value: searching)
        .accessibilityElement(children: .contain).accessibilityIdentifier("library-grid-header")
    }

    private var top: some View {
        HStack(spacing: 10) {
            PageCloseButton()
            title
            Spacer(minLength: 0)
            if let selecting, selecting.active {
                Button(action: selecting.action) {
                    Text(selecting.title).font(.callout.weight(.semibold)).foregroundStyle(Theme.onAccent).lineLimit(1).fixedSize()
                        .padding(.horizontal, 18).frame(minHeight: 44).background(Theme.accent, in: Capsule()).contentShape(Capsule())
                }.buttonStyle(.plain).accessibilityIdentifier("saved-series-select")
            } else {
                buttons
                AccountSwitcherButton().background(Theme.surface, in: Circle())
            }
        }
    }
    private var title: some View {
        Menu { LibrarySectionChoices() } label: {
            HStack(spacing: 7) {
                // "Manga" where the whole name has no room.
                ViewThatFits(in: .horizontal) {
                    name(section.title)
                    name(section.shortTitle)
                    name(section.shortTitle).minimumScaleFactor(0.6)
                }
                ZStack {
                    if refreshing { ProgressView().controlSize(.small).accessibilityLabel("Refreshing") }
                    else { Image(systemName: "chevron.down").font(.system(size: 15, weight: .bold)).foregroundStyle(.secondary).accessibilityHidden(true) }
                }.frame(width: 20, height: 20)
            }.foregroundStyle(Color.primary).padding(.leading, 4).frame(minHeight: 48).contentShape(Rectangle())
        }
        .menuOrder(.fixed).buttonStyle(.plain).layoutPriority(1)
        .accessibilityLabel("Library section").accessibilityValue(section.title).accessibilityIdentifier("library-section")
    }
    private func name(_ value: String) -> some View { Text(value).font(.system(size: 30, weight: .bold)).lineLimit(1) }
    private var buttons: some View {
        HStack(spacing: 0) {
            if let selecting {
                Button(action: selecting.action) { icon("checkmark.circle") }.accessibilityLabel(selecting.title).accessibilityIdentifier("saved-series-select")
            }
            // An account that isn't connected yet has nothing to search.
            if !lists.choices.isEmpty {
                Button { page.searching = true } label: { icon("magnifyingglass") }.accessibilityLabel("Search this list").accessibilityIdentifier("library-search-open")
            }
            Button { page.controls = true } label: { icon("slider.horizontal.3") }.accessibilityLabel("Library options").accessibilityIdentifier("library-controls")
        }.buttonStyle(.plain).padding(.horizontal, 4).background(Theme.surface, in: Capsule())
    }
    private func icon(_ symbol: String) -> some View { Image(systemName: symbol).font(.system(size: 18, weight: .medium)).frame(width: 44, height: 46).contentShape(Rectangle()) }

    // MARK: Search

    private var prompt: String {
        lists.searchPrompt ?? lists.choices.first { $0.id == lists.chosen }.map { L("Search in \($0.title)") } ?? L("Search your library")
    }
    private var search: some View {
        HStack(spacing: 6) {
            HStack(spacing: 9) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
                TextField(prompt, text: $page.query).textInputAutocapitalization(.never).autocorrectionDisabled()
                    .submitLabel(.search).focused($focused).onSubmit { focused = false }.accessibilityIdentifier(lists.searchIdentifier)
                if !page.query.isEmpty {
                    Button { page.query = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary).frame(width: 36, height: 44).contentShape(Rectangle()) }
                        .buttonStyle(.plain).accessibilityLabel("Clear library search")
                }
            }.padding(.leading, 16).padding(.trailing, 6).frame(minHeight: 48).background(Theme.surface, in: Capsule())
            Button("Cancel") { focused = false; page.endSearch() }.font(.body.weight(.semibold)).foregroundStyle(Theme.accent)
                .frame(minHeight: 48).padding(.horizontal, 6).accessibilityIdentifier("library-search-cancel")
        }
        .onAppear { if page.query.isEmpty { focused = true } }
        // Clearing the last letter keeps the field, so typing goes on.
        .onChange(of: page.query) { _, value in if !value.isEmpty { page.searching = true } }
    }
}

/// The lists in one capsule. Longer than the screen, it scrolls sideways.
private struct LibraryGridLists: View {
    let lists: LibraryLists
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        ViewThatFits(in: .horizontal) {
            row
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) { row }
                    .onAppear { proxy.scrollTo(lists.chosen, anchor: .center) }
                    .onChange(of: lists.chosen) { _, id in withAnimation(AppMotion.page(reduceMotion)) { proxy.scrollTo(id, anchor: .center) } }
            }
        }
        .padding(3).background(Theme.surface, in: Capsule()).clipShape(Capsule())
        .sensoryFeedback(.selection, trigger: lists.chosen)
        .accessibilityElement(children: .contain).accessibilityLabel("Lists").accessibilityIdentifier("library-grid-lists")
    }
    private var row: some View {
        HStack(spacing: 2) {
            ForEach(lists.choices) { choice in button(choice).id(choice.id) }
            if let action = lists.action {
                Button(action: action.action) {
                    Label(action.title, systemImage: action.symbol).font(.callout.weight(.semibold)).foregroundStyle(Theme.accent).lineLimit(1).fixedSize()
                        .padding(.horizontal, 14).frame(minHeight: 44).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityIdentifier(action.identifier)
            }
        }
    }
    private func button(_ choice: LibraryBarChoice) -> some View {
        let selected = choice.id == lists.chosen
        return Button { lists.choose(choice.id) } label: {
            HStack(spacing: 7) {
                Text(choice.title).fontWeight(selected ? .semibold : .medium)
                if selected, let count = choice.count { Text(count, format: .number.grouping(.never)).foregroundStyle(.secondary) }
            }
            .font(.callout).lineLimit(1).fixedSize().foregroundStyle(selected ? Color.primary : Color.secondary)
            .padding(.horizontal, 15).frame(minHeight: 44)
            .background(Color.primary.opacity(selected ? 0.17 : 0), in: Capsule()).contentShape(Capsule())
        }
        .buttonStyle(.plain).accessibilityLabel(choice.title).accessibilityValue(choice.count.map { "\($0)" } ?? "")
        .accessibilityAddTraits(selected ? .isSelected : []).accessibilityIdentifier(choice.identifier)
    }
}

/// Local's last chapter, one tap away.
struct LibraryGridContinue: View {
    let record: MangaReadingRecord
    private var position: MangaReadingPosition? { record.lastChapterURL.flatMap { record.position(for: $0) } }
    var body: some View {
        NavigationLink(value: MangaTitleRoute(title: record.title, resume: true)) {
            HStack(spacing: 12) {
                MangaCover(title: record.title, width: 40).frame(width: 40, height: 56).clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(record.title.manga.title).font(.callout.weight(.semibold)).lineLimit(1)
                    if let position { Text(CoverCaption.place(position)).font(.subheadline).foregroundStyle(.secondary).lineLimit(1) }
                }.frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "play.fill").font(.system(size: 17)).foregroundStyle(Theme.onAccent).frame(width: 44, height: 44).background(Theme.accent, in: Circle()).accessibilityHidden(true)
            }
            .padding(8).padding(.trailing, 6).background(Theme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(.plain).accessibilityElement(children: .combine).accessibilityHint("Continues reading").accessibilityIdentifier("saved-continue-0")
        .padding(.horizontal, CGFloat(LibraryGridLook.margin)).padding(.top, 2).padding(.bottom, 10)
    }
}

// MARK: In Library options

struct LibraryGridColumnsControl: View {
    let collection: SeriesCollection
    private var across: LibraryGridColumns
    @ObservedObject private var widths = SeriesGridWidths.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    init(collection: SeriesCollection, regular: Bool) { self.collection = collection; across = LibraryGridColumns(regular: regular) }
    /// Before a grid was measured, the usual width of the device.
    private var width: CGFloat { widths.widths[collection] ?? (across.isRegular ? 834 : 402) }
    var body: some View {
        let chosen = across.columns(width: width)
        ControlsGroup(title: L("Covers per row")) {
            HStack(spacing: 9) {
                ForEach(Array(LibraryGridLook.choices(width: Double(width))), id: \.self) { count in tile(count, selected: count == chosen) }
            }
        }.sensoryFeedback(.selection, trigger: chosen)
    }
    private func tile(_ count: Int, selected: Bool) -> some View {
        Button {
            // The usual count keeps following the window when it turns.
            withAnimation(.snappy(duration: reduceMotion ? 0.12 : 0.32)) { across.set(count == LibraryGridLook.automatic(width: Double(width)) ? 0 : count) }
        } label: {
            Text(count, format: .number).font(.headline).foregroundStyle(selected ? Theme.onAccent : Color.primary).frame(maxWidth: .infinity, minHeight: 46)
                .background(selected ? Theme.accent : Color.primary.opacity(0.085), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }.buttonStyle(SheetTapStyle()).accessibilityLabel("\(count) covers per row").accessibilityAddTraits(selected ? .isSelected : [])
            .accessibilityIdentifier("library-grid-columns-\(count)")
    }
}

struct LibraryGridCoverControl: View {
    let section: LibrarySection
    @AppStorage(LibraryGridLook.countKey) private var count = true
    @AppStorage(LibraryGridLook.titlesKey) private var titles = true
    @AppStorage(LibraryGridLook.marksKey) private var marks = true
    var body: some View {
        ControlsGroup(title: L("On the covers")) {
            VStack(spacing: 4) {
                row(L("Unread count"), L("Chapters or episodes left"), $count, id: "count")
                row(L("Titles"), L("Off shows only the covers"), $titles, id: "titles")
                switch section {
                case .anime: row(L("Airing and Dub"), L("The green dot and the DUB mark"), $marks, id: "marks")
                case .written: row(L("Linked mark"), L("Series joined with a source"), $marks, id: "marks")
                case .saved: row(L("Source and list marks"), L("Linked sources and your MangaBaka list"), $marks, id: "marks")
                }
            }
        }.sensoryFeedback(.selection, trigger: [count, titles, marks])
    }
    private func row(_ title: String, _ detail: String, _ value: Binding<Bool>, id: String) -> some View {
        Toggle(isOn: value) {
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                Text(detail).font(.footnote).foregroundStyle(.secondary)
            }
        }.tint(Theme.accent).frame(minHeight: 54).accessibilityIdentifier("library-grid-" + id)
    }
}
