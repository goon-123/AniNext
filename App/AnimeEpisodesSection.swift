import SwiftUI
import AnimeCore

struct AnimeEpisodesSection: View {
    @EnvironmentObject private var store: AppStore
    let anime: Anime
    var refreshID = 0
    @Binding var appliedRefreshID: Int
    let play: (Int) -> Void
    let edit: () -> Void
    @State private var rows: [AnimeEpisodeMetadata] = []
    @State private var page = 0
    @State private var more = false
    @State private var loading = false
    @State private var error: String?
    @State private var nextPageFailed = false
    @State private var source: AnimeEpisodePage?
    @State private var requestID = UUID()
    @State private var displayLimit = 12
    /// Details of episodes further on, by page: a long series shows them without loading everything before them.
    @State private var further: [Int: [AnimeEpisodeMetadata]] = [:]
    @State private var furtherRefreshID = 0
    @AppStorage(EpisodeLayoutPreferences.styleKey) private var layoutStyle = ""
    @AppStorage(EpisodeLayoutPreferences.numbersKey) private var layoutNumbers = ""
    /// The episode on top of the numbers. Nil follows what's watched.
    @State private var chosen: Int?
    @AppStorage(AnimeEpisodeFilter.storageKey) private var defaultFilter = AnimeEpisodeFilter.unwatched.rawValue
    @State private var filter: AnimeEpisodeFilter?
    @State private var query = ""
    @AppStorage(EpisodeOrderPreferences.storageKey) private var episodeOrder = ""
    @State private var searching = false
    @State private var optionsShown = false
    @FocusState private var searchFocused: Bool
    /// Newest first is remembered for each anime.
    private var newest: Bool { EpisodeOrderPreferences(saved: episodeOrder).newestFirst(anime.id) }
    private func setNewest(_ value: Bool) {
        var order = EpisodeOrderPreferences(saved: episodeOrder)
        order.set(value, for: anime.id)
        withAnimation(.snappy(duration: 0.25)) { episodeOrder = order.saved }
    }
    private var layoutChoice: EpisodeLayoutPreferences { EpisodeLayoutPreferences(style: layoutStyle, numbers: layoutNumbers, wide: PhoneDesign.wide) }
    private var layout: AnimeEpisodeLayout { layoutChoice.layout(for: anime.id) }
    private func changeLayout(_ change: (inout EpisodeLayoutPreferences) -> Void) {
        var choice = layoutChoice
        change(&choice)
        withAnimation(.snappy(duration: 0.25)) { layoutStyle = choice.style; layoutNumbers = choice.numbers }
    }
    @State private var trackingError: String?
    @State private var upcomingExpanded = false
    @State private var upcomingLimit = 6
    private var activeFilter: AnimeEpisodeFilter { filter ?? AnimeEpisodeFilter.defaultValue(saved: defaultFilter) }
    /// Numbers always shows every episode.
    private var listFilter: AnimeEpisodeFilter { layout == .numbers ? .all : activeFilter }
    private var searchText: String { query.trimmingCharacters(in: .whitespaces) }
    private var currentFilterBinding: Binding<AnimeEpisodeFilter> {
        Binding(get: { activeFilter }, set: { filter = $0 })
    }
    private var isDefaultFilter: Bool { activeFilter == AnimeEpisodeFilter.defaultValue(saved: defaultFilter) }
    private var trackingBusy: Bool { store.savingMedia.contains(anime.id) || (store.isSignedIn && (store.loadingLibrary || store.savedAt == nil)) }
    private var watched: Int { store.entry(for: anime.id)?.progressValue ?? 0 }
    private var available: [AnimeEpisodeMetadata] {
        AnimeEpisodeReleaseGroups.listedEpisodes(anime: anime, metadata: rows + further.values.joined(), watched: watched)
    }
    private func filtered(_ episodes: [AnimeEpisodeMetadata]) -> [AnimeEpisodeMetadata] {
        let values = episodes.filter {
            listFilter.includes(episode: $0.number, watchedThrough: watched) &&
            (query.isEmpty || ("\($0.number) " + ($0.title ?? "")).localizedCaseInsensitiveContains(query))
        }
        return newest ? Array(values.reversed()) : values
    }
    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            if AnimePremiere.defersEpisodes(for: anime, now: context.date) {
                premiereCard
            } else {
                episodeContent(now: context.date)
                    .task(id: "\(anime.id)-\(refreshID)") { await load(reset: true, refresh: refreshID != appliedRefreshID) }
            }
        }
        // A container: without `.contain` the tag would replace the search
        // field's and the rows' own tags.
        .accessibilityElement(children: .contain).accessibilityIdentifier("anime-episodes")
        .onChange(of: listFilter) { _, _ in resetLimits() }
        .onChange(of: layout) { _, _ in resetLimits() }
        .onChange(of: query) { _, _ in resetLimits() }
        .onChange(of: upcomingExpanded) { _, expanded in if !expanded { upcomingLimit = 6 } }
    }
    private var premiereCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Episode 1 premiere", systemImage: "calendar.badge.clock").font(.headline)
            if let date = AnimePremiere.exactAiring(for: anime) {
                Text(date.formatted(.dateTime.month(.wide).day().year().hour().minute())).font(.title3.bold())
                HStack(spacing: 4) {
                    Text("Airs in")
                    Text(date, style: .relative).monospacedDigit()
                }.font(.subheadline).foregroundStyle(Theme.accent)
            } else {
                Text(AnimePremiere.dateLabel(for: anime)).font(.title3.bold())
                Text("Exact airing time has not been announced.").font(.caption).foregroundStyle(.secondary)
            }
            Text("Episode details will be available when the series begins airing.")
                .font(.subheadline).foregroundStyle(.secondary)
        }.frame(maxWidth: .infinity, alignment: .leading).companionPanel()
            .accessibilityElement(children: .combine).accessibilityIdentifier("anime-premiere")
    }
    private func episodeContent(now: Date) -> some View {
        let groups = AnimeEpisodeReleaseGroups(anime: anime, episodes: available, now: now)
        let aired = filtered(groups.aired)
        let narrowed = listFilter != .all || !searchText.isEmpty
        let last = groups.aired.last?.number ?? 0
        let top = chosen ?? EpisodeNumberRanges.start(watched: watched, through: last)
        let asNumbers = layout == .numbers && searchText.isEmpty
        let wanted = furtherPages(groups, shown: asNumbers ? [top] : aired.prefix(displayLimit).map(\.number))
        return VStack(alignment: .leading, spacing: 14) {
            episodeHeader(now: now)
            if groups.hasUpcoming && listFilter != .watched { upcomingDisclosure(groups) }
            StickyListHeader { stuck in
                ChapterListToolbar(noun: ("episode", "episodes"), total: groups.aired.count, matching: narrowed ? aired.count : nil,
                                   descending: newest, filterCount: listFilter == .all ? 0 : 1, searching: searching, stuck: stuck,
                                   accent: Theme.accent, layoutSwitch: layoutSwitch(groups.aired.count),
                                   toggleSearch: {
                                       withAnimation(.snappy(duration: 0.25)) { searching.toggle() }
                                       if searching { searchFocused = true } else { query = "" }
                                   },
                                   flip: { setNewest(!newest) },
                                   openFilters: { optionsShown = true })
            } content: {
                VStack(alignment: .leading, spacing: 14) {
                    if searching {
                        TextField("Search loaded episodes or titles", text: $query).textFieldStyle(.roundedBorder).autocorrectionDisabled()
                            .focused($searchFocused).submitLabel(.search).staysAboveKeyboard(searchFocused, text: query)
                            .accessibilityIdentifier("anime-episode-search")
                    }
                    feedback
                    if aired.isEmpty && !loading { emptyEpisodes(groups) }
                    if asNumbers {
                        if let episode = groups.aired.first(where: { $0.number == top }) ?? groups.aired.last {
                            EpisodeNumbersView(numbers: groups.aired.map(\.number), newest: newest, watched: watched, signedIn: store.isSignedIn,
                                               episode: episode, choose: { chosen = $0 }, actions: { actions($0, released: true) })
                        }
                        pagination(visibleCount: 0)
                    } else {
                        LazyVStack(spacing: rowSpacing) {
                            ForEach(Array(aired.prefix(displayLimit))) { episode in episodeRow(episode, released: true) }
                        }
                        pagination(visibleCount: aired.count)
                    }
                }.padding(.top, 6)
            }
            attribution
        }
        .task(id: FurtherDetails(pages: wanted, refresh: refreshID)) { await loadFurther(wanted) }
        .sheet(isPresented: $optionsShown) {
            EpisodeListOptionsSheet(layout: Binding(get: { layout }, set: { value in changeLayout { $0.choose(value, for: anime.id) } }),
                                    filter: currentFilterBinding, newest: Binding(get: { newest }, set: { setNewest($0) }),
                                    defaultFilter: AnimeEpisodeFilter.defaultValue(saved: defaultFilter),
                                    makeDefault: { defaultFilter = activeFilter.rawValue })
        }
    }
    /// A long series offers its numbers next to the search, and Numbers the way back.
    private func layoutSwitch(_ count: Int) -> ChapterListToolbar.LayoutSwitch? {
        let numbers = layout == .numbers
        guard numbers || count > AnimeEpisodeLayout.longSeries else { return nil }
        return .init(symbol: numbers ? "list.bullet" : "square.grid.3x3", label: numbers ? L("Show as a list") : L("Show as numbers"),
                     id: "episode-layout-switch", action: { changeLayout { $0.setNumbers(!numbers, for: anime.id) } })
    }
    private func episodeHeader(now: Date) -> some View {
        HStack {
            Text("Episodes").font(.title2.bold()).accessibilityAddTraits(.isHeader)
            if let count = anime.releasedEpisodeCount(at: now) {
                Text("\(count) aired").font(.caption.weight(.semibold).monospacedDigit())
                    .padding(.horizontal, 10).padding(.vertical, 5).background(Theme.accent.opacity(0.12), in: Capsule())
            }
            Spacer()
        }
    }
    private var feedback: some View {
        VStack(alignment: .leading, spacing: 8) {
            if loading && rows.isEmpty { ProgressView("Loading episode details…").font(.caption) }
            if let error {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "info.circle").foregroundStyle(.secondary)
                    Text(error).font(.caption).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
                    Button("Retry") { Task { await load(reset: !nextPageFailed, refresh: true) } }.font(.caption.weight(.semibold)).disabled(loading)
                }.padding(.vertical, 6)
            }
            if let trackingError { Text(trackingError).font(.caption).foregroundStyle(.orange).accessibilityIdentifier("episode-tracking-error") }
            TrackingFeedback(anime: anime)
        }
    }
    private func emptyEpisodes(_ groups: AnimeEpisodeReleaseGroups) -> some View {
        Text(emptyMessage(groups))
            .font(.subheadline).foregroundStyle(.secondary)
    }
    private func emptyMessage(_ groups: AnimeEpisodeReleaseGroups) -> String {
        if groups.aired.isEmpty {
            return groups.hasUpcoming ? L("No released episodes are listed yet.") : L("Episode details have not been announced.")
        }
        if listFilter == .unwatched && query.isEmpty {
            if let released = anime.releasedEpisodeCount(), watched >= released {
                return L("You're caught up. Use the filters to view watched episodes.")
            }
            if more { return L("No unwatched episodes in the pages loaded so far.") }
        }
        return L("No released episodes match these filters.")
    }
    private func actions(_ number: Int, released: Bool) -> EpisodeActions {
        EpisodeActions(number: number, watched: number <= watched, released: released,
            canTrack: released && !trackingBusy, signedIn: store.isSignedIn,
            play: { play(number) }, setWatched: { track(number, asWatched: $0) })
    }
    private var rowSpacing: CGFloat { layout == .cards ? 12 : 0 }
    @ViewBuilder private func episodeRow(_ episode: AnimeEpisodeMetadata, released: Bool) -> some View {
        if layout == .cards { AnimeEpisodeCard(episode: episode, actions: actions(episode.number, released: released)) }
        else { SlimEpisodeRow(episode: episode, actions: actions(episode.number, released: released), next: released && episode.number == watched + 1) }
    }
    private func upcomingDisclosure(_ groups: AnimeEpisodeReleaseGroups) -> some View {
        DisclosureGroup(isExpanded: $upcomingExpanded) {
            upcomingRows(groups)
        } label: {
            upcomingLabel(groups)
        }.companionPanel(padding: 12).accessibilityIdentifier("episodes-upcoming")
    }
    private func upcomingLabel(_ groups: AnimeEpisodeReleaseGroups) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            if let next = groups.next {
                Text("Next: Episode \(next.episode)").font(.subheadline.weight(.semibold))
                Text("Airs \(next.date.formatted(.dateTime.month(.abbreviated).day().hour().minute()))")
                    .font(.caption).foregroundStyle(.secondary)
            } else if let next = groups.upcoming.first {
                Text("Upcoming: Episode \(next.number)").font(.subheadline.weight(.semibold))
                Text(next.dateLabel.map { L("Airs \($0)") } ?? L("Air date not announced"))
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                Text("Upcoming episodes").font(.subheadline.weight(.semibold))
            }
            Text(groups.unairedCount.map { L("\($0) unaired · Expand for details") } ?? L("Expand upcoming episode details"))
                .font(.caption2).foregroundStyle(.secondary)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
    private func upcomingRows(_ groups: AnimeEpisodeReleaseGroups) -> some View {
        let episodes = filtered(groups.upcoming)
        return LazyVStack(spacing: rowSpacing) {
            if episodes.isEmpty { Text("More episode details have not been announced.").font(.caption).foregroundStyle(.secondary) }
            ForEach(Array(episodes.prefix(upcomingLimit))) { episode in episodeRow(episode, released: false) }
            if episodes.count > upcomingLimit {
                Button("Show more upcoming episodes") { upcomingLimit += 24 }.frame(minHeight: 44)
            }
        }.padding(.top, 12)
    }
    @ViewBuilder private func pagination(visibleCount: Int) -> some View {
        if loading && !rows.isEmpty { ProgressView("Loading episode details…").font(.caption) }
        AutomaticPageFooter(cursor: "\(page)-\(displayLimit)",
            ready: !loading && (visibleCount > displayLimit || (moreWanted && error == nil))) {
            if visibleCount > displayLimit { displayLimit += 24 }
            else { await load(reset: false) }
        }.id("\(anime.id)-\(refreshID)-\(listFilter)-\(query)-\(newest)")
    }
    /// Every released episode is listed once their number is known, and the shown ones bring their own details.
    private var moreWanted: Bool { more && (anime.releasedEpisodeCount() == nil || !searchText.isEmpty) }
    @ViewBuilder private var attribution: some View {
        if let source {
            Link(L("Episode metadata · \(source.source)"), destination: source.sourceURL).font(.caption2).foregroundStyle(.secondary)
            if let notice = source.notice { Text(notice).font(.caption2).foregroundStyle(.secondary) }
        }
    }
    private func resetLimits() { displayLimit = 12; upcomingLimit = 6 }
    private func track(_ number: Int, asWatched: Bool) {
        let episode = available.first { $0.number == number } ?? AnimeEpisodeMetadata(number: number)
        guard AnimeEpisodeReleaseGroups.isReleased(episode, anime: anime) else { return }
        guard store.isSignedIn else { edit(); return }
        trackingError = nil
        Task {
            do {
                if asWatched { try await store.markWatched(anime: anime, through: episode.number) }
                else { try await store.markUnwatched(anime: anime, from: episode.number) }
            }
            catch { trackingError = error.localizedDescription }
        }
    }
    private struct FurtherDetails: Equatable { let pages: [Int]; let refresh: Int }
    /// Pages with the details of what's shown, past the ones loaded in order.
    private func furtherPages(_ groups: AnimeEpisodeReleaseGroups, shown: [Int]) -> [Int] {
        var wanted = shown
        if upcomingExpanded, let next = groups.next?.episode ?? groups.upcoming.first?.number { wanted.append(next) }
        return Set(wanted.map { AnimeEpisodesClient.page(holding: $0) }).filter { $0 > max(1, page) }.sorted()
    }
    @MainActor private func loadFurther(_ pages: [Int]) async {
        let refresh = furtherRefreshID != refreshID
        for number in pages where refresh || further[number] == nil {
            if further[number] == nil, let saved = await store.episodeMetadata.cached(for: anime, page: number), !Task.isCancelled {
                further[number] = saved.episodes
            }
            guard !Task.isCancelled else { return }
            guard let result = try? await store.episodeMetadata.page(for: anime, page: number, refresh: refresh), !Task.isCancelled else { continue }
            further[number] = result.episodes
        }
        if !Task.isCancelled { furtherRefreshID = refreshID }
    }
    @MainActor private func load(reset: Bool, refresh: Bool = false) async {
        guard !AnimePremiere.defersEpisodes(for: anime) else {
            requestID = UUID(); rows = []; more = false; loading = false; error = nil; source = nil
            appliedRefreshID = refreshID; return
        }
        guard !loading || reset else { return }
        let attempt = UUID(); requestID = attempt; loading = true; error = nil; nextPageFailed = false
        let next = reset ? 1 : page + 1
        defer { if requestID == attempt { loading = false } }
        if reset, let saved = await store.episodeMetadata.cached(for: anime), requestID == attempt, !Task.isCancelled {
            rows = saved.episodes; source = saved; more = saved.hasMore; page = 1
        }
        do {
            if reset {
                for try await result in await store.episodeMetadata.firstPageUpdates(for: anime, refresh: refresh) {
                    try Task.checkCancellation()
                    guard requestID == attempt else { return }
                    rows = result.episodes
                    source = result; page = 1; more = result.hasMore
                }
                try Task.checkCancellation()
                guard requestID == attempt else { return }
                appliedRefreshID = refreshID
            } else {
                let result = try await store.episodeMetadata.page(for: anime, page: next, refresh: refresh)
                try Task.checkCancellation()
                guard requestID == attempt else { return }
                var ids = Set(rows.map(\.number))
                let additions = result.episodes.filter { ids.insert($0.number).inserted }
                if additions.isEmpty && result.hasMore { throw ServiceError.message(L("No new episode details were returned. Try again.")) }
                rows += additions
                rows.sort { $0.number < $1.number }
                source = result; page = next; more = result.hasMore
                displayLimit += 24
            }
        } catch is CancellationError {} catch {
            if requestID == attempt { nextPageFailed = !reset; self.error = error.localizedDescription }
        }
    }
}

/// Which episodes show and in what order, applied as they change.
private struct EpisodeListOptionsSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Binding var layout: AnimeEpisodeLayout
    @Binding var filter: AnimeEpisodeFilter
    @Binding var newest: Bool
    let defaultFilter: AnimeEpisodeFilter
    let makeDefault: () -> Void
    @State private var saved = 0
    var body: some View {
        AppNavigationStack {
            List {
                Section {
                    Picker("Layout", selection: $layout) {
                        ForEach(AnimeEpisodeLayout.allCases) { Text($0.title).tag($0) }
                    }.pickerStyle(.segmented).accessibilityIdentifier("episode-layout-picker")
                } header: { Text("Layout") } footer: {
                    Text(layout == .numbers ? "Only for this anime. Green numbers are watched."
                         : "For every anime. Numbers is chosen for one anime at a time and suits long ones.")
                }
                if layout != .numbers {
                    Section("Show") {
                        Picker("Show", selection: $filter) {
                            ForEach(AnimeEpisodeFilter.allCases) { Text($0.title).tag($0) }
                        }.pickerStyle(.segmented).accessibilityIdentifier("episode-filter-picker")
                    }
                }
                Section {
                    Picker("Order", selection: $newest) {
                        Label("Oldest first", systemImage: "arrow.up").tag(false)
                        Label("Newest first", systemImage: "arrow.down").tag(true)
                    }.pickerStyle(.inline).labelsHidden().accessibilityIdentifier("episode-order-picker")
                } header: { Text("Order") } footer: { Text("Remembered for this anime. The arrow above the list flips it too.") }
                Section {
                    if layout != .numbers {
                        Button { makeDefault(); saved += 1 } label: {
                            Label(filter == defaultFilter ? "Default: \(filter.title)" : "Make \(filter.title) the default for every anime",
                                  systemImage: filter == defaultFilter ? "checkmark.circle" : "pin")
                        }.disabled(filter == defaultFilter).accessibilityIdentifier("episode-save-default-filter")
                    }
                    if filter != defaultFilter || newest {
                        Button("Reset", systemImage: "arrow.counterclockwise") { filter = defaultFilter; newest = false }
                            .accessibilityIdentifier("episode-options-reset")
                    }
                }
            }
            .navigationTitle("Episodes").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() }.fontWeight(.semibold) } }
            .sensoryFeedback(.selection, trigger: filter)
            .sensoryFeedback(.selection, trigger: layout)
            .sensoryFeedback(.selection, trigger: newest)
            .sensoryFeedback(.success, trigger: saved)
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .tint(Theme.accent)
    }
}

private struct AnimeEpisodeCard: View {
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.dynamicTypeSize) private var textSize
    let episode: AnimeEpisodeMetadata
    let actions: EpisodeActions
    private var watched: Bool { actions.watched }
    private var canPlay: Bool { actions.released }
    @State private var expanded = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var width: CGFloat { sizeClass == .regular ? 180 : 108 }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if textSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 12) { thumbnail; HStack { labels; playButton } }
            } else {
                HStack(alignment: .center, spacing: 12) { thumbnail; labels; playButton }
            }
            if let overview = episode.overview {
                Text(overview).font(.subheadline).foregroundStyle(.secondary).lineLimit(expanded ? nil : 2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }.padding(14).frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.radius))
            .overlay { RoundedRectangle(cornerRadius: Theme.radius).strokeBorder(watched ? Theme.accent.opacity(0.55) : Theme.border, lineWidth: watched ? 1.5 : 1) }
            .animation(AppMotion.content(reduceMotion), value: watched)
            .accessibilityIdentifier("episode-row-\(episode.number)")
            .accessibilityValue(actions.state)
            .contentShape(RoundedRectangle(cornerRadius: Theme.radius))
            .contextMenu { EpisodeMenu(actions: actions) }
            .accessibilityHint("Touch and hold for episode actions")
            .accessibilityAction(named: Text(watched ? "Mark unwatched" : "Mark watched")) {
                if actions.canTrack { actions.setWatched(!watched) }
            }
    }
    private var thumbnail: some View {
        ArtworkImage(url: episode.imageURL, pointSize: width) { $0.resizable().scaledToFill() } placeholder: {
            EpisodeArtworkPlaceholder(number: episode.number)
        }.frame(width: width, height: width * 9 / 16).clipped().clipShape(RoundedRectangle(cornerRadius: 10))
            .accessibilityHidden(true)
    }
    private var labels: some View {
        Button { withAnimation(AppMotion.content(reduceMotion)) { expanded.toggle() } } label: {
        VStack(alignment: .leading, spacing: 5) {
            if watched {
                Label("Watched", systemImage: "checkmark.circle.fill").font(.caption2.bold())
                    .foregroundStyle(Theme.accent).padding(.horizontal, 9).padding(.vertical, 5)
                    .background(Theme.accent.opacity(0.16), in: Capsule())
                    .accessibilityIdentifier("episode-watched-\(episode.number)")
            }
            HStack(spacing: 5) {
                Text("Episode \(episode.number)").font(.headline).foregroundStyle(.primary)
                if episode.overview != nil { Image(systemName: expanded ? "chevron.up" : "chevron.down").font(.caption2).foregroundStyle(.secondary) }
            }
            if let title = episode.title { Text(title).font(.subheadline).foregroundStyle(.secondary).lineLimit(3) }
            else if episode.overview == nil { Text("Episode details not supplied").font(.caption).foregroundStyle(.secondary) }
            let facts = [episode.dateLabel, episode.runtime.map { L("\($0) min") }].compactMap { $0 }
            if !facts.isEmpty { Text(facts.joined(separator: " · ")).font(.caption).foregroundStyle(.secondary) }
            if let rating = episode.rating {
                Label(rating.formatted(.number.precision(.fractionLength(1))) + "/10", systemImage: "star.fill")
                    .font(.caption2).foregroundStyle(Theme.highlight)
            }
            if episode.filler || episode.recap { Text(episode.filler ? "Filler" : "Recap").font(.caption2.weight(.semibold)).foregroundStyle(Theme.highlight) }
        }.frame(maxWidth: .infinity, alignment: .leading)
        }.buttonStyle(.plain).disabled(episode.overview == nil)
            .accessibilityHint(episode.overview == nil ? "Episode metadata" : "Tap to expand or shorten the synopsis")
    }
    private var playButton: some View {
        Button(action: actions.play) {
            Image(systemName: canPlay ? (watched ? "arrow.counterclockwise" : "play.fill") : "clock")
                .font(.headline).frame(width: 44, height: 44).background(Theme.accent.opacity(0.12), in: Circle())
        }.buttonStyle(.plain).disabled(!canPlay).accessibilityLabel(actions.playLabel)
            .accessibilityIdentifier("episode-play-\(episode.number)").foregroundStyle(Theme.accent)
    }
}

private struct EpisodeArtworkPlaceholder: View {
    let number: Int
    var body: some View {
        ZStack {
            LinearGradient(colors: [Theme.accent.opacity(0.35), Color.indigo.opacity(0.2), Theme.surface], startPoint: .topLeading, endPoint: .bottomTrailing)
            Circle().stroke(Theme.accent.opacity(0.14), lineWidth: 14).frame(width: 78, height: 78).offset(x: 38, y: -22)
            HStack(alignment: .bottom) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("EP").font(.system(size: 9, weight: .bold)).tracking(2)
                    Text(String(format: "%02d", number)).font(.system(size: 26, weight: .bold, design: .rounded)).monospacedDigit().minimumScaleFactor(0.5).lineLimit(1)
                }
                Spacer(minLength: 2)
                Image(systemName: "play.rectangle.fill").font(.system(size: 20, weight: .regular)).opacity(0.45)
            }.foregroundStyle(Theme.accent).padding(10)
        }
    }
}
