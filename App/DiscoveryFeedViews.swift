import SwiftUI
import AnimeCore

/// A feed's icon on its accent: the mark that makes each feed feel like its own channel.
struct DiscoveryFeedIcon: View {
    let feed: DiscoveryFeed
    var size: CGFloat = 40
    var body: some View {
        Image(systemName: feed.symbol)
            .font(.system(size: size * 0.44, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(LinearGradient(colors: [feed.accent.color, feed.accent.color.opacity(0.62)], startPoint: .topLeading, endPoint: .bottomTrailing),
                        in: RoundedRectangle(cornerRadius: size * 0.3, style: .continuous))
            .shadow(color: feed.accent.color.opacity(0.35), radius: size * 0.12, y: size * 0.06)
            .accessibilityHidden(true)
    }
}

/// Compact genre and tag indicators.
struct DiscoveryFeedChips: View {
    let feed: DiscoveryFeed
    var limit = 3
    /// More than one line, where there's room for it.
    var wraps = false
    var body: some View {
        let chips = feed.query.chips
        let layout = wraps ? AnyLayout(MangaBakaFlowLayout(spacing: 5, lineSpacing: 6)) : AnyLayout(HStackLayout(spacing: 5))
        layout {
            ForEach(Array(chips.prefix(limit).enumerated()), id: \.offset) { _, chip in
                Text(chip).font(.caption2.weight(.semibold)).lineLimit(1)
                    .padding(.horizontal, 7).padding(.vertical, 3)
                    .foregroundStyle(chip.hasPrefix(L("Not ")) ? Color.secondary : feed.accent.color)
                    .background((chip.hasPrefix(L("Not ")) ? Color.secondary : feed.accent.color).opacity(0.13), in: Capsule())
            }
            if chips.count > limit {
                Text("+\(chips.count - limit)").font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
            }
            if chips.isEmpty { Text(feed.query.sortLabel).font(.caption2.weight(.semibold)).foregroundStyle(.secondary) }
        }.accessibilityElement(children: .ignore).accessibilityLabel(chips.isEmpty ? feed.query.sortLabel : chips.joined(separator: ", "))
    }
}

/// Up to four covers fanned out, built from the feed's own results.
struct DiscoveryFeedCollage: View {
    let series: [MangaBakaSeries]
    let accent: Color
    var height: CGFloat = 150
    var limit = 4
    var body: some View {
        let width = height / 1.45
        let shown = Array(series.prefix(limit))
        // The covers arrive in places that are already there.
        let count = shown.isEmpty ? limit : shown.count
        ZStack {
            ForEach(0..<count, id: \.self) { index in
                let spread = CGFloat(index) - CGFloat(count - 1) / 2
                ZStack {
                    RoundedRectangle(cornerRadius: 12).fill(Theme.surface)
                    RoundedRectangle(cornerRadius: 12).fill(accent.opacity(0.34 - Double(index) * 0.05))
                    if index < shown.count { MangaBakaCover(series: shown[index], width: width, cornerRadius: 12) }
                }
                    .frame(width: width, height: height)
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(.white.opacity(0.18)))
                    .shadow(color: .black.opacity(0.35), radius: 10, y: 6)
                    .rotationEffect(.degrees(Double(spread) * 8))
                    .offset(x: spread * width * 0.42, y: abs(spread) * 6)
                    .zIndex(Double(count - index))
            }
        }.frame(height: height + 20).accessibilityHidden(true)
    }
}

/// A pinned feed on Home or Explore, in the feed's own display style.
struct DiscoveryFeedSection: View {
    @EnvironmentObject private var account: MangaBakaStore
    @ObservedObject private var details = MangaBakaCatalogDetails.shared
    @EnvironmentObject private var preferences: AppStore
    @EnvironmentObject private var reading: MangaReadingStore
    @EnvironmentObject private var links: MangaSourceLinkStore
    /// This feed's results only: another feed loading doesn't redraw this one.
    @ObservedObject private var slot: DiscoveryFeedLoader.Slot
    private var loader: DiscoveryFeedLoader { .shared }
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.homeShelfInset) private var shelfInset
    @Environment(\.homeVisuals) private var visuals
    /// Home pads its widgets; covers still slide in from the screen's edge.
    private var bleed: CGFloat { inset == 0 ? shelfInset : 0 }
    let feed: DiscoveryFeed
    var inset: CGFloat
    /// Results for the editor's live preview, instead of the feed's saved ones.
    var preview: [MangaBakaSeries]?
    /// Home and Explore give the feed a menu of their own that includes `DiscoveryFeedMenu`.
    var hostMenu: Bool
    @State private var editor: DiscoveryFeedEditorRequest?
    init(feed: DiscoveryFeed, inset: CGFloat = 20, preview: [MangaBakaSeries]? = nil, hostMenu: Bool = false) {
        self.feed = feed; self.inset = inset; self.preview = preview; self.hostMenu = hostMenu
        _slot = ObservedObject(wrappedValue: DiscoveryFeedLoader.shared.slot(feed.id))
    }
    private var state: DiscoveryFeedLoader.State? { preview == nil ? slot.state : nil }
    private var items: [MangaBakaSeries] {
        let library = feed.excludeLibrary ? DiscoveryFeedLibrary.make(account: account, reading: reading, links: links) : DiscoveryLibrary()
        return DiscoveryFeedResults.visible((preview ?? state?.items ?? []).map(details.complete), feed: feed,
                                            contentFilter: preferences.mangaBakaContent, library: library)
    }
    var body: some View {
        let items = self.items
        Group {
            switch feed.style {
            case .carousel: carousel(items)
            case .shelf: shelf(items)
            case .grid: grid(items)
            case .featured: featured(items)
            case .compact: compact(items)
            }
        }
        .task(id: "\(feed.query.signature(contentFilter: preferences.mangaBakaContent, limit: DiscoveryFeedLoader.pageLimit))") {
            guard preview == nil else { return }
            await loader.load(feed, api: account.api, contentFilter: preferences.mangaBakaContent)
        }
        .contextMenu { if preview == nil && !hostMenu { DiscoveryFeedMenu(feed: feed) { editor = .edit(feed) } } }
        .discoveryFeedEditor($editor)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("discovery-feed-" + feed.name)
    }


    private func header(_ items: [MangaBakaSeries]) -> some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 9) {
                    Image(systemName: feed.symbol).font(.callout.weight(.bold)).foregroundStyle(feed.accent.color).accessibilityHidden(true)
                    Text(feed.name).wideText(20).lineLimit(2).accessibilityAddTraits(.isHeader)
                    if let fresh = freshCount(items), fresh > 0 { DiscoveryFreshBadge(count: fresh, accent: feed.accent.color) }
                }.frame(minHeight: 28)
                DiscoveryFeedChips(feed: feed)
            }.padding(.top, 8)
            Spacer(minLength: 6)
            if state?.loading == true && !items.isEmpty { ProgressView().controlSize(.small).frame(height: 44) }
            NavigationLink(value: DiscoveryFeedRoute(id: feed.id)) { SpotlightLink(title: L("See all")) }
                .buttonStyle(.plain).accessibilityLabel(L("See all of \(feed.name)")).accessibilityIdentifier("discovery-feed-view-all")
        }
    }
    private func freshCount(_ items: [MangaBakaSeries]) -> Int? {
        guard let fresh = state?.fresh, !fresh.isEmpty else { return nil }
        return items.filter { fresh.contains($0.id) }.count
    }

    @ViewBuilder private func status(_ items: [MangaBakaSeries]) -> some View {
        if items.isEmpty {
            if state == nil || state?.loading == true || (state?.updated == nil && state?.error == nil) {
                EmptyView()
            } else if let error = state?.error {
                NoticeView(message: error) { refresh() }
            } else {
                Label(feed.excludeLibrary ? "Nothing new here: everything that matches is already in your library." : "No series match this feed right now.",
                      systemImage: "sparkle.magnifyingglass")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
        } else if let error = state?.error {
            Button { refresh() } label: {
                Label("Showing saved results. Couldn't refresh: \(error)", systemImage: "arrow.clockwise")
                    .font(.caption).foregroundStyle(.orange).multilineTextAlignment(.leading)
            }.buttonStyle(.plain)
        }
    }
    private func refresh() { Task { await loader.load(feed, api: account.api, contentFilter: preferences.mangaBakaContent, refresh: true) } }
    private var loadingPlaceholders: Bool {
        if let preview { return preview.isEmpty }
        return (state?.items ?? []).isEmpty && state?.error == nil && (state == nil || state?.loading == true || state?.updated == nil)
    }

    private func carousel(_ items: [MangaBakaSeries]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            header(items).padding(.horizontal, inset)
            if !items.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 14) {
                        ForEach(items.prefix(DiscoveryFeedResults.previewLimit)) { series in
                            NavigationLink(value: MangaBakaSeriesRoute(series: series)) {
                                MangaBakaCard(series: series, width: 128).overlay(alignment: .topTrailing) { newMark(series) }
                            }.buttonStyle(.plain)
                        }
                    }.padding(.horizontal, inset + bleed)
                }.padding(.horizontal, -bleed)
            } else if loadingPlaceholders {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 14) {
                        ForEach(0..<5, id: \.self) { _ in RoundedRectangle(cornerRadius: 14).fill(feed.accent.color.opacity(0.10)).frame(width: 128, height: 186) }
                    }.padding(.horizontal, inset)
                }.disabled(true).accessibilityLabel(L("Loading \(feed.name)"))
            }
            status(items).padding(.horizontal, inset)
        }
    }

    /// Covers only, in the space of one line of a carousel.
    private func shelf(_ items: [MangaBakaSeries]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            header(items).padding(.horizontal, inset)
            if !items.isEmpty || loadingPlaceholders {
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 8) {
                        if items.isEmpty {
                            ForEach(0..<8, id: \.self) { _ in RoundedRectangle(cornerRadius: 9).fill(feed.accent.color.opacity(0.10)).frame(width: 74, height: 107) }
                        }
                        ForEach(items.prefix(DiscoveryFeedResults.previewLimit)) { series in
                            NavigationLink(value: MangaBakaSeriesRoute(series: series)) {
                                MangaBakaCover(series: series, width: 74, cornerRadius: 9).overlay(alignment: .topTrailing) { newMark(series) }
                            }.buttonStyle(.plain).accessibilityLabel(series.displayTitle)
                        }
                    }.padding(.horizontal, inset + bleed)
                }.frame(height: 108).padding(.horizontal, -bleed)
            }
            status(items).padding(.horizontal, inset)
        }
    }

    private func grid(_ items: [MangaBakaSeries]) -> some View {
        let columns = visuals.width > 0 ? (visuals.width >= 640 ? 6 : 3) : (sizeClass == .regular ? 6 : 3)
        return VStack(alignment: .leading, spacing: 12) {
            header(items)
            if !items.isEmpty || loadingPlaceholders {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: columns), alignment: .leading, spacing: 12) {
                    if items.isEmpty {
                        ForEach(0..<columns * 2, id: \.self) { _ in
                            RoundedRectangle(cornerRadius: 10).fill(feed.accent.color.opacity(0.10)).aspectRatio(1 / 1.45, contentMode: .fit)
                        }
                    }
                    ForEach(items.prefix(columns * 2)) { series in
                        NavigationLink(value: MangaBakaSeriesRoute(series: series)) {
                            VStack(alignment: .leading, spacing: 5) {
                                Color.clear.aspectRatio(1 / 1.45, contentMode: .fit)
                                    .overlay { ArtworkImage(url: series.coverURL, pointSize: 120) { $0.resizable().scaledToFill() } placeholder: { feed.accent.color.opacity(0.12) } }
                                    .clipShape(RoundedRectangle(cornerRadius: 10))
                                    .overlay(alignment: .topTrailing) { newMark(series) }
                                Text(series.displayTitle).font(.caption.weight(.semibold)).lineLimit(2, reservesSpace: true)
                            }.contentShape(Rectangle())
                        }.buttonStyle(.plain).accessibilityLabel(series.displayTitle)
                    }
                }
            }
            status(items)
        }.padding(14).background(feed.gradient, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(feed.accent.color.opacity(0.18)))
            .padding(.horizontal, inset)
    }

    private func featured(_ items: [MangaBakaSeries]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            NavigationLink(value: DiscoveryFeedRoute(id: feed.id)) {
                HStack(alignment: .center, spacing: 12) {
                    VStack(alignment: .leading, spacing: 10) {
                        DiscoveryFeedIcon(feed: feed, size: 44)
                        Text(feed.name).font(.title2.bold()).lineLimit(2).multilineTextAlignment(.leading)
                        DiscoveryFeedChips(feed: feed, limit: 3)
                        HStack(spacing: 6) {
                            if let fresh = freshCount(items), fresh > 0 { DiscoveryFreshBadge(count: fresh, accent: feed.accent.color) }
                            Text(summary(items)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                        Label("View All", systemImage: "arrow.right").font(.subheadline.weight(.semibold)).foregroundStyle(feed.accent.color)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                    DiscoveryFeedCollage(series: items, accent: feed.accent.color, height: 136).frame(width: 150)
                }.padding(18)
                    .background {
                        ZStack {
                            Theme.surface
                            feed.gradient
                            RadialGradient(colors: [feed.accent.color.opacity(0.35), .clear], center: .topTrailing, startRadius: 4, endRadius: 260)
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 26, style: .continuous).stroke(feed.accent.color.opacity(0.22)))
                    .contentShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
            }.buttonStyle(.plain).accessibilityElement(children: .combine).accessibilityLabel(feed.name + ", " + summary(items))
                .accessibilityHint("Opens the feed").accessibilityIdentifier("discovery-feed-card")
            status(items)
        }.padding(.horizontal, inset)
    }

    private func compact(_ items: [MangaBakaSeries]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            NavigationLink(value: DiscoveryFeedRoute(id: feed.id)) {
                HStack(spacing: 12) {
                    DiscoveryFeedIcon(feed: feed, size: 40)
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            Text(feed.name).font(.headline).lineLimit(1)
                            if let fresh = freshCount(items), fresh > 0 { DiscoveryFreshBadge(count: fresh, accent: feed.accent.color) }
                        }
                        DiscoveryFeedChips(feed: feed, limit: 2)
                    }
                    Spacer(minLength: 6)
                    HStack(spacing: -16) {
                        ForEach(Array(items.prefix(3).enumerated()), id: \.element.id) { index, series in
                            MangaBakaCover(series: series, width: 34, cornerRadius: 6)
                                .overlay(RoundedRectangle(cornerRadius: 6).stroke(Theme.background, lineWidth: 2))
                                .zIndex(Double(3 - index))
                        }
                    }
                    Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundStyle(.tertiary)
                }.padding(12).background(Theme.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(feed.accent.color.opacity(0.2)))
                    .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            }.buttonStyle(.plain).accessibilityElement(children: .combine).accessibilityLabel(feed.name + ", " + summary(items))
                .accessibilityIdentifier("discovery-feed-card")
            status(items)
        }.padding(.horizontal, inset)
    }

    private func summary(_ items: [MangaBakaSeries]) -> String {
        if items.isEmpty { return state?.loading == true || state == nil ? L("Loading…") : L("No series yet") }
        let count = items.count >= DiscoveryFeedLoader.pageLimit ? L("\(items.count)+ series") : L("\(items.count) series")
        guard let updated = state?.updated else { return count }
        return count + L(" · updated \(updated.formatted(.relative(presentation: .named)))")
    }
    @ViewBuilder private func newMark(_ series: MangaBakaSeries) -> some View {
        if state?.fresh.contains(series.id) == true {
            Text("NEW").font(.system(size: 9, weight: .heavy)).foregroundStyle(.white)
                .padding(.horizontal, 6).padding(.vertical, 3).background(feed.accent.color, in: Capsule()).padding(6)
                .accessibilityLabel("New in this feed")
        }
    }
}

struct DiscoveryFreshBadge: View {
    let count: Int
    let accent: Color
    var body: some View {
        Text("\(count) new").font(.caption2.weight(.bold)).foregroundStyle(.white)
            .padding(.horizontal, 7).padding(.vertical, 3).background(accent, in: Capsule())
            .accessibilityLabel("\(count) new series")
    }
}

/// The whole feed, with its saved filters and sort already applied.
struct DiscoveryFeedView: View {
    @EnvironmentObject private var account: MangaBakaStore
    @EnvironmentObject private var preferences: AppStore
    @EnvironmentObject private var reading: MangaReadingStore
    @EnvironmentObject private var links: MangaSourceLinkStore
    @ObservedObject private var slot: DiscoveryFeedLoader.Slot
    private var loader: DiscoveryFeedLoader { .shared }
    @AppStorage(DiscoveryFeeds.storageKey) private var savedFeeds = ""
    @AppStorage(HomePreferences.storageKey) private var home = ""
    @AppStorage("explore.layout.reading.v1") private var explore = ""
    private var layoutChoice = SeriesLayoutChoice(.feeds)
    private var layout: String { layoutChoice.mode.rawValue }
    private var posters = PosterPreferences(.library)
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.dismiss) private var dismiss
    let id: UUID
    init(id: UUID) {
        self.id = id
        _slot = ObservedObject(wrappedValue: DiscoveryFeedLoader.shared.slot(id))
    }
    @State private var editor: DiscoveryFeedEditorRequest?
    /// The feed's further pages, and the series of the list that follows a short one.
    @State private var more: [MangaBakaSeries] = []
    @State private var beyond: [MangaBakaSeries] = []
    @State private var paging = DiscoveryFeedPaging()
    /// Goes up when the feed starts over, so an answer from before is left out.
    @State private var round = 0
    /// Several pages brought nothing to show: go on only when asked.
    @State private var paused = false
    @State private var shownSignature: String?
    @State private var loadingMore = false
    @State private var moreError: String?
    /// Goes up when a full record shows or hides a series.
    @State private var arrivals = 0
    @State private var shown = DiscoveryFeedShown()
    @State private var libraryHold = DiscoveryFeedLibraryHold()
    @State private var confirmDelete = false
    private var feed: DiscoveryFeed? { DiscoveryFeeds(saved: savedFeeds)[id] }

    var body: some View {
        Group {
            if let feed { content(feed) }
            else { ContentUnavailableView("Feed deleted", systemImage: "rectangle.stack.badge.minus", description: Text("This discovery feed no longer exists.")) }
        }.background(Theme.background).navigationBarTitleDisplayMode(.inline)
    }

    private var library: DiscoveryLibrary {
        libraryHold.value(settled: !account.loadingLibrary && !account.hasMoreLibrary) {
            DiscoveryFeedLibrary.make(account: account, reading: reading, links: links)
        }
    }
    private func visible(_ series: [MangaBakaSeries], _ feed: DiscoveryFeed) -> [MangaBakaSeries] {
        shown.visible(series, feed: feed, filter: preferences.mangaBakaContent, library: feed.excludeLibrary ? library : DiscoveryLibrary())
    }

    private func content(_ feed: DiscoveryFeed) -> some View {
        let state = slot.state
        let _ = arrivals
        let items = visible((state?.items ?? []) + more, feed)
        let own = Set(items.map(\.id))
        let after = visible(beyond, feed).filter { !own.contains($0.id) }
        let waiting = items.isEmpty && after.isEmpty && stillLooking(feed, state: state)
        return GeometryReader { geometry in
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    hero(feed, items: items, state: state, narrow: geometry.size.width < 600)
                    if let error = state?.error {
                        NoticeView(message: items.isEmpty ? error : L("Showing saved results. Couldn't refresh: \(error)")) {
                            Task { await reload(feed) }
                        }
                    }
                    if waiting || !items.isEmpty {
                        SeriesControlsRow(.feeds, identifier: "discovery-feed-layout", columnsIdentifier: "discovery-feed-columns") {
                            Text(items.isEmpty ? "Loading stories…" : "\(items.count.formatted()) series").font(.caption).foregroundStyle(.secondary)
                                .accessibilityIdentifier("discovery-feed-count")
                        }
                        if waiting { DiscoveryFeedSkeleton(list: layout == "list", posterWidth: posterWidth(in: geometry.size.width)) }
                        else { results(items, feed: feed, state: state, width: geometry.size.width, identifier: "discovery-feed") }
                    } else if after.isEmpty, !paused, let state, !state.loading, state.updated != nil, state.error == nil, moreError == nil {
                        nothing(feed)
                    }
                    if !after.isEmpty, let next = feed.query.query.onward {
                        onward(feed, next: next)
                        results(after, feed: feed, state: state, width: geometry.size.width, identifier: "discovery-feed-onward")
                    }
                    ending(feed, empty: items.isEmpty && after.isEmpty, waiting: waiting)
                    // Asked for a screen and a half early: the end isn't seen while MangaBaka answers.
                    AutomaticPageFooter(cursor: "\(round)-\(paging.cursor)", ready: canGoOn(feed, state: state), ahead: max(400, Double(geometry.size.height) * 1.5)) {
                        await next(feed)
                    }
                    MangaBakaAttribution().padding(.top, 8)
                }.padding(20).frame(maxWidth: 1180).frame(maxWidth: .infinity)
            }.refreshable { await reload(feed) }
        }
        .onReceive(MangaBakaCatalogDetails.shared.arrived) { ids in if shown.changed(by: ids) { arrivals += 1 } }
        .navigationTitle(feed.name)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button("Edit feed", systemImage: "slider.horizontal.3") { editor = .edit(feed) }
                    NavigationLink(value: MangaBakaBrowseRoute(query: feed.query.query)) {
                        Label("Open in Discovery", systemImage: "magnifyingglass")
                    }
                    Toggle(isOn: Binding(get: { DiscoveryFeedPins.home(feed.id, saved: home) }, set: { DiscoveryFeedPins.setHome(feed.id, $0) })) {
                        Label("Pin to Home", systemImage: "house")
                    }
                    Toggle(isOn: Binding(get: { DiscoveryFeedPins.explore(feed.id, saved: explore) }, set: { DiscoveryFeedPins.setExplore(feed.id, $0) })) {
                        Label("Pin to Explore", systemImage: "safari")
                    }
                    Toggle(isOn: Binding(get: { feed.favorite }, set: { on in DiscoveryFeedActions.update { $0.setFavorite(feed.id, on) } })) {
                        Label("Favorite", systemImage: "star")
                    }
                    Divider()
                    Button("Delete feed", systemImage: "trash", role: .destructive) { confirmDelete = true }
                } label: { Image(systemName: "ellipsis.circle") }
                    .accessibilityLabel("Feed options").accessibilityIdentifier("discovery-feed-options")
            }
        }
        .discoveryFeedEditor($editor)
        .confirmationDialog("Delete “\(feed.name)”?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete feed", role: .destructive) { DiscoveryFeedActions.delete(feed.id); dismiss() }
        } message: { Text("The feed is removed from Home and Explore. Your library isn't changed.") }
        .task(id: feed.query.signature(contentFilter: preferences.mangaBakaContent, limit: DiscoveryFeedLoader.pageLimit)) {
            // Runs again on every return to this page: only a changed feed starts over.
            let signature = feed.query.signature(contentFilter: preferences.mangaBakaContent, limit: DiscoveryFeedLoader.pageLimit)
            if shownSignature != signature {
                shownSignature = signature
                startOver()
            }
            await loader.load(feed, api: account.api, contentFilter: preferences.mangaBakaContent)
        }
        .onDisappear { loader.markSeen(feed.id) }
    }

    private func hero(_ feed: DiscoveryFeed, items: [MangaBakaSeries], state: DiscoveryFeedLoader.State?, narrow: Bool) -> some View {
        // A phone has no room for the covers beside everything: they ran over the name.
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 16) {
                VStack(alignment: .leading, spacing: 10) {
                    DiscoveryFeedIcon(feed: feed, size: narrow ? 44 : 52)
                    Text(feed.name).font(narrow ? .title.bold() : .largeTitle.bold()).lineLimit(2).minimumScaleFactor(0.7).accessibilityAddTraits(.isHeader)
                        .accessibilityIdentifier("discovery-feed-title")
                    if !narrow { facts(feed, state: state) }
                }.frame(maxWidth: .infinity, alignment: .leading)
                DiscoveryFeedCollage(series: items, accent: feed.accent.color, height: narrow ? 92 : 150, limit: narrow ? 3 : 4).frame(width: narrow ? 126 : 160)
            }
            if narrow { facts(feed, state: state) }
        }.padding(narrow ? 16 : 20)
            .background { ZStack { Theme.surface; feed.gradient } }
            .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 28, style: .continuous).stroke(feed.accent.color.opacity(0.22)))
    }

    private func nothing(_ feed: DiscoveryFeed) -> some View {
        ContentUnavailableView {
            Label("No series yet", systemImage: "sparkle.magnifyingglass")
        } description: {
            Text(feed.excludeLibrary ? "Everything that matches is already in your library. Turn off “Leave out my library” to see it." : "Nothing matches these filters right now. New series appear here as they're added.")
        } actions: { Button("Edit feed") { editor = .edit(feed) }.buttonStyle(.borderedProminent).tint(feed.accent.color) }
    }
    /// Between a short selection and the list that follows it.
    private func onward(_ feed: DiscoveryFeed, next: MangaBakaQuery) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(next.shelf.label).wideText(20).accessibilityAddTraits(.isHeader).accessibilityIdentifier("discovery-feed-onward-title")
            Text("MangaBaka's “\(feed.query.query.shelf.label)” is a short list, and that was all of it. This one goes on.")
                .font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }.padding(.top, 8)
    }
    /// What stands at the end: the next page on its way, or why nothing more comes.
    @ViewBuilder private func ending(_ feed: DiscoveryFeed, empty: Bool, waiting: Bool) -> some View {
        if loadingMore, !waiting { ProgressView().frame(maxWidth: .infinity).padding(.vertical, 6).accessibilityLabel("Loading more") }
        if let moreError { NoticeView(message: moreError) { Task { await next(feed) } } }
        if paused {
            VStack(spacing: 10) {
                Text("The next \(DiscoveryFeedPaging.emptyPages) pages brought nothing new to show.")
                    .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
                Button("Look further") { paused = false; Task { await next(feed) } }.buttonStyle(.bordered).accessibilityIdentifier("discovery-feed-further")
            }.frame(maxWidth: .infinity)
        } else if paging.ended, !loadingMore, !empty {
            Text("That's every series MangaBaka has for this feed.").font(.footnote).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity).accessibilityIdentifier("discovery-feed-end")
        }
    }

    @ViewBuilder private func facts(_ feed: DiscoveryFeed, state: DiscoveryFeedLoader.State?) -> some View {
        DiscoveryFeedChips(feed: feed, limit: 6, wraps: true)
        HStack(spacing: 6) {
            Label(feed.query.sortLabel, systemImage: "arrow.up.arrow.down")
            if feed.excludeLibrary { Label("Not in my library", systemImage: "books.vertical") }
        }.font(.caption).foregroundStyle(.secondary).labelStyle(.titleAndIcon)
        // Its line is there from the start: the page below would move down when it came.
        HStack(spacing: 4) {
            Text(state?.updated.map { L("Updated \($0.formatted(.relative(presentation: .named)))") } ?? " ")
            if state?.loading == true, state?.updated != nil { ProgressView().controlSize(.mini) }
        }.font(.caption2).foregroundStyle(.tertiary).frame(minHeight: 16)
    }

    private func posterWidth(in width: CGFloat) -> CGFloat {
        posters.seriesRowWidth(in: min(1180, width) - 40, accessible: textSize.isAccessibilitySize)
    }
    @ViewBuilder private func results(_ items: [MangaBakaSeries], feed: DiscoveryFeed, state: DiscoveryFeedLoader.State?, width: CGFloat, identifier: String) -> some View {
        if layout == "list" {
            let cover = posterWidth(in: width)
            SeriesList(items: items, identifier: identifier + "-list") { series in
                NavigationLink(value: MangaBakaSeriesRoute(series: series)) {
                    MangaBakaListRow(series: series, posterWidth: cover).overlay(alignment: .topTrailing) { newMark(series, feed: feed, state: state) }
                }.buttonStyle(.plain)
            }
        } else {
            SeriesGrid(items, collection: .feeds, identifier: identifier + "-grid", ahead: CoversToCome(byWidth: true) { .address($0.coverURL) }) { series in
                NavigationLink(value: MangaBakaSeriesRoute(series: series)) {
                    MangaBakaGridCard(series: series).overlay(alignment: .topTrailing) { newMark(series, feed: feed, state: state) }
                }.buttonStyle(.plain)
            }
        }
    }
    @ViewBuilder private func newMark(_ series: MangaBakaSeries, feed: DiscoveryFeed, state: DiscoveryFeedLoader.State?) -> some View {
        if state?.fresh.contains(series.id) == true {
            Text("NEW").font(.system(size: 9, weight: .heavy)).foregroundStyle(.white)
                .padding(.horizontal, 6).padding(.vertical, 3).background(feed.accent.color, in: Capsule()).padding(6)
                .accessibilityLabel("New in this feed")
        }
    }

    /// Nothing to show yet, but it is on its way.
    private func stillLooking(_ feed: DiscoveryFeed, state: DiscoveryFeedLoader.State?) -> Bool {
        guard let state else { return true }
        guard state.error == nil, moreError == nil, !paused else { return false }
        if state.loading || state.updated == nil { return true }
        return !state.items.isEmpty && paging.next(feed.query.query) != nil
    }
    private func startOver() {
        round += 1; more = []; beyond = []; paging = DiscoveryFeedPaging(); paused = false; moreError = nil
    }
    private func reload(_ feed: DiscoveryFeed) async {
        startOver()
        await loader.load(feed, api: account.api, contentFilter: preferences.mangaBakaContent, refresh: true)
    }
    private func canGoOn(_ feed: DiscoveryFeed, state: DiscoveryFeedLoader.State?) -> Bool {
        guard let state, state.updated != nil, !state.items.isEmpty, !loadingMore, !paused, moreError == nil else { return false }
        return paging.next(feed.query.query) != nil
    }
    /// The next page, and the ones after it for as long as they bring nothing to show.
    private func next(_ feed: DiscoveryFeed) async {
        guard !loadingMore else { return }
        loadingMore = true; moreError = nil
        defer { loadingMore = false }
        let started = round
        for _ in 0..<DiscoveryFeedPaging.emptyPages {
            guard let step = paging.next(feed.query.query) else { return }
            do {
                let response = try await account.api.browse(step.query, page: step.page, limit: DiscoveryFeedLoader.pageLimit,
                                                            contentFilter: preferences.mangaBakaContent)
                guard round == started, !Task.isCancelled else { return }
                var known = Set(((loader.state(feed.id)?.items ?? []) + more + beyond).map(\.id))
                let added = response.items.filter { known.insert($0.id).inserted }
                paging.took(step, count: response.items.count, hasNext: response.hasNext)
                if step.onward { beyond += added } else { more += added }
                if !visible(added, feed).isEmpty { return }
            } catch is CancellationError { return } catch let error as URLError where error.code == .cancelled { return } catch {
                if round == started { moreError = error.localizedDescription }
                return
            }
        }
        if paging.next(feed.query.query) != nil { paused = true }
    }
}

/// A feed's own actions, for its menu and for the Home and Explore menus that host it.
struct DiscoveryFeedMenu: View {
    @EnvironmentObject private var account: MangaBakaStore
    @EnvironmentObject private var preferences: AppStore
    let feed: DiscoveryFeed
    let edit: () -> Void
    var body: some View {
        NavigationLink(value: DiscoveryFeedRoute(id: feed.id)) { Label("View all", systemImage: "square.grid.2x2") }
        Button("Edit feed", systemImage: "slider.horizontal.3") { edit() }
        Button("Refresh", systemImage: "arrow.clockwise") {
            Task { await DiscoveryFeedLoader.shared.load(feed, api: account.api, contentFilter: preferences.mangaBakaContent, refresh: true) }
        }
        DiscoveryFeedStylePicker(feed: feed)
        NavigationLink(value: DiscoveryFeedManagerRoute()) { Label("All feeds", systemImage: "rectangle.stack") }
    }
}
