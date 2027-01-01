import SwiftUI
import SafariServices
import AnimeCore

/// The latest anime news as a front page. For one series it lists that series'
/// headlines.
struct NewsView: View {
    var anime: Anime? = nil
    var initialCollection: NewsCollection = .latest
    var body: some View {
        GeometryReader { geometry in
            NewsScreen(anime: anime, initialCollection: initialCollection, viewport: SpotlightViewport(geometry))
        }.background(Theme.background)
    }
}

private struct NewsScreen: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.stackNavigator) private var navigator
    @EnvironmentObject private var mangaBaka: MangaBakaStore
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.dynamicTypeSize) private var typeSize
    let anime: Anime?
    let initialCollection: NewsCollection
    let viewport: SpotlightViewport
    @AppStorage("news.readingHistory") private var historyJSON = ""
    @AppStorage("news.reader.v1") private var readerJSON = ""
    @AppStorage("news.preferences.v1") private var preferencesJSON = ""
    @AppStorage("news.compact") private var compact = false
    @AppStorage("news.unreadOnly") private var unreadOnly = false
    @State private var seriesUnreadOnly = false
    @AppStorage("news.popularPeriod") private var periodValue = NewsPeriod.week.rawValue
    @State private var articles: [NewsArticle] = []
    /// Stories of adult publishers, which are only asked while adult anime is on.
    @State private var posts: [NewsArticle] = []
    @State private var postsProblem = false
    @State private var hasOlder = false
    @State private var olderProblem = false
    @State private var olderRound = 0
    @State private var loadingOlder = false
    @State private var query = NewsFeedQuery()
    @State private var loading = false
    @State private var appSettings = false
    @State private var feedSettings = false
    @State private var error: String?
    @State private var selected: NewsArticle?
    @State private var snapshot: NewsSnapshot?
    @State private var seriesSnapshot: SeriesNewsSnapshot?
    @State private var history = NewsReadingHistory()
    @State private var reader = NewsReaderState()
    @State private var preferences = NewsPreferences()
    @State private var appliedCollection = false
    @State private var library = NewsLibrary()
    @State private var libraryVersion = 0
    /// What the feeds, filters and library add up to, worked out away from the screen.
    @State private var page: NewsPage?
    @State private var searching = false
    @State private var header = HeaderPlace()
    @State private var playing: String?
    @State private var planned: [String: String] = [:]
    @State private var planning = Set<String>()
    @State private var choosing: NewsPlanningChoice?
    @State private var planProblem: String?
    /// The tapped notification this page is already opening.
    @State private var alertSeen: URL?

    /// Which library the names were taken from.
    private struct LibraryKey: Equatable { let entries: [LibraryEntry]; let written: Int; let adult: Bool; let content: String }
    private var libraryKey: LibraryKey {
        var written = Hasher()
        for entry in mangaBaka.library { written.combine(entry.id); written.combine(entry.state); written.combine(entry.series == nil) }
        return LibraryKey(entries: store.entries, written: written.finalize(), adult: store.includeAdult, content: store.mangaBakaContent.saved)
    }
    private struct PageKey: Equatable {
        let articles: [NewsArticle], query: NewsFeedQuery, preferences: NewsPreferences, reader: NewsReaderState, history: NewsReadingHistory, library: Int
    }
    private var pageKey: PageKey {
        PageKey(articles: articles + posts, query: effectiveQuery, preferences: shownPreferences, reader: reader, history: history, library: libraryVersion)
    }
    private var effectiveQuery: NewsFeedQuery {
        var value = query; value.unreadOnly = unreadFilter.wrappedValue
        return value
    }
    /// With the app's own adult setting, which goes for saved and read stories too.
    private var shownPreferences: NewsPreferences {
        var value = preferences; value.showsAdult = store.includeAdult
        // The headlines of one series come from the other publishers.
        if anime != nil { value.adultOnly = false }
        return value
    }
    /// The publishers to ask for posts right now.
    private var postSources: [NewsSource] {
        anime == nil && store.includeAdult ? shownPreferences.shownSources.filter(\.listsPosts) : []
    }
    private var unreadFilter: Binding<Bool> {
        anime == nil ? $unreadOnly : $seriesUnreadOnly
    }
    private var filtered: [NewsArticle] { page?.stories.flatMap(\.articles) ?? [] }
    private var hasFilters: Bool { query.topic != .all || query.source != nil || query.timeRange != .all || !query.text.isEmpty || unreadFilter.wrappedValue }
    private var usesRows: Bool { compact || !query.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    private var showsFeatured: Bool { !usesRows && query.sort == .newest }

    var body: some View {
        Group {
            if let anime, !store.isVisible(anime) { ContentUnavailableView("Adult content is hidden", systemImage: "eye.slash") }
            else if anime != nil { headlines.searchable(text: $query.text, prompt: L("Search stories and publishers")) }
            else { frontPage }
        }
        .navigationTitle(anime == nil ? "Anime News" : "Headlines")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { toolbar }
        .appSettingsSheet(isPresented: $appSettings)
        .task {
            if !appliedCollection { query.collection = initialCollection; appliedCollection = true }
            history = decode(historyJSON) ?? NewsReadingHistory()
            reader = decode(readerJSON) ?? NewsReaderState()
            preferences = decode(preferencesJSON) ?? NewsPreferences()
            var value = reader; value.migrate(history)
            if value != reader { readerJSON = encode(value); reader = value }
            await load()
            openAlert()
        }
        .task(id: libraryKey) {
            let anime = store.visibleEntries.filter { $0.status != .dropped }.compactMap(\.media), content = store.mangaBakaContent
            let written = mangaBaka.library.filter { $0.state != "dropped" }.compactMap(\.series).filter { $0.isVisible(contentFilter: content) }
            let names = await Task.detached(priority: .userInitiated) {
                NewsLibrary(anime.map(NewsLibraryTitle.init(anime:)) + written.map { NewsLibraryTitle(title: $0.displayTitle, aliases: $0.searchTitles) })
            }.value
            guard !Task.isCancelled else { return }
            library = names; libraryVersion += 1
        }
        .task(id: pageKey) {
            let articles = self.articles + self.posts, query = effectiveQuery, preferences = shownPreferences, reader = self.reader, history = self.history, library = self.library, anime = self.anime
            let made = await Task.detached(priority: .userInitiated) {
                NewsPage(articles: articles, query: query, preferences: preferences, reader: reader, history: history, library: library, series: anime.map(NewsLibraryTitle.init(anime:)))
            }.value
            guard !Task.isCancelled, page != made else { return }
            page = made
        }
        .task(id: postSources) { await loadPosts() }
        .task(id: soonRead) { await store.news.posts.prepare(soonRead) }
        .onChange(of: store.includeAdult) { _, adult in
            guard !adult else { return }
            if query.source?.isAdult == true { query.source = nil }
            if selected?.source.isAdult == true { selected = nil }
        }
        .onChange(of: readerJSON) { _, value in reader = decode(value) ?? NewsReaderState() }
        .onChange(of: historyJSON) { _, value in history = decode(value) ?? NewsReadingHistory() }
        .onChange(of: preferencesJSON) { _, value in preferences = decode(value) ?? NewsPreferences() }
        .onChange(of: scenePhase) { _, phase in if phase == .active { Task { await load(); openAlert(); await loadPosts() } } }
        .onReceive(NewsAlertCenter.shared.$opened) { url in
            guard let url, url != alertSeen else { return }
            alertSeen = url
            Task { await load(); openAlert() }
        }
        .refreshable {
            async let posts: Void = loadPosts(refresh: true)
            await load(refresh: true); await posts
        }
        .sheet(item: $selected) { NewsArticlePage(article: $0, stories: page?.stories.map(\.lead) ?? [], opened: recordRead) }
        .sheet(isPresented: $feedSettings) {
            NewsPreferencesView(preferences: Binding(get: { preferences }, set: { preferences = $0; preferencesJSON = encode($0) }), compact: $compact, showsAdult: store.includeAdult)
        }
        .sheet(item: $choosing) { choice in NewsPlanningView(choice: choice) { planned[choice.id] = $0 } }
        .alert("That didn\u{2019}t work", isPresented: Binding(get: { planProblem != nil }, set: { if !$0 { planProblem = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(planProblem ?? "") }
    }

    // MARK: The front page

    private var frontPage: some View {
        let stories = page?.stories ?? []
        let lead = compact || searching ? nil : stories.first
        let rest = lead == nil ? stories : Array(stories.dropFirst())
        let mine = query.collection == .latest && !hasFilters && !searching ? Array((page?.mine ?? []).prefix(10)) : []
        return ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if let lead {
                    NewsLead(story: lead, title: page?.titles[lead.id], isRead: isRead(lead), isSaved: isSaved(lead), viewport: viewport, header: header,
                             listen: stories.map(\.lead), plan: store.isSignedIn ? plan(for: lead) : nil, playing: $playing, actions: actions)
                } else {
                    Color.clear.frame(height: viewport.top + 8)
                    SpotlightTopMarker(top: viewport.top - Spotlight.header - 4, header: header).id("news-top")
                }
                VStack(alignment: .leading, spacing: 26) {
                    VStack(alignment: .leading, spacing: 12) {
                        if searching {
                            HStack(spacing: 10) {
                                SourceSearchField(text: $query.text, prompt: L("Search stories and publishers"), identifier: "news-search-field", opensKeyboard: true) {}
                                Button("Cancel") { searching = false; query.text = "" }.font(.body.weight(.semibold)).foregroundStyle(Theme.accent).frame(minHeight: 44).accessibilityIdentifier("news-search-cancel")
                            }
                        }
                        Picker("News collection", selection: $query.collection) {
                            ForEach(NewsCollection.allCases, id: \.self) { Text($0.label).tag($0) }
                        }.pickerStyle(.segmented).accessibilityIdentifier("news-collections")
                        topicChips
                    }
                    if let error { NoticeView(message: error) { Task { await load(refresh: true) } } }
                    if query.collection == .history { readingHighlights }
                    if !mine.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            HomeWidgetHeader(title: L("About your library"))
                            HomeShelf { ForEach(mine) { story in NewsLibraryCard(story: story, isRead: isRead(story), width: viewport.isWide ? 300 : 236, open: open) } }
                        }
                    }
                    if query.collection == .latest && !hasFilters && !searching { doors }
                    headlineList(rest, count: stories.count)
                }.padding(.horizontal, viewport.inset).padding(.top, lead == nil ? 0 : 18).padding(.bottom, 32)
            }.frame(width: viewport.width, alignment: .leading)
        }
        .environment(\.homeShelfInset, viewport.width < HomeView.maximumWidth ? viewport.inset : 0)
        .ignoresSafeArea(.container, edges: .top).scrollDismissesKeyboard(.interactively)
        .background(Theme.background).modifier(NewsBar(place: header, onPicture: lead != nil))
        .accessibilityIdentifier("news-list")
    }
    private var topicChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(NewsTopic.allCases, id: \.self) { topic in
                    Button { query.topic = topic } label: { SpotlightChip(title: topic.label, selected: query.topic == topic) }
                        .buttonStyle(.plain).accessibilityIdentifier("news-topic-\(topic.rawValue)")
                        .accessibilityAddTraits(query.topic == topic ? .isSelected : [])
                }
            }
        }.contentMargins(.horizontal, viewport.inset, for: .scrollContent).padding(.horizontal, -viewport.inset)
    }
    private var doors: some View {
        HStack(spacing: 12) {
            Button { navigator?.openSchedule() } label: { NewsDoor(title: L("Schedules"), detail: L("What airs this week"), symbol: "calendar", picture: doorPicture(0)) }
                .accessibilityLabel("Schedules").accessibilityIdentifier("news-open-schedule")
            NavigationLink(value: AnimeVisualsRoute(anime: nil)) { NewsDoor(title: L("Visuals"), detail: L("New key art"), symbol: "photo.on.rectangle", picture: doorPicture(1)) }
                .accessibilityLabel("Visuals").accessibilityIdentifier("news-open-visuals")
        }.buttonStyle(.plain)
    }
    /// Something on now, with its wide picture.
    private func doorPicture(_ index: Int) -> URL? {
        let pictures = store.watching.compactMap(\.media).compactMap { $0.bannerImage.flatMap(URL.init(string:)) }
        return pictures.indices.contains(index) ? pictures[index] : pictures.first
    }
    private func headlineList(_ stories: [NewsStory], count: Int) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(query.collection == .latest ? L("Headlines") : query.collection.label).wideText(21).accessibilityAddTraits(.isHeader)
                    if page != nil { Text(countText(count) + (stories.isEmpty && count > 0 ? L(", at the top of the page") : "")).font(.subheadline).foregroundStyle(.secondary).accessibilityIdentifier("news-results-count") }
                }
                Spacer(minLength: 6)
                if loading { ProgressView().controlSize(.small) }
                if hasFilters { Button("Reset") { resetFilters() }.font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accent).frame(minHeight: 44).accessibilityIdentifier("news-reset-filters") }
            }
            if query.collection == .forYou {
                VStack(alignment: .leading, spacing: 0) {
                    Text(L("Stories about your anime, manga and novels, and the topics you follow.") + (mangaBaka.hasMoreLibrary ? L(" Load more of your written library for more matches.") : "")).font(.subheadline).foregroundStyle(.secondary)
                    Button("Choose your interests") { feedSettings = true }.font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accent).buttonStyle(.plain).frame(minHeight: 44).accessibilityIdentifier("news-choose-interests")
                }
            }
            if (loading || page == nil) && count == 0 && (query.collection == .latest || query.collection == .forYou) {
                ProgressView("Loading headlines…").frame(maxWidth: .infinity).padding(30)
            }
            let columns = viewport.width >= 900 && !typeSize.isAccessibilitySize ? 2 : 1
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 32, alignment: .top), count: columns), alignment: .leading, spacing: 0) {
                ForEach(stories) { row($0) }
            }
            if page != nil, count == 0, !loading || query.collection == .saved || query.collection == .history { empty }
            if offersOlder, count > 0 { olderStories }
            feedStatus
        }
    }
    /// The newest unread ones, so they open at once.
    private var soonRead: [NewsArticle] {
        guard !postSources.isEmpty, query.collection == .latest, let page else { return [] }
        return Array(page.stories.lazy.map(\.lead).filter { $0.source.listsPosts && !reader.isRead($0) }.prefix(4))
    }
    /// Only these publishers let the app look further back than their newest stories.
    private var offersOlder: Bool {
        hasOlder && !postSources.isEmpty && query.collection == .latest && query.sort == .newest && query.timeRange == .all && query.source?.listsPosts != false
    }
    @ViewBuilder private var olderStories: some View {
        // With a topic or words to look for, a page can bring nothing: then it waits for a tap.
        let waits = query.topic != .all || !query.text.isEmpty || unreadFilter.wrappedValue || olderProblem
        if waits {
            VStack(spacing: 8) {
                if olderProblem { Text("Older stories could not be loaded.").font(.subheadline).foregroundStyle(.secondary) }
                Button { Task { await loadOlder() } } label: {
                    if loadingOlder { ProgressView() } else { Text("Load older stories") }
                }.buttonStyle(.bordered).disabled(loadingOlder).accessibilityIdentifier("news-load-older")
            }.frame(maxWidth: .infinity).padding(.vertical, 12)
        } else {
            // Made when it comes near the screen, and asked again for every page while it stays there.
            LazyVStack { ProgressView().padding(20).frame(maxWidth: .infinity).task(id: olderRound) { await loadOlder() } }
        }
    }
    private func countText(_ count: Int) -> String {
        L(count, "1 story", "\(count) stories") + (query.source.map { " · " + $0.label } ?? "") + (unreadFilter.wrappedValue && query.collection != .history ? L(" · Unread") : "")
    }
    private func row(_ story: NewsStory) -> some View {
        NewsHeadlineRow(story: story, title: page?.titles[story.id], followed: query.collection == .forYou && page?.titles[story.id] == nil ? followedTopic(story) : nil,
                        compact: compact, isRead: isRead(story), isSaved: isSaved(story),
                        plan: store.isSignedIn ? plan(for: story) : nil, playing: $playing, actions: actions)
    }
    private var actions: NewsStoryActions {
        NewsStoryActions(open: open, openExternally: openExternal, save: { toggleSaved($0) }, markRead: { toggleRead($0) },
                         source: { query.source = $0 }, plan: { story in Task { await addToPlanning(story) } })
    }
    private func isRead(_ story: NewsStory) -> Bool { story.articles.contains(where: reader.isRead) }
    private func isSaved(_ story: NewsStory) -> Bool { story.articles.contains(where: reader.isSaved) }
    private func followedTopic(_ story: NewsStory) -> String? {
        NewsTopic.allCases.first { topic in topic != .all && preferences.followedTopics.contains(topic) && story.articles.contains(where: topic.matches) }.map { L("You follow \($0.label)") }
    }
    /// The story behind a tapped notification.
    private func openAlert() {
        let alerts = NewsAlertCenter.shared
        guard anime == nil, let url = alerts.opened else { return }
        let article = articles.first { $0.url == url }
        guard article != nil || !loading else { return }
        alerts.opened = nil; alertSeen = nil
        // It may have left the feeds since the notification came.
        if let article { open(article) }
        else if let source = NewsSource.allCases.first(where: { $0.accepts(url) }) { selected = NewsArticle(title: "", url: url, publishedAt: nil, imageURL: nil, source: source) }
    }

    // MARK: Add to Planning

    private func plan(for story: NewsStory) -> NewsPlanState? {
        guard let name = story.articles.lazy.compactMap(NewsAnnouncement.title).first else { return nil }
        if let done = planned[story.id] { return NewsPlanState(name: name, label: done, isDone: true, isBusy: false) }
        return NewsPlanState(name: name, label: L("Add to Planning"), isDone: false, isBusy: planning.contains(story.id))
    }
    @MainActor private func addToPlanning(_ story: NewsStory) async {
        guard let name = plan(for: story)?.name, planned[story.id] == nil, planning.insert(story.id).inserted else { return }
        defer { planning.remove(story.id) }
        do {
            let found = (try await store.aniList.search(name, includeAdult: store.includeAdult).media ?? []).filter { store.isVisible($0) }
            if let anime = NewsAnnouncement.match(name, in: found) {
                if store.entry(for: anime.id) != nil { planned[story.id] = L("In your library"); return }
                try await store.save(anime: anime, progress: 0, status: .planning)
                planned[story.id] = L("In Planning")
            } else { choosing = NewsPlanningChoice(id: story.id, name: name, found: found) }
        } catch is CancellationError {} catch { planProblem = error.localizedDescription }
    }

    // MARK: One series

    private var headlines: some View {
        let values = page?.stories.map(\.lead) ?? []
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 18) {
                masthead
                topicStrip
                filterSummary(count: values.count)
                feedStatus
                if let error { NoticeView(message: error) { Task { await load(refresh: true) } } }
                stories(values)
                if !values.isEmpty {
                    Text("You’re caught up with this selection. Pull down for the latest headlines.")
                        .font(.caption).foregroundStyle(.secondary).frame(maxWidth: .infinity).padding(.vertical, 12)
                }
            }.padding(18).readableContent(width: 1140)
        }.scrollDismissesKeyboard(.interactively).accessibilityIdentifier("news-list").background(Theme.background)
    }

    @ViewBuilder private var masthead: some View {
        if let anime {
            VStack(alignment: .leading, spacing: 8) {
                Text(anime.displayTitle).font(.title2.bold())
                Text("Series news from recent feeds and Anime Corner’s title search, including other seasons.").font(.caption).foregroundStyle(.secondary)
            }
        }
    }
    private var topicStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(NewsTopic.allCases, id: \.self) { topic in
                    Button { query.topic = topic } label: {
                        Label(topic.label, systemImage: topic.symbol).font(.caption.weight(.semibold))
                            .padding(.horizontal, 13).frame(minHeight: 44)
                            .background(query.topic == topic ? Color.cyan.opacity(0.2) : Theme.surface, in: Capsule())
                            .foregroundStyle(query.topic == topic ? Theme.accent : Color.primary)
                    }.buttonStyle(.plain).accessibilityIdentifier("news-topic-\(topic.rawValue)")
                        .accessibilityAddTraits(query.topic == topic ? .isSelected : [])
                }
            }
        }
    }
    private func filterSummary(count: Int) -> some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Latest headlines").font(.title3.bold())
                Text(countText(count))
                    .font(.caption).foregroundStyle(.secondary).accessibilityIdentifier("news-results-count")
            }
            Spacer(minLength: 6)
            if loading { ProgressView().controlSize(.small) }
            if hasFilters { Button("Reset") { resetFilters() }.font(.caption).accessibilityIdentifier("news-reset-filters") }
            filtersMenu(count: count) {
                Image(systemName: "line.3.horizontal.decrease").frame(width: 44, height: 44).background(Theme.surface, in: Circle())
            }
        }
    }
    /// The publishers News shows, the same ones as in Customize News. They stay chosen.
    private var publisherChoice: some View {
        let offered = store.includeAdult ? NewsSource.allCases : NewsSource.standard
        let onlyAdult = store.includeAdult && preferences.adultOnly
        return Section("Publishers") {
            if store.includeAdult {
                Toggle("Show only Fapservice", isOn: Binding(get: { preferences.adultOnly }, set: { on in
                    query.source = nil
                    preferences.adultOnly = on; preferencesJSON = encode(preferences)
                })).accessibilityIdentifier("news-only-adult")
            }
            if !onlyAdult { publisherToggles(offered) }
        }.menuActionDismissBehavior(.disabled)
    }
    @ViewBuilder private func publisherToggles(_ offered: [NewsSource]) -> some View {
        Toggle("All sources", isOn: Binding(get: { offered.allSatisfy(preferences.isOn) }, set: { _ in choose(offered, on: true) })).accessibilityIdentifier("news-publisher-all")
        ForEach(offered, id: \.self) { source in
            Toggle(source.label, isOn: Binding(get: { preferences.isOn(source) }, set: { choose([source], on: $0) })).accessibilityIdentifier("news-publisher-" + source.rawValue)
        }
    }
    private func choose(_ sources: [NewsSource], on: Bool) {
        // A look at one publisher would hide what is chosen here.
        query.source = nil
        for source in sources { preferences.turn(source, on: on) }
        preferencesJSON = encode(preferences)
    }
    private func filtersMenu(count: Int, @ViewBuilder label: () -> some View) -> some View {
        Menu {
            if anime == nil, query.collection == .latest || query.collection == .forYou { publisherChoice }
            else {
                // Saved and read stories come from every publisher: this only looks through them.
                Picker("Publisher", selection: $query.source) {
                    Text("All sources").tag(NewsSource?.none)
                    ForEach(NewsSource.standard + postSources.filter(\.isAdult), id: \.self) { Text($0.label).tag(Optional($0)) }
                }
            }
            Button("Customize news", systemImage: "slider.horizontal.3") { feedSettings = true }.accessibilityIdentifier(anime == nil ? "news-customize" : "news-customize-menu")
            Divider()
            // Menus of their own: with every choice listed the last rows were off an iPhone's screen.
            Picker("Published", selection: $query.timeRange) { ForEach(NewsTimeRange.allCases, id: \.self) { Text($0.label).tag($0) } }.pickerStyle(.menu)
            if query.collection != .history {
                Picker("Sort", selection: $query.sort) { ForEach(NewsSort.allCases, id: \.self) { Text($0.label).tag($0) } }.pickerStyle(.menu)
                Toggle("Unread only", isOn: unreadFilter).accessibilityIdentifier("news-unread-only")
            }
            Toggle("Compact layout", isOn: $compact)
            Divider()
            Button("Mark this selection as read", systemImage: "checkmark.circle") {
                var value = reader; for article in filtered { value.markRead(article) }; saveReader(value)
            }.disabled(count == 0)
            if anime == nil {
                Button("Read headlines aloud", systemImage: "speaker.wave.2") { NewsListening.shared.start(page?.stories.map(\.lead) ?? []) }.disabled(count == 0)
                Button("Refresh", systemImage: "arrow.clockwise") { Task { await load(refresh: true) } }.disabled(loading).accessibilityIdentifier("news-refresh")
            }
            if anime == nil { Button("Account and settings", systemImage: "gearshape") { appSettings = true } }
        } label: { label() }
            .accessibilityLabel("Filter and sort news").accessibilityIdentifier("news-sources")
    }
    @ViewBuilder private var feedStatus: some View {
        if anime != nil {
            VStack(alignment: .leading, spacing: 6) {
                if loading {
                    Label("Checking recent feeds and searching the series archive…", systemImage: "arrow.clockwise")
                } else if let seriesSnapshot {
                    if seriesSnapshot.unavailable {
                        Label(seriesSnapshot.isStale ? "Some publisher searches are unavailable. Showing available series headlines." : "Publisher title search is temporarily unavailable. Recent feed matches are still shown.", systemImage: "exclamationmark.circle")
                    } else {
                        Label("Includes Anime Corner title-search results beyond the latest feeds.", systemImage: "text.magnifyingglass")
                    }
                }
            }.font(.caption2).foregroundStyle(.secondary).accessibilityIdentifier("news-series-status")
        }
        if let snapshot, query.collection == .latest || query.collection == .forYou {
            VStack(alignment: .leading, spacing: 6) {
                if loading {
                    Label("Showing cached headlines while checking publishers…", systemImage: "arrow.clockwise")
                } else {
                    HStack(spacing: 5) {
                        Image(systemName: snapshot.isStale ? "clock.arrow.circlepath" : "checkmark.circle")
                        Text("Updated \(snapshot.updatedAt.formatted(.relative(presentation: .named)))")
                        Text("· \(NewsSource.standard.count - snapshot.unavailableSources.count) publishers available")
                    }
                    if !snapshot.unavailableSources.isEmpty {
                        Text((snapshot.isStale ? L("Keeping cached headlines. Unavailable: ") : L("Temporarily unavailable: ")) + snapshot.unavailableSources.joined(separator: ", "))
                    }
                }
                if postsProblem { Text(L("Temporarily unavailable: ") + postSources.map(\.label).joined(separator: ", ")) }
            }.font(.caption2).foregroundStyle(.secondary).accessibilityIdentifier("news-feed-status")
        }
    }
    @ViewBuilder private func stories(_ values: [NewsArticle]) -> some View {
        if !values.isEmpty {
            if showsFeatured, let first = values.first { card(first, featured: true) }
            let remaining = showsFeatured ? Array(values.dropFirst()) : values
            if usesRows {
                LazyVStack(spacing: 12) { ForEach(remaining) { card($0) } }
            } else {
                LazyVGrid(columns: sizeClass == .compact || typeSize.isAccessibilitySize ? [GridItem(.flexible())] : [GridItem(.adaptive(minimum: 290), spacing: 18)], alignment: .leading, spacing: 18) {
                    ForEach(remaining) { card($0) }
                }
            }
        } else if page != nil, !loading { empty }
    }
    private var empty: some View {
        VStack(spacing: 13) {
            Image(systemName: query.collection == .saved ? "bookmark" : "newspaper").font(.largeTitle).foregroundStyle(.secondary)
            Text(emptyTitle).font(.headline)
            Text(emptyMessage).font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
            if hasFilters { Button("Clear filters") { resetFilters() }.buttonStyle(.bordered) }
            if let anime, let url = SeriesNewsClient.publisherSearchURL(for: anime) {
                Link("Search publisher archive", destination: url).buttonStyle(.bordered)
            }
            if query.collection == .forYou || preferences.enabledSources.isEmpty { Button("Customize news") { feedSettings = true }.buttonStyle(.bordered) }
        }.padding(30).frame(maxWidth: .infinity).accessibilityIdentifier("news-empty")
    }
    private func card(_ article: NewsArticle, featured: Bool = false) -> some View {
        NewsStoryCard(article: article, featured: featured, compact: usesRows, isRead: reader.isRead(article), isSaved: reader.isSaved(article),
            reason: nil,
            open: open, openExternally: openExternal, save: { toggleSaved($0) }, markRead: { toggleRead($0) }, source: { query.source = $0 })
    }
    private var readingHighlights: some View {
        DisclosureGroup("Your reading highlights") {
            VStack(alignment: .leading, spacing: 12) {
                Picker("Popular news period", selection: $periodValue) {
                    ForEach(NewsPeriod.allCases, id: \.self) { Text($0.label).tag($0.rawValue) }
                }.pickerStyle(.segmented).accessibilityIdentifier("news-popular-period")
                Text("Most opened on this device. These are your reading habits, not publisher-wide popularity.").font(.caption).foregroundStyle(.secondary)
                ForEach(Array(history.popular(in: NewsPeriod(rawValue: periodValue) ?? .week).filter { store.includeAdult || !$0.article.source.isAdult }.prefix(5))) { item in
                    Button { open(item.article) } label: {
                        HStack { Text(item.article.title).font(.subheadline).lineLimit(2); Spacer(); Text("\(item.opens) opens").font(.caption).foregroundStyle(.secondary) }
                            .frame(minHeight: 44).multilineTextAlignment(.leading)
                    }.buttonStyle(.plain)
                }
            }.padding(.top, 10)
        }.font(.subheadline.weight(.semibold)).padding(16).background(Spotlight.panel, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .topBarTrailing) {
            if anime != nil {
                Button { Task { await load(refresh: true) } } label: { Image(systemName: "arrow.clockwise") }
                    .disabled(loading).accessibilityLabel("Refresh news").accessibilityIdentifier("news-refresh")
                Button { feedSettings = true } label: { Image(systemName: "slider.horizontal.3") }
                    .accessibilityLabel("Customize news").accessibilityIdentifier("news-customize")
            } else {
                Button { if searching { query.text = "" }; searching.toggle() } label: { Image(systemName: "magnifyingglass") }
                    .accessibilityLabel("Search news").accessibilityIdentifier("news-search-open")
                filtersMenu(count: page?.stories.count ?? 0) { Image(systemName: "slider.horizontal.3") }
            }
        }
    }
    private var emptyTitle: String {
        if hasFilters { return L("No stories match these filters") }
        if anime != nil { return L("No matching series headlines") }
        switch query.collection { case .saved: return L("Keep a story for later"); case .history: return L("Your reading starts here"); case .forYou: return L("Let’s tune your feed"); case .latest: return L("No headlines yet") }
    }
    private var emptyMessage: String {
        if hasFilters { return L("Try another topic, publisher or date range, or clear your filters.") }
        if anime != nil {
            return L("No matching stories are available from the recent feeds or publisher title search. Check your publisher preferences or open the publisher archive.")
        }
        switch query.collection {
        case .saved: return L("Tap a bookmark on any story. Saved headlines and excerpts stay here even after leaving the feeds. Full articles need an internet connection.")
        case .history: return L("Stories you open appear here, so you can find them again.")
        case .forYou: return L("Follow a few topics or add series to your libraries. Matches appear when those titles are mentioned in the current headlines.")
        case .latest: return preferences.enabledSources.isEmpty ? L("Enable a publisher in Customize news to fill your feed.") : L("Pull down to refresh or try again a little later.")
        }
    }
    private func resetFilters() { let collection = query.collection; query = NewsFeedQuery(); query.collection = collection; unreadFilter.wrappedValue = false }
    /// Every publisher's story of the same news.
    private func together(_ article: NewsArticle) -> [NewsArticle] {
        page?.stories.first { $0.articles.contains { $0.id == article.id } }?.articles ?? [article]
    }
    private func toggleSaved(_ article: NewsArticle) {
        var value = reader
        let saved = together(article).filter(value.isSaved)
        if saved.isEmpty { value.toggleSaved(article) } else { saved.forEach { value.toggleSaved($0) } }
        saveReader(value)
    }
    private func toggleRead(_ article: NewsArticle) {
        var value = reader
        let all = together(article)
        if all.contains(where: value.isRead) { all.forEach { value.markUnread($0) } } else { all.forEach { value.markRead($0) } }
        saveReader(value)
    }
    private func open(_ article: NewsArticle) {
        guard article.source.accepts(article.url) else { return }
        recordRead(article)
        selected = article
    }
    private func openExternal(_ article: NewsArticle) {
        guard article.source.accepts(article.url) else { return }
        recordRead(article)
        openURL(article.url)
    }
    private func recordRead(_ article: NewsArticle) {
        var updated = history; updated.record(article); history = updated; historyJSON = encode(updated)
        var state = reader; for story in together(article) { state.markRead(story) }; saveReader(state)
    }
    @MainActor private func load(refresh: Bool = false) async {
        guard anime.map({ store.isVisible($0) }) ?? true, !loading else { return }
        loading = true; error = nil
        defer { loading = false }
        if articles.isEmpty, let cached = await store.news.cachedSnapshot() { snapshot = cached; articles = cached.articles }
        if let anime {
            if let saved = await store.news.cachedSeriesSnapshot(for: anime) {
                seriesSnapshot = saved; articles = (snapshot?.articles ?? []) + saved.articles
            }
            // Fetch independently: a feed outage must not discard successful archive matches.
            async let recent = try? store.news.snapshot(refresh: refresh)
            async let related = try? store.news.seriesSnapshot(for: anime, refresh: refresh)
            let (feed, series) = await (recent, related)
            guard !Task.isCancelled else { return }
            if let feed { snapshot = feed }
            if let series { seriesSnapshot = series }
            articles = (snapshot?.articles ?? []) + (seriesSnapshot?.articles ?? [])
            if snapshot == nil && seriesSnapshot?.unavailable != false {
                error = L("Series headlines are temporarily unavailable. Pull to refresh.")
            }
            return
        }
        do {
            let value = try await store.news.snapshot(refresh: refresh)
            try Task.checkCancellation()
            articles = value.articles; snapshot = value
        } catch is CancellationError {} catch { self.error = error.localizedDescription }
    }
    /// What was there last time first, then what is new.
    @MainActor private func loadPosts(refresh: Bool = false) async {
        let sources = postSources
        guard !sources.isEmpty else { posts = []; postsProblem = false; return }
        let client = store.news.posts
        var found: [NewsArticle] = []
        for source in sources { found += await client.cached(source) }
        guard !Task.isCancelled, sources == postSources else { return }
        if posts != found { posts = found }
        found = []
        var failed = false
        for source in sources {
            do { found += try await client.articles(from: source, refresh: refresh) }
            catch { found += await client.cached(source); failed = true }
        }
        guard !Task.isCancelled, sources == postSources else { return }
        var more = false
        for source in sources where await client.hasOlder(source) { more = true }
        posts = found; postsProblem = failed; hasOlder = more
    }
    @MainActor private func loadOlder() async {
        guard !loadingOlder, offersOlder else { return }
        loadingOlder = true; olderProblem = false
        defer { loadingOlder = false }
        let sources = postSources, client = store.news.posts
        do {
            var found: [NewsArticle] = [], more = false
            for source in sources {
                found += try await client.older(from: source)
                if await client.hasOlder(source) { more = true }
            }
            guard !Task.isCancelled, sources == postSources else { return }
            posts = found; hasOlder = more; olderRound += 1
        } catch { if !Task.isCancelled, !(error is CancellationError) { olderProblem = true } }
    }
    private func saveReader(_ value: NewsReaderState) { reader = value; readerJSON = encode(value) }
    private func decode<T: Decodable>(_ value: String) -> T? { try? JSONDecoder().decode(T.self, from: Data(value.utf8)) }
    private func encode<T: Encodable>(_ value: T) -> String { (try? JSONEncoder().encode(value)).flatMap { String(data: $0, encoding: .utf8) } ?? "" }
}

struct ArticleBrowser: UIViewControllerRepresentable {
    let url: URL
    /// Opens in Safari's own reading view, where the page allows it.
    var reading = false
    func makeUIViewController(context: Context) -> SFSafariViewController {
        let settings = SFSafariViewController.Configuration(); settings.entersReaderIfAvailable = reading
        return SFSafariViewController(url: url, configuration: settings)
    }
    func updateUIViewController(_ uiViewController: SFSafariViewController, context: Context) {}
}
