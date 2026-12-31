import SwiftUI
import UIKit
import AnimeCore

/// What is on Home, in order, then everything that could be. Home opens it as a
/// sheet in the page's own color; Settings has the same page.
struct HomeCustomizationView: View {
    /// Closes the sheet. Nil inside Settings, which goes back instead.
    private let done: (() -> Void)?
    init(done: (() -> Void)? = nil) { self.done = done }
    private enum Offer: Hashable { case widgets(HomeWidgetCategory), feeds }
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var reading: MangaReadingStore
    @EnvironmentObject private var library: MangaBakaStore
    @AppStorage(HomePreferences.storageKey) private var saved = ""
    @AppStorage(DiscoveryFeeds.storageKey) private var savedFeeds = ""
    @AppStorage(HomePageColor.storageKey) private var takesColor = true
    @AppStorage(HomePageColor.rememberedKey) private var remembered = ""
    @AppStorage(HomePictureLook.storageKey) private var pictureLook = ""
    @AppStorage(HomeColumns.storageKey) private var columns = HomeColumns.automatic.rawValue
    @AppStorage(HomeArtworkSize.storageKey) private var artworkSize = HomeArtworkSize.large.rawValue
    @Environment(\.colorScheme) private var scheme
    @Environment(\.stackNavigator) private var navigator
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var offer = Offer.widgets(.watching)
    @State private var samples: HomeSampleCovers?
    @State private var width: CGFloat = 0
    @State private var editor: DiscoveryFeedEditorRequest?
    @State private var confirmReset = false
    private var preferences: HomePreferences { HomePreferences(saved: saved) }
    private var fill: Color {
        guard done != nil, takesColor, let color = PosterAccent(hex: remembered) else { return Theme.background }
        return color.pageTint(dark: scheme == .dark).color
    }
    private var isPad: Bool { !PhoneDesign.isOn }

    var body: some View {
        let preferences = self.preferences, feeds = DiscoveryFeeds(saved: savedFeeds)
        let ids = Set(feeds.items.map(\.id)), page = preferences.pageSlots(feeds: ids), pictures = preferences.pictures
        List {
            Section {
                Text(page.isEmpty && pictures.isEmpty ? "Nothing on Home yet. Add what you want to see." : "\(page.count + pictures.count) on Home. Hold a row and drag to move it.")
                    .font(.subheadline).foregroundStyle(.secondary).editRow(top: done == nil ? 14 : 2, bottom: 4).accessibilityIdentifier("home-widget-count")
                ForEach(pictures) { section in row(.section(section), preferences, feeds, page) }
                ForEach(page) { slot in row(slot, preferences, feeds, page) }
                    .onMove { offsets, destination in update { $0.movePage(feeds: ids, fromOffsets: offsets, toOffset: destination) } }
            }.listSectionSeparator(.hidden)
            Section {
                addMore(preferences, feeds)
            }.listSectionSeparator(.hidden)
            Section { options(preferences) }.listSectionSeparator(.hidden)
        }.listStyle(.plain).scrollContentBackground(.hidden).background(fill.ignoresSafeArea())
            // Before the header joins it, or the header's own names would be lost.
            .accessibilityIdentifier("home-edit-sheet")
            .environment(\.defaultMinListRowHeight, 0).environment(\.panelFill, Spotlight.panel).environment(\.homeSamples, samples ?? HomeSampleCovers())
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
            .onAppear { if samples == nil { samples = .gather(store, reading, library) } }
            .safeAreaInset(edge: .top, spacing: 0) { if let done { header(done) } }
            .navigationTitle("Edit Home").navigationBarTitleDisplayMode(.inline)
            .toolbar(done == nil ? .visible : .hidden, for: .navigationBar)
            .discoveryFeedEditor($editor)
            .confirmationDialog("Restore the default Home?", isPresented: $confirmReset, titleVisibility: .visible) {
                Button("Restore the default Home") { withAnimation(AppMotion.content(reduceMotion)) { saved = HomePreferences().saved } }
            } message: { Text("This resets the order, styles and sizes of every widget and your shortcuts, and takes feeds off Home. The feeds themselves are kept.") }
    }
    private func header(_ done: @escaping () -> Void) -> some View {
        EditSheetHeader(title: L("Edit Home"), fill: fill, identifier: "home-finish-editing", done: done)
    }

    // MARK: On Home

    private func row(_ slot: HomeSlot, _ preferences: HomePreferences, _ feeds: DiscoveryFeeds, _ page: [HomeSlot]) -> some View {
        let feed = slot.feedID.flatMap { feeds[$0] }, title = slot.section?.title ?? feed.map { L("Feed: \($0.name)") } ?? L("Widget")
        let index = page.firstIndex(of: slot)
        return HStack(spacing: 4) {
            HStack(spacing: 14) {
                picture(slot.section, feed)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.callout.weight(.bold)).lineLimit(2)
                    Text(slot.section.map { summary($0, preferences) } ?? feed?.style.title ?? "").font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.accessibilityElement(children: .combine).accessibilityIdentifier("home-visible-" + identifier(slot, feed))
                .accessibilityActions {
                    if let index, index > 0 { Button("Move up") { move(slot, to: index - 1) } }
                    if let index, index + 1 < page.count { Button("Move down") { move(slot, to: index + 2) } }
                }
            Button { navigator?.open { HomeWidgetSettingsView(slot: slot) } } label: {
                Image(systemName: "slider.horizontal.3").font(.body.weight(.semibold)).foregroundStyle(Theme.accent).frame(width: 44, height: 44).contentShape(Rectangle())
            }.buttonStyle(.borderless).accessibilityLabel(L("Options for \(title)")).accessibilityIdentifier("home-settings-" + slot.id)
            Button { update { value in if let section = slot.section { value.setVisible(section, false) } else if let id = slot.feedID { value.unpinFeed(id) } } } label: {
                Image(systemName: "minus").font(.footnote.weight(.heavy)).foregroundStyle(Color.primary).frame(width: 26, height: 26).background(Color.primary.opacity(0.16), in: Circle())
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }.buttonStyle(.borderless).accessibilityLabel("Remove \(title) from Home").accessibilityIdentifier("home-remove-" + identifier(slot, feed))
        }.frame(minHeight: 58).editRow(top: 6, bottom: 6, trailing: Spotlight.margin - 10, line: true)
    }
    private func identifier(_ slot: HomeSlot, _ feed: DiscoveryFeed?) -> String { slot.section?.rawValue ?? "feed-" + (feed?.name ?? slot.id) }
    /// What the widget shows: one of its titles, or its icon when it shows none.
    @ViewBuilder private func picture(_ section: HomeSection?, _ feed: DiscoveryFeed?) -> some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        if let feed {
            Image(systemName: feed.symbol).font(.title3.weight(.semibold)).foregroundStyle(.white).frame(width: 44, height: 58).background(feed.accent.color, in: shape).accessibilityHidden(true)
        } else if let section, section.showsTitles, let cover = (samples ?? HomeSampleCovers()).cover(0, for: section) {
            HomeSamplePicture(artwork: cover, size: CGSize(width: 44, height: 58)).clipShape(shape).accessibilityHidden(true)
        } else {
            Image(systemName: section?.symbol ?? "square").font(.title3).foregroundStyle(Theme.accent).frame(width: 44, height: 58).background(Spotlight.panel, in: shape).accessibilityHidden(true)
        }
    }
    /// "Shelf · Medium · 6 titles", or what the widget is when it has no choices.
    private func summary(_ section: HomeSection, _ preferences: HomePreferences) -> String {
        let count = preferences.count(for: section)
        if preferences.isPicture(section) { return L(count, "The picture on top · 1 title", "The picture on top · \(count) titles") }
        var parts = [String]()
        if section == .featureLinks { parts.append(L(preferences.shortcuts.count, "1 shortcut", "\(preferences.shortcuts.count) shortcuts")) }
        else if !section.styles.isEmpty { parts.append(section.title(of: preferences.style(for: section))) }
        if section.supportsLayout { parts.append(preferences.layout(for: section).title) }
        if section == .weekly { parts.append(L("7 days")) }
        if section.supportsItemLimit {
            switch section {
            case .news, .savedNews: parts.append(L(count, "1 story", "\(count) stories"))
            case .community: parts.append(L(count, "1 thread", "\(count) threads"))
            default: parts.append(L(count, "1 title", "\(count) titles"))
            }
        }
        return parts.isEmpty ? section.detail : parts.joined(separator: " · ")
    }

    // MARK: Add more

    @ViewBuilder private func addMore(_ preferences: HomePreferences, _ feeds: DiscoveryFeeds) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text("Add more").wideText(21).accessibilityAddTraits(.isHeader)
            Spacer()
            Button { navigator?.open { HomeWidgetGallery() } } label: { SpotlightLink(title: L("See all")) }
                .buttonStyle(.borderless).accessibilityLabel("See all widgets").accessibilityIdentifier("home-gallery-open")
        }.editRow(top: 26, bottom: 2)
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(HomeWidgetCategory.allCases) { category in chip(category.title, .widgets(category), "home-add-group-" + category.rawValue) }
                chip(L("Your feeds"), .feeds, "home-add-feeds")
            }.padding(.horizontal, Spotlight.margin)
        }.editRow(top: 4, bottom: 12, leading: 0, trailing: 0)
        let across = textSize.isAccessibilitySize ? 1 : max(2, Int((width - Spotlight.margin * 2) / 230))
        switch offer {
        case .widgets(let category):
            ForEach(chunks(category.sections, across)) { line in
                cards(line, across) { section in
                    HomeWidgetCard(section: section, preferences: preferences) { navigator?.open { HomeGalleryDetail(section: section) } }
                        add: { update { $0.setVisible(section, true) } }
                }
            }
        case .feeds:
            if feeds.items.isEmpty {
                Text("A feed is a saved manga search that keeps itself up to date. Make one, and it can live on Home.").font(.subheadline).foregroundStyle(.secondary).editRow(top: 0, bottom: 6)
            }
            ForEach(chunks(feeds.arranged, across)) { line in
                cards(line, across) { feed in
                    HomeFeedCard(feed: feed, shown: preferences.feeds.contains(feed.id)) { navigator?.open(DiscoveryFeedRoute(id: feed.id)) }
                        add: { update { $0.pinFeed(feed.id) } }
                }
            }
            Button { editor = .new(home: true, explore: false) } label: { SpotlightChip(title: L("New feed"), symbol: "plus") }
                .buttonStyle(.borderless).disabled(feeds.isFull).accessibilityIdentifier("home-new-feed").editRow(top: 4, bottom: 4)
        }
    }
    private func chip(_ title: String, _ value: Offer, _ identifier: String) -> some View {
        Button { offer = value } label: { SpotlightChip(title: title, selected: offer == value) }
            .buttonStyle(.borderless).accessibilityAddTraits(offer == value ? .isSelected : []).accessibilityIdentifier(identifier)
    }
    private struct Line<Item: Identifiable>: Identifiable {
        let items: [Item]
        var id: Item.ID { items[0].id }
    }
    private func chunks<Item: Identifiable>(_ items: [Item], _ size: Int) -> [Line<Item>] {
        stride(from: 0, to: items.count, by: size).map { Line(items: Array(items[$0..<min($0 + size, items.count)])) }
    }
    private func cards<Item: Identifiable, Card: View>(_ line: Line<Item>, _ across: Int, @ViewBuilder card: @escaping (Item) -> Card) -> some View {
        HStack(alignment: .top, spacing: 12) {
            ForEach(line.items) { card($0).frame(maxWidth: .infinity, alignment: .topLeading) }
            ForEach(line.items.count..<max(across, line.items.count), id: \.self) { _ in Color.clear.frame(maxWidth: .infinity).frame(height: 1) }
        }.editRow(top: 0, bottom: 20)
    }

    // MARK: The page itself

    @ViewBuilder private func options(_ preferences: HomePreferences) -> some View {
        Spotlight.line.frame(height: 1).editRow(top: 4, bottom: 4).accessibilityHidden(true)
        Toggle("Color pages from the picture", isOn: $takesColor).optionRow().settingsAnchor(.homeHeader, ground: .clear).accessibilityIdentifier("home-header-color").editRow(top: 0, bottom: 0)
        Toggle("Show a greeting", isOn: Binding(get: { !preferences.hidden.contains(.greeting) }, set: { value in update { $0.setVisible(.greeting, value) } }))
            .optionRow().accessibilityIdentifier("home-visible-greeting").editRow(top: 0, bottom: 0)
        if !isPad {
            OptionChoiceRow(title: L("Manga on the picture"), identifier: "home-picture-look", choices: HomePictureLook.allCases, name: \.title,
                          selection: Binding(get: { HomePictureLook(saved: pictureLook) }, set: { pictureLook = $0.rawValue }))
                .editRow(top: 0, bottom: 0)
        }
        if isPad {
            OptionChoiceRow(title: L("Widgets"), identifier: "home-columns", choices: HomeColumns.allCases.map(\.rawValue), name: { HomeColumns(rawValue: $0)?.title ?? $0 }, selection: $columns)
                .settingsAnchor(.homeColumns, ground: .clear).editRow(top: 0, bottom: 0)
            OptionChoiceRow(title: L("Artwork size"), identifier: "home-ipad-artwork-size", choices: HomeArtworkSize.allCases.map(\.rawValue), name: { HomeArtworkSize(rawValue: $0)?.title ?? $0 }, selection: $artworkSize)
                .editRow(top: 0, bottom: 0)
        }
        action(L("Restore the default Home"), "arrow.clockwise", "home-restore") { confirmReset = true }
        action(L("Show every widget"), "eye", "home-show-all") { update { $0.setAllVisible(true) } }
        action(L("Remove every widget"), "eye.slash", "home-hide-all") { update { $0.setAllVisible(false) } }
        Color.clear.frame(height: 24).editRow(top: 0, bottom: 0).accessibilityHidden(true)
    }
    private func action(_ title: String, _ symbol: String, _ identifier: String, _ run: @escaping () -> Void) -> some View {
        Button(action: run) {
            Label(title, systemImage: symbol).font(.callout.weight(.semibold)).foregroundStyle(Theme.accent).frame(maxWidth: .infinity, minHeight: 48, alignment: .leading).contentShape(Rectangle())
        }.buttonStyle(.borderless).accessibilityIdentifier(identifier).editRow(top: 0, bottom: 0)
    }

    private func move(_ slot: HomeSlot, to destination: Int) {
        let ids = Set(DiscoveryFeeds(saved: savedFeeds).items.map(\.id))
        update { value in
            guard let index = value.pageSlots(feeds: ids).firstIndex(of: slot) else { return }
            value.movePage(feeds: ids, fromOffsets: IndexSet(integer: index), toOffset: destination)
        }
    }
    private func update(_ change: (inout HomePreferences) -> Void) {
        var value = preferences; change(&value)
        withAnimation(AppMotion.content(reduceMotion)) { saved = value.saved }
    }
}

/// The name of a page's editor and its Done, over the list. Home and Explore share it.
struct EditSheetHeader: View {
    let title: String
    let fill: Color
    let identifier: String
    let done: () -> Void
    var body: some View {
        HStack {
            Text(title).wideText(25).accessibilityAddTraits(.isHeader)
            Spacer()
            Button(action: done) {
                Text("Done").font(.callout.weight(.bold)).foregroundStyle(Theme.onAccent).padding(.horizontal, 20).frame(minHeight: 44).background(Theme.accent, in: Capsule()).contentShape(Capsule())
            }.buttonStyle(.plain).accessibilityIdentifier(identifier)
        }.padding(.horizontal, Spotlight.margin).padding(.top, 26).padding(.bottom, 8).background(fill)
    }
}

extension View {
    /// A row on the page's color, with its hairline when it is one of a list.
    func editRow(top: CGFloat, bottom: CGFloat, leading: CGFloat = Spotlight.margin, trailing: CGFloat = Spotlight.margin, line: Bool = false) -> some View {
        listRowInsets(EdgeInsets(top: top, leading: leading, bottom: bottom, trailing: trailing)).listRowBackground(Color.clear)
            .listRowSeparator(line ? .visible : .hidden).listRowSeparatorTint(Spotlight.line).alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
    }
    func optionRow() -> some View { font(.callout.weight(.semibold)).tint(Theme.accent).frame(minHeight: 54) }
}

/// A choice in Explore options and Edit Home. The row unfolds its choices below
/// itself: in the iOS 26 tests no menu stayed open in these sheets.
struct OptionChoiceRow<Value: Hashable>: View {
    let title: String
    let identifier: String
    let choices: [Value]
    let name: (Value) -> String
    @Binding var selection: Value
    @State private var open = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        VStack(spacing: 0) {
            Button { withAnimation(AppMotion.content(reduceMotion)) { open.toggle() } } label: {
                HStack(spacing: 10) {
                    Text(title).foregroundStyle(Color.primary).multilineTextAlignment(.leading)
                    Spacer(minLength: 8)
                    Text(name(selection)).fontWeight(.regular).lineLimit(1).foregroundStyle(Theme.accent)
                    Image(systemName: "chevron.down").font(.footnote.weight(.semibold)).foregroundStyle(Theme.accent)
                        .rotationEffect(.degrees(open ? 180 : 0)).accessibilityHidden(true)
                }.optionRow().contentShape(Rectangle())
            }.accessibilityHint(open ? "Hides the choices" : "Shows the choices").accessibilityIdentifier(identifier)
            if open {
                VStack(spacing: 0) {
                    ForEach(choices, id: \.self) { choice in
                        if choice != choices.first { Spotlight.line.frame(height: 1).accessibilityHidden(true) }
                        choiceButton(choice)
                    }
                }.background(Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 14, style: .continuous)).padding(.bottom, 10)
                    .transition(.opacity)
            }
        }.buttonStyle(.borderless)
    }
    private func choiceButton(_ choice: Value) -> some View {
        let on = choice == selection
        return Button { selection = choice; withAnimation(AppMotion.content(reduceMotion)) { open = false } } label: {
            HStack(spacing: 10) {
                Text(name(choice)).font(.callout.weight(on ? .semibold : .regular)).foregroundStyle(Color.primary).multilineTextAlignment(.leading)
                Spacer(minLength: 8)
                if on { Image(systemName: "checkmark").font(.footnote.weight(.bold)).foregroundStyle(Theme.accent).accessibilityHidden(true) }
            }.padding(.horizontal, 14).frame(minHeight: 46).contentShape(Rectangle())
        }.accessibilityAddTraits(on ? .isSelected : [])
    }
}

private extension HomeSection {
    /// Whether a cover says what the widget holds.
    var showsTitles: Bool {
        switch self {
        case .greeting, .search, .featureLinks, .shortcuts, .welcome, .syncStatus, .news, .savedNews, .community, .activity, .libraryStats: return false
        default: return true
        }
    }
}
