import SwiftUI
import AnimeCore

/// Conversations about episodes already watched first, then the ones that open
/// once the next episodes are.
struct CommunityFeedView: View {
    var initialFilter: CommunityFilter? = nil
    var body: some View {
        GeometryReader { geometry in
            CommunityPage(initialFilter: initialFilter, viewport: SpotlightViewport(geometry)).environment(\.panelFill, Spotlight.panel)
        }
    }
}

private struct CommunityPage: View {
    let viewport: SpotlightViewport
    private let decidesItself: Bool
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var shelf = CommunityShelf.shared
    @Environment(\.stackNavigator) private var navigator
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(CommunityDestination.storageKey) private var savedSource = CommunityDestination.aniList.rawValue
    @State private var filter: CommunityFilter
    @State private var sort = CommunityThreadSort.active
    @State private var selectedShow = 0
    @State private var seasonal: [Anime] = []
    @State private var seasonPage = 0
    @State private var moreSeasonal = true
    @State private var loadingShows = false
    @State private var showsError: String?
    @State private var showsAttempt = UUID()
    @State private var showsAdult: Bool?
    @State private var threads: [CommunityThread] = []
    @State private var loading = false
    @State private var error: String?
    @State private var pendingGroups: [Int] = []
    @State private var pagesByGroup: [Int: Int] = [:]
    @State private var hasMore = false
    @State private var attempt = UUID()
    @State private var loadedScope = ""
    /// How many of each part are on the page, and how many more reads may fill them.
    @State private var readyLimit = 8
    @State private var waitingLimit = 4
    @State private var readsLeft = 3
    @State private var highlights: [Int: CommunityComment] = [:]
    @State private var asked = Set<Int>()
    @State private var searching = false
    @State private var query = ""
    @State private var found: [CommunityThread]?
    @State private var searchError: String?
    @State private var starting = false
    @State private var connecting = false
    @State private var started: CommunityThread?
    @State private var watching: CommunityEpisode?

    init(initialFilter: CommunityFilter?, viewport: SpotlightViewport) {
        self.viewport = viewport; decidesItself = initialFilter == nil
        _filter = State(initialValue: initialFilter.map { $0 == .saved ? .saved : $0.feedFilter } ?? .myShows)
    }
    private var source: CommunityDestination { CommunityDestination(preference: savedSource) }
    private var myShows: [Anime] {
        var seen = Set<Int>()
        return store.entries.sorted { ($0.updatedAt ?? 0) > ($1.updatedAt ?? 0) }.compactMap(\.media)
            .filter { store.isVisible($0) && seen.insert($0.id).inserted }
    }
    private var shows: [Anime] {
        switch filter {
        case .saved: return []
        case .myShows: return myShows
        default: return seasonal.filter { store.isVisible($0) }
        }
    }
    private var progress: [Int: Int] { Dictionary(store.entries.map { ($0.mediaId, $0.progressValue) }, uniquingKeysWith: max) }
    private func scope(_ filter: CommunityFilter) -> String { "\(source)-\(filter)-\(sort)-\(selectedShow)-\(store.includeAdult)-\(store.viewer?.id ?? 0)" }
    private var scopeKey: String { scope(filter) }
    private func allowed(_ thread: CommunityThread) -> Bool { store.includeAdult || !thread.media.contains { $0.isAdult == true } }
    private func visible(_ ids: Set<Int>) -> [CommunityThread] {
        guard loadedScope == scopeKey else { return [] }
        return ordered(threads.filter { $0.source == .aniList && !ids.isDisjoint(with: $0.media.filter { $0.type == "ANIME" }.map(\.id)) && allowed($0) })
    }
    private func ordered(_ threads: [CommunityThread]) -> [CommunityThread] {
        threads.sorted {
            if sort == .newest { return $0.threadID > $1.threadID }
            if sort == .comments, $0.commentCount != $1.commentCount { return ($0.commentCount ?? 0) > ($1.commentCount ?? 0) }
            if $0.activityAt != $1.activityAt { return ($0.activityAt ?? .distantPast) > ($1.activityAt ?? .distantPast) }
            return $0.threadID > $1.threadID
        }
    }

    var body: some View {
        let shows = self.shows, selected = shows.first { $0.id == selectedShow }
        let ids = selected.map { [$0.id] } ?? shows.map(\.id)
        let progress = self.progress
        let listed = searching ? (found ?? []).filter(allowed) : (filter == .saved ? ordered(shelf.reading.saved.filter(allowed)) : visible(Set(ids)))
        let parts = CommunityFeedParts(listed, progress: progress)
        // Search and Saved show everything; the feed grows when asked.
        let grows = !searching && filter != .saved
        let ready = grows ? Array(parts.ready.prefix(readyLimit)) : parts.ready
        let waiting = grows ? Array(parts.watchFirst.prefix(waitingLimit)) : parts.watchFirst
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                if searching {
                    HStack(spacing: 10) {
                        SourceSearchField(text: $query, prompt: L("Search conversations"), identifier: "community-search-field", opensKeyboard: true) {}
                        Button("Cancel") { endSearch() }.font(.body.weight(.semibold)).foregroundStyle(Theme.accent).frame(minHeight: 44).accessibilityIdentifier("community-search-cancel")
                    }
                } else {
                    Picker("Discussions", selection: $filter) {
                        ForEach(CommunityFilter.pageCases) { Text($0.title).tag($0) }
                    }.pickerStyle(.segmented).onChange(of: filter) { _, _ in selectedShow = 0 }.accessibilityIdentifier("community-filter")
                    if filter != .saved { rail(shows, selected: selected) }
                }
                if let showsError, filter == .season { NoticeView(message: showsError) { Task { await loadShows() } } }
                if let message = searching ? searchError : error { NoticeView(message: message) { Task { if searching { await search() } else { await load(ids, reset: threads.isEmpty, refresh: true) } } } }
                if viewport.width >= 900, !waiting.isEmpty {
                    HStack(alignment: .top, spacing: 40) {
                        readySection(ready, of: parts.ready.count, grows: grows, progress: progress).frame(maxWidth: .infinity, alignment: .topLeading)
                        waitingSection(waiting, of: parts.watchFirst.count, shows: shows, progress: progress).frame(width: min(400, viewport.width * 0.36))
                    }
                } else {
                    readySection(ready, of: parts.ready.count, grows: grows, progress: progress)
                    if !waiting.isEmpty { waitingSection(waiting, of: parts.watchFirst.count, shows: shows, progress: progress) }
                }
            }
            .padding(.horizontal, Spotlight.margin).padding(.top, 8).padding(.bottom, 32)
            .frame(maxWidth: 1140, alignment: .leading).frame(maxWidth: .infinity)
            .animation(AppMotion.content(reduceMotion), value: listed.map(\.id))
            .animation(AppMotion.content(reduceMotion), value: waiting.map(\.id))
        }
        .environment(\.homeShelfInset, viewport.width < 1140 ? Spotlight.margin : 0)
        .background(Theme.background).scrollDismissesKeyboard(.interactively)
        .navigationTitle("Community").navigationBarTitleDisplayMode(.large)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button { if searching { endSearch() } else { searching = true } } label: { Image(systemName: "magnifyingglass") }
                    .accessibilityLabel("Search conversations").accessibilityIdentifier("community-search")
                Button { if store.canTalk { starting = true } else { connecting = true } } label: { Image(systemName: "plus") }
                    .accessibilityLabel("Start a conversation").accessibilityIdentifier("community-start")
            }
        }
        .companionDockHidden()
        .onAppear { shelf.reload() }
        .task {
            // Without a library the season is the only list with anything in it.
            if decidesItself, filter == .myShows, !store.isSignedIn { filter = .season }
        }
        .task(id: scopeKey + "-\(ids)") {
            guard filter != .saved else { await refreshSaved(); return }
            if source == .aniList { readyLimit = 8; waitingLimit = 4; readsLeft = 3; await load(ids, reset: true) }
            else { attempt = UUID(); threads = []; loading = false }
        }
        .task(id: "\(source)-\(filter)-\(store.includeAdult)") {
            if source == .aniList && filter == .season && (seasonal.isEmpty || showsAdult != store.includeAdult) { await loadShows(replace: true) }
        }
        // More of the same, only while the part to read now isn't full.
        .task(id: "\(loadedScope)-\(pagesByGroup.values.reduce(0, +))-\(readyLimit)") {
            guard grows, !loading, hasMore, error == nil, loadedScope == scopeKey, readsLeft > 0, parts.ready.count < readyLimit else { return }
            readsLeft -= 1
            await load(ids, reset: false)
        }
        .task(id: ready.map(\.threadID)) { await loadHighlights(ready.map(\.threadID)) }
        .task(id: query) {
            guard searching else { return }
            do { try await Task.sleep(for: .milliseconds(450)) } catch { return }
            await search()
        }
        .refreshable {
            guard source == .aniList else { return }
            asked = []
            if filter == .saved { await refreshSaved(refresh: true); return }
            if filter == .season { await loadShows(replace: true) }
            await load(ids, reset: true, refresh: true)
        }
        .sheet(isPresented: $starting, onDismiss: { if let started { self.started = nil; open(started) } }) {
            StartConversationView(shows: filter == .season ? shows + myShows : myShows, anime: selected) { started = $0 }
        }
        .sheet(item: $watching) { WatchAnimeView(anime: $0.anime, requestedEpisode: $0.episode) }
        .communityConnect(isPresented: $connecting)
        .accessibilityIdentifier("community-feed")
    }

    // MARK: Shows

    private func rail(_ shows: [Anime], selected: Anime?) -> some View {
        let news = Set(threads.filter { shelf.reading.newReplies($0) > 0 }.flatMap { $0.media.map(\.id) })
        return VStack(alignment: .leading, spacing: 8) {
            if shows.isEmpty {
                if loadingShows { ProgressView("Loading this season…").frame(maxWidth: .infinity, minHeight: 90) }
                else {
                    Text(filter == .myShows ? "Connect AniList and add shows to your library to see their conversations." : "No seasonal shows are available yet.")
                        .font(.subheadline).foregroundStyle(.secondary).padding(16).frame(maxWidth: .infinity, alignment: .leading).panelBackground(18)
                }
            } else {
                HomeShelf(spacing: 10) {
                    // Every show by name, for a library too long to swipe through.
                    Menu {
                        Picker("Anime", selection: $selectedShow) {
                            Text("All listed shows").tag(0)
                            ForEach(shows) { Text($0.displayTitle).tag($0.id) }
                        }
                    } label: { CommunityShowCircle(url: nil, symbol: "list.bullet", title: L("All shows"), state: selected == nil ? .chosen : .plain) }
                        .accessibilityLabel("Choose a show").accessibilityValue(selected?.displayTitle ?? L("All shows")).accessibilityIdentifier("community-show-menu")
                    ForEach(shows) { show in
                        Button { selectedShow = selectedShow == show.id ? 0 : show.id } label: {
                            CommunityShowCircle(url: show.coverURL, symbol: nil, title: show.displayTitle,
                                state: selected?.id == show.id ? .chosen : (selected != nil ? .dimmed : (news.contains(show.id) ? .news : .plain)))
                        }.buttonStyle(.plain).accessibilityLabel(show.displayTitle).accessibilityValue(news.contains(show.id) ? "New replies" : "")
                            .accessibilityAddTraits(selected?.id == show.id ? .isSelected : []).accessibilityIdentifier("community-show-\(show.id)")
                    }
                    if filter == .season, moreSeasonal {
                        Button { Task { await loadShows() } } label: { CommunityShowCircle(url: nil, symbol: loadingShows ? "ellipsis" : "chevron.right", title: L("More shows"), state: .plain) }
                            .buttonStyle(.plain).disabled(loadingShows).accessibilityLabel("Load more seasonal shows").accessibilityIdentifier("community-more-shows")
                    }
                }.frame(height: 112)
            }
        }
    }

    // MARK: Conversations

    private func readySection(_ ready: [CommunityThread], of total: Int, grows: Bool, progress: [Int: Int]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HomeWidgetHeader(title: searching ? L("Found") : (filter == .saved ? L("Saved") : L("Ready to read")),
                             detail: searching ? L("Conversations on AniList") : (filter == .saved ? L("Kept here with a count of new replies") : L("Episodes you\u{2019}ve watched, and talk about the series"))) {
                Menu {
                    Picker("Order", selection: $sort) { ForEach(CommunityThreadSort.allCases) { Text($0.title).tag($0) } }
                } label: {
                    HStack(spacing: 5) { Text(sort.title); Image(systemName: "chevron.down").font(.caption2.weight(.bold)) }
                        .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accent).frame(minHeight: 44).contentShape(Rectangle())
                }.accessibilityLabel("Order").accessibilityValue(sort.title).accessibilityIdentifier("community-order")
            }
            VStack(alignment: .leading, spacing: 0) {
                ForEach(ready) { thread in
                    PageLink { CommunityThreadReader(thread: thread) } label: {
                        CommunityReadyRow(thread: thread, highlight: highlights[thread.threadID], newReplies: shelf.reading.newReplies(thread), isSaved: shelf.reading.isSaved(thread))
                    }.buttonStyle(.plain).contextMenu { actions(thread) }.accessibilityIdentifier("community-thread-\(thread.threadID)")
                    if thread.id != ready.last?.id { HomeLine() }
                }
            }
            if ready.isEmpty { emptyReady }
            if loading || (searching && found == nil && searchError == nil && !query.isEmpty) { ProgressView("Loading conversations…").frame(maxWidth: .infinity).padding(.vertical, 12) }
            else if grows, !ready.isEmpty || hasMore, total > ready.count || hasMore {
                Button { readsLeft = 3; readyLimit += 8 } label: { SpotlightChip(title: ready.isEmpty ? L("Look further") : L("Show more")) }
                    .buttonStyle(.plain).frame(maxWidth: .infinity).padding(.top, 4).accessibilityIdentifier("community-more")
            }
        }
    }
    @ViewBuilder private var emptyReady: some View {
        let text: String? = searching ? (query.isEmpty ? L("Type a show, an episode or a topic.") : (found == nil ? nil : L("Nothing found for \u{201C}\(query)\u{201D}.")))
            : (filter == .saved ? L("Conversations you save show here, with a count of new replies.") : (loading || shows.isEmpty || error != nil ? nil : L("Nothing to read here yet.")))
        if let text { Text(text).font(.subheadline).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 14).accessibilityIdentifier("community-empty") }
    }
    private func waitingSection(_ waiting: [CommunityThread], of total: Int, shows: [Anime], progress: [Int: Int]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HomeWidgetHeader(title: L("Watch first"), detail: L("They open here once you\u{2019}ve seen the episode"))
            VStack(alignment: .leading, spacing: 0) {
                ForEach(waiting) { thread in
                    let anime = show(of: thread, in: shows), next = anime.map { (progress[$0.id] ?? 0) + 1 }
                    HStack(spacing: 12) {
                        PageLink { CommunityThreadReader(thread: thread) } label: {
                            CommunityWaitingRow(thread: thread, left: thread.episodesToWatch(progress: progress))
                        }.buttonStyle(.plain).contextMenu { actions(thread) }.accessibilityIdentifier("community-waiting-\(thread.threadID)")
                        if let anime, let next, thread.episode != nil, !AnimePremiere.defersEpisodes(for: anime) {
                            Button { watching = CommunityEpisode(anime: anime, episode: next) } label: { SpotlightChip(title: L("Watch"), symbol: "play.fill") }
                                .buttonStyle(.plain).accessibilityLabel("Watch episode \(next) of \(anime.displayTitle)").accessibilityIdentifier("community-watch-\(thread.threadID)")
                        }
                    }.padding(.vertical, 10)
                    if thread.id != waiting.last?.id { HomeLine() }
                }
            }
            if total > waiting.count {
                Button { waitingLimit += 8 } label: { SpotlightChip(title: L("Show \(min(8, total - waiting.count)) more")) }
                    .buttonStyle(.plain).frame(maxWidth: .infinity).accessibilityIdentifier("community-more-waiting")
            }
        }
    }
    @ViewBuilder private func actions(_ thread: CommunityThread) -> some View {
        Button(shelf.reading.isSaved(thread) ? "Remove from Saved" : "Save conversation", systemImage: shelf.reading.isSaved(thread) ? "bookmark.slash" : "bookmark") { shelf.toggleSaved(thread) }
        ShareLink(item: thread.url) { Label("Share", systemImage: "square.and.arrow.up") }
    }
    private func show(of thread: CommunityThread, in shows: [Anime]) -> Anime? {
        let ids = Set(thread.media.filter { $0.type == "ANIME" }.map(\.id))
        return shows.first { ids.contains($0.id) } ?? store.visibleEntries.first { ids.contains($0.mediaId) }?.media
    }
    private func open(_ thread: CommunityThread) { navigator?.open { CommunityThreadReader(thread: thread) } }

    // MARK: Reading AniList

    private func endSearch() { searching = false; query = ""; found = nil; searchError = nil }
    @MainActor private func search() async {
        let words = query.trimmingCharacters(in: .whitespacesAndNewlines)
        searchError = nil
        guard words.count >= 2 else { found = nil; return }
        do {
            let page = try await store.aniList.communityThreads(search: words)
            guard !Task.isCancelled, searching, words == query.trimmingCharacters(in: .whitespacesAndNewlines) else { return }
            found = page.threads.filter { $0.media.contains { $0.type == "ANIME" } }
        } catch is CancellationError {} catch { if !Task.isCancelled { found = nil; searchError = error.localizedDescription } }
    }
    @MainActor private func refreshSaved(refresh: Bool = false) async {
        let ids = shelf.reading.saved.filter { $0.source == .aniList }.map(\.threadID)
        for start in stride(from: 0, to: ids.count, by: 50) {
            guard !Task.isCancelled, let fresh = try? await store.aniList.communityThreads(ids: Array(ids[start..<min(ids.count, start + 50)]), refresh: refresh) else { return }
            shelf.update(fresh)
        }
    }
    @MainActor private func loadHighlights(_ ids: [Int]) async {
        let wanted = ids.filter { !asked.contains($0) }
        for start in stride(from: 0, to: wanted.count, by: 8) {
            let batch = Array(wanted[start..<min(wanted.count, start + 8)])
            guard !Task.isCancelled, let best = try? await store.aniList.communityHighlights(threadIDs: batch) else { return }
            asked.formUnion(batch)
            highlights.merge(best) { _, new in new }
        }
    }
    @MainActor private func loadShows(replace: Bool = false) async {
        guard replace || !loadingShows else { return }
        let current = UUID(); showsAttempt = current
        let adult = store.includeAdult
        if showsAdult != adult { seasonal = []; seasonPage = 0; moreSeasonal = true; showsAdult = adult }
        let requestedPage = replace ? 1 : seasonPage + 1
        loadingShows = true; showsError = nil
        defer { if showsAttempt == current { loadingShows = false } }
        do {
            let result = try await store.aniList.seasonal(.current(), page: requestedPage, includeAdult: adult)
            try Task.checkCancellation()
            guard showsAttempt == current, source == .aniList, store.includeAdult == adult else { return }
            var ids = Set(replace ? [] : seasonal.map(\.id))
            let incoming = (result.media ?? []).filter { ids.insert($0.id).inserted }
            seasonal = replace ? incoming : seasonal + incoming
            seasonPage = requestedPage; moreSeasonal = result.pageInfo?.hasNextPage == true
        } catch is CancellationError {} catch { if showsAttempt == current { showsError = error.localizedDescription } }
    }
    @MainActor private func load(_ ids: [Int], reset: Bool, refresh: Bool = false) async {
        guard source == .aniList, reset || !loading else { return }
        let current = UUID(); attempt = current
        let wantedScope = scopeKey
        if reset {
            if loadedScope != wantedScope { threads = [] }
            loadedScope = wantedScope; hasMore = false; pagesByGroup = [:]
            pendingGroups = Array(0..<((ids.count + 7) / 8))
        }
        loading = false; error = nil
        guard !ids.isEmpty, let group = pendingGroups.first else { return }
        let batch = Array(ids.dropFirst(group * 8).prefix(8))
        let page = (pagesByGroup[group] ?? 0) + 1
        loading = true
        defer { if attempt == current { loading = false } }
        do {
            let result = try await store.aniList.communityThreads(mediaIDs: batch, page: page, sort: sort, refresh: refresh)
            try Task.checkCancellation()
            guard attempt == current, scopeKey == wantedScope else { return }
            let fresh = Set(result.threads.map(\.id))
            threads = (reset ? [] : threads.filter { !fresh.contains($0.id) }) + result.threads
            shelf.update(result.threads)
            pagesByGroup[group] = page
            pendingGroups.removeFirst()
            if result.hasNextPage { pendingGroups.append(group) }
            hasMore = !pendingGroups.isEmpty
        } catch is CancellationError {} catch { if attempt == current { self.error = error.localizedDescription } }
    }
}

/// An episode to watch before a conversation about it.
struct CommunityEpisode: Identifiable {
    let anime: Anime
    let episode: Int
    var id: String { "\(anime.id)-\(episode)" }
}

/// Saved conversations and what was new in them, for every page that shows one.
@MainActor final class CommunityShelf: ObservableObject {
    static let shared = CommunityShelf()
    @Published private(set) var reading = CommunityReading()
    private var stored = ""
    private init() { reload() }
    /// Sync or a restored backup may have changed it.
    func reload() {
        let text = UserDefaults.standard.string(forKey: CommunityReading.storageKey) ?? ""
        guard text != stored else { return }
        stored = text; reading = CommunityReading(saved: text)
    }
    private func change(_ edit: (inout CommunityReading) -> Void) {
        reload()
        var value = reading; edit(&value)
        guard value != reading else { return }
        reading = value; stored = value.text
        UserDefaults.standard.set(stored, forKey: CommunityReading.storageKey)
    }
    func toggleSaved(_ thread: CommunityThread) { change { $0.toggleSaved(thread) } }
    func markSeen(_ thread: CommunityThread, replies: Int?) { change { $0.markSeen(thread, replies: replies) } }
    func update(_ threads: [CommunityThread]) { change { $0.update(threads) } }
}

/// One show in the row on top: its cover in a circle, ringed when it is chosen
/// or has new replies.
private struct CommunityShowCircle: View {
    enum Look { case plain, news, chosen, dimmed }
    let url: URL?
    let symbol: String?
    let title: String
    let state: Look
    var body: some View {
        VStack(spacing: 7) {
            Group {
                if let symbol {
                    Circle().fill(Spotlight.panel).overlay { Image(systemName: symbol).font(.title3.weight(.medium)).foregroundStyle(state == .chosen ? Theme.accent : Color.primary) }
                } else {
                    ArtworkImage(url: url, pointSize: 96) { $0.resizable().scaledToFill() } placeholder: { Circle().fill(Spotlight.panel) }
                }
            }
            .frame(width: 66, height: 66).clipShape(Circle())
            .padding(4).overlay { Circle().strokeBorder(state == .chosen ? Theme.accent : (state == .news ? Theme.accent.opacity(0.55) : .clear), lineWidth: 2.5) }
            Text(title).font(.caption.weight(state == .chosen ? .semibold : .medium)).lineLimit(2).multilineTextAlignment(.center)
                .foregroundStyle(state == .chosen ? Color.primary : Color.secondary).frame(height: 30, alignment: .top)
        }.frame(width: 80).opacity(state == .dimmed ? 0.5 : 1).contentShape(Rectangle()).dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }
}

/// How much is said, what is new, and when.
private struct CommunityFacts: View {
    let thread: CommunityThread
    var newReplies = 0
    var isSaved = false
    var body: some View {
        HStack(spacing: 6) {
            if let count = thread.commentCount { HStack(spacing: 4) { Image(systemName: "bubble.right").imageScale(.small); Text(count.formatted()) } }
            if newReplies > 0 { Text("·"); Text("\(newReplies) new").fontWeight(.semibold).foregroundStyle(Theme.accent) }
            if let date = thread.activityAt { Text("·"); Text(min(date, .now).formatted(.relative(presentation: .named))) }
            if isSaved { Image(systemName: "bookmark.fill").imageScale(.small).accessibilityLabel("Saved") }
        }.font(.footnote).foregroundStyle(.secondary).lineLimit(1)
    }
}

/// A conversation that spoils nothing: its show, what it is about and the
/// comment people liked most.
private struct CommunityReadyRow: View {
    @Environment(\.dynamicTypeSize) private var textSize
    let thread: CommunityThread
    let highlight: CommunityComment?
    let newReplies: Int
    let isSaved: Bool
    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            if !textSize.isAccessibilitySize { CommunityCover(thread: thread, width: 70) }
            VStack(alignment: .leading, spacing: 4) {
                if let episode = thread.episode, let name = thread.seriesName {
                    Text(name).font(.callout.weight(.bold)).lineLimit(2)
                    Text("Episode \(episode)").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accent)
                } else {
                    Text(thread.title).font(.callout.weight(.bold)).lineLimit(3)
                    if let name = thread.seriesName { Text(name).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accent).lineLimit(1) }
                }
                if !words.isEmpty { Text(words).font(.subheadline).foregroundStyle(.secondary).lineLimit(3).padding(.top, 2) }
                CommunityFacts(thread: thread, newReplies: newReplies, isSaved: isSaved).padding(.top, 2)
            }.frame(maxWidth: .infinity, alignment: .leading)
        }.multilineTextAlignment(.leading).foregroundStyle(.primary).padding(.vertical, 14).contentShape(Rectangle()).accessibilityElement(children: .combine)
    }
    private var words: String {
        if let highlight { return "\u{201C}" + CommunityText.preview(highlight.body, limit: 220) + "\u{201D}" }
        let opening = CommunityText.preview(thread.body ?? "")
        return opening == L("[No text]") ? "" : opening
    }
}

/// A conversation about an episode still to watch: nothing of it is shown.
private struct CommunityWaitingRow: View {
    @Environment(\.dynamicTypeSize) private var textSize
    let thread: CommunityThread
    let left: Int?
    var body: some View {
        HStack(spacing: 14) {
            if !textSize.isAccessibilitySize {
                CommunityCover(thread: thread, width: 52).opacity(0.45)
                    .overlay { Image(systemName: "lock.fill").font(.callout).foregroundStyle(.white).padding(8).background(.black.opacity(0.55), in: Circle()) }
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(thread.seriesName ?? L("Anime discussion")).font(.callout.weight(.semibold)).lineLimit(2)
                Text([thread.episode.map { L("Episode \($0)") } ?? L("Several episodes"), thread.commentCount.map { L($0, "1 reply", "\($0.formatted()) replies") }].compactMap { $0 }.joined(separator: ", "))
                    .font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                if let left, left > 0 { Text(left == 1 ? "Watch 1 more episode" : "Watch \(left) more episodes").font(.footnote.weight(.medium)).foregroundStyle(Theme.accent).lineLimit(2) }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }.multilineTextAlignment(.leading).foregroundStyle(.primary).contentShape(Rectangle()).accessibilityElement(children: .combine)
    }
}

struct CommunityCover: View {
    let thread: CommunityThread
    var anime: Anime? = nil
    let width: CGFloat
    var body: some View {
        ArtworkImage(url: anime?.coverURL ?? thread.media.first?.coverURL ?? (thread.mentionsEpisode ? nil : CommunityText.previewImage(thread.body ?? "")), pointSize: width * 1.45) { $0.resizable().scaledToFill() } placeholder: {
            LinearGradient(colors: [Theme.accent.opacity(0.25), Theme.secondarySurface], startPoint: .topLeading, endPoint: .bottomTrailing)
                .overlay { Image(systemName: "bubble.left.and.bubble.right").foregroundStyle(Theme.accent) }
        }.frame(width: width, height: width * 1.45).clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous)).accessibilityHidden(true)
    }
}

/// A new conversation on AniList, from the connected account.
private struct StartConversationView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    let shows: [Anime]
    let posted: (CommunityThread) -> Void
    @State private var chosen: Int
    @State private var title = ""
    @State private var message = ""
    @State private var sending = false
    @State private var error: String?
    init(shows: [Anime], anime: Anime?, posted: @escaping (CommunityThread) -> Void) {
        var seen = Set<Int>()
        self.shows = shows.filter { seen.insert($0.id).inserted }.sorted { $0.displayTitle.localizedStandardCompare($1.displayTitle) == .orderedAscending }
        self.posted = posted; _chosen = State(initialValue: anime?.id ?? 0)
    }
    private var ready: Bool { !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    var body: some View {
        AppNavigationStack {
            Form {
                Section {
                    Picker("About", selection: $chosen) {
                        Text("Anime in general").tag(0)
                        ForEach(shows) { Text($0.displayTitle).tag($0.id) }
                    }.pickerStyle(.navigationLink).accessibilityIdentifier("community-start-about")
                    TextField("Title", text: $title).accessibilityIdentifier("community-start-title")
                } footer: { Text("Leave spoilers out of the title. Name the episode when it is about one, such as \u{201C}Episode 5\u{201D}: people who haven\u{2019}t seen it won\u{2019}t have it spoiled.") }
                Section {
                    TextField("What do you want to talk about?", text: $message, axis: .vertical).lineLimit(5...14).accessibilityIdentifier("community-start-message")
                } footer: { Text("Posted on AniList under your name, where everyone can read it.") }
                if let error { Section { Label(error, systemImage: "exclamationmark.circle").foregroundStyle(.secondary) } }
            }.navigationTitle("Start a conversation").navigationBarTitleDisplayMode(.inline).disabled(sending)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) {
                        if sending { ProgressView() } else { Button("Post") { Task { await post() } }.disabled(!ready).accessibilityIdentifier("community-start-post") }
                    }
                }
        }.interactiveDismissDisabled(sending || ready)
    }
    private func post() async {
        guard ready, !sending else { return }
        sending = true; error = nil
        defer { sending = false }
        do { posted(try await store.startConversation(title: title, body: message, about: shows.first { $0.id == chosen })); dismiss() }
        catch { self.error = error.localizedDescription }
    }
}

/// Asked when liking, replying or starting needs the AniList account.
private struct CommunityConnect: ViewModifier {
    @EnvironmentObject private var store: AppStore
    @Binding var isPresented: Bool
    func body(content: Content) -> some View {
        content.alert(L("Connect AniList"), isPresented: $isPresented) {
            Button("Connect") { Task { await store.connect() } }
            Button("Not now", role: .cancel) {}
        } message: { Text("Likes, replies and new conversations come from your AniList account.") }
    }
}
extension View { func communityConnect(isPresented: Binding<Bool>) -> some View { modifier(CommunityConnect(isPresented: isPresented)) } }

struct CommunityThreadRow: View {
    @Environment(\.homeVisuals) private var visuals
    let thread: CommunityThread
    let title: String
    let hiddenPreview: Bool
    var anime: Anime? = nil
    private var imageURL: URL? {
        anime?.coverURL ?? thread.media.first?.coverURL ?? (!thread.mentionsEpisode ? CommunityText.previewImage(thread.body ?? "") : nil)
    }
    private var snippet: String { hiddenPreview ? "" : CommunityText.preview(thread.body ?? "") }
    var body: some View {
        HStack(alignment: .top, spacing: visuals.value(12, 16)) {
            CommunityThreadArtwork(url: imageURL)
            VStack(alignment: .leading, spacing: 7) {
                if !thread.mentionsEpisode, let name = anime?.displayTitle ?? thread.seriesName {
                    Text(name).font(.caption.weight(.semibold)).foregroundStyle(Theme.accent).lineLimit(2)
                }
                Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(.primary).fixedSize(horizontal: false, vertical: true)
                if hiddenPreview {
                    Label("Plot preview hidden · Tap to read", systemImage: "eye.slash")
                        .font(.caption2).foregroundStyle(.secondary)
                } else if !snippet.isEmpty && snippet != L("[No text]") {
                    Text(snippet).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                }
                CommunityThreadMetadata(thread: thread)
            }.frame(maxWidth: .infinity, alignment: .leading)
        }.multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
            .companionPanel(padding: visuals.value(14, 18)).contentShape(Rectangle())
    }
}

struct HomeCommunityWidget: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.homeVisuals) private var visuals
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(CommunityDestination.storageKey) private var savedSource = CommunityDestination.aniList.rawValue
    @Environment(\.homeWidgetStyle) private var style
    @Environment(\.dynamicTypeSize) private var textSize
    static let filterKey = "home.community.filter.v1"
    var limit = 3
    let refreshID: Int
    var activationID = 0
    @AppStorage(HomeCommunityWidget.filterKey) private var savedFilter = CommunityFilter.season.rawValue
    @State private var threads: [CommunityThread] = []
    @State private var loading = true
    @State private var failed = false
    @State private var attempt = UUID()
    @State private var appliedRefreshID = 0
    @State private var loadedKey = ""
    private var filter: CommunityFilter { CommunityFilter(rawValue: savedFilter)?.feedFilter ?? .season }
    private var source: CommunityDestination { CommunityDestination(preference: savedSource) }
    @State private var watched = LastAnswer<Int, [Int: Int]>()
    private var progress: [Int: Int] {
        watched.value(for: store.entriesVersion) { Dictionary(store.entries.map { ($0.mediaId, $0.progressValue) }, uniquingKeysWith: max) }
    }
    private var libraryIDs: [Int] { store.showsOnce.compactMap { $0.media?.id } }
    private var requestKey: String { "\(source)-\(filter)-\(SeasonSelection.current().label)-\(store.includeAdult)-\(store.viewer?.id ?? 0)-\(filter == .myShows ? libraryIDs : [])" }
    private var previews: [CommunityThread] {
        guard loadedKey == requestKey else { return [] }
        return Array(threads.filter { store.includeAdult || !$0.media.contains { $0.isAdult == true } }.prefix(limit))
    }
    var body: some View {
        let previews = self.previews, progress = self.progress
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 0) {
                HomeWidgetHeader(title: L("People are talking")) {
                    PageLink { CommunityFeedView(initialFilter: filter) } label: { SpotlightLink(title: L("Community")) }
                        .buttonStyle(.plain).accessibilityLabel("Open Community").accessibilityIdentifier("home-community-open")
                }
                Menu {
                    Picker("Discussions", selection: $savedFilter) { ForEach(CommunityFilter.feedCases) { Text($0.title).tag($0.rawValue) } }
                } label: {
                    HStack(spacing: 5) { Text(filter.title); Image(systemName: "chevron.down").font(.caption2.weight(.bold)) }
                        .font(.subheadline).foregroundStyle(.secondary).frame(minHeight: 34).contentShape(Rectangle())
                }.accessibilityLabel("Discussions").accessibilityValue(filter.title).accessibilityIdentifier("home-community-filter")
            }
            Group {
                if !previews.isEmpty {
                    if style == .carousel && !textSize.isAccessibilitySize {
                        HomeShelf {
                            ForEach(previews) { thread in
                                link(thread) {
                                    HomeCommunityRow(thread: thread, title: thread.previewTitle(progress: progress), hidden: thread.hidesPreview(progress: progress), lines: 3)
                                        .padding(14).frame(width: min(visuals.value(290, 350), visuals.pageWidth * 0.86), height: 128, alignment: .top).panelBackground(20)
                                }
                            }
                        }
                    } else {
                        HomeRows(items: previews) { thread in
                            link(thread) { HomeCommunityRow(thread: thread, title: thread.previewTitle(progress: progress), hidden: thread.hidesPreview(progress: progress)) }
                        }
                    }
                    let hidden = previews.filter { $0.hidesPreview(progress: progress) }.count
                    if hidden > 0 {
                        Label(L(hidden, "1 title hidden until you watch that episode", "\(hidden) titles hidden until you watch those episodes"), systemImage: "shield")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
                if loading && previews.isEmpty { HomeRowPlaceholder(height: visuals.value(144, 180)) }
                else if previews.isEmpty {
                    Text(filter == .myShows && libraryIDs.isEmpty ? L("Add shows to AniList to see their conversations.") :
                        (failed ? L("Open Community to retry.") : L("No conversations found for these shows yet.")))
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                if failed && !previews.isEmpty { Text("Showing saved conversations. Open Community to retry.").font(.footnote).foregroundStyle(.secondary) }
            }
        }.animation(AppMotion.content(reduceMotion), value: previews.map(\.id))
            .animation(AppMotion.content(reduceMotion), value: loading)
            .accessibilityElement(children: .contain).accessibilityIdentifier("home-community-widget")
            .task(id: "\(requestKey)-\(refreshID)-\(activationID)") { await load() }
    }
    private func link<Label: View>(_ thread: CommunityThread, @ViewBuilder label: () -> Label) -> some View {
        PageLink { CommunityThreadReader(thread: thread) } label: { label() }.buttonStyle(.plain)
    }
    @MainActor private func load() async {
        let current = UUID(); attempt = current
        let key = requestKey, adult = store.includeAdult, selected = filter
        loading = false; failed = false
        guard source == .aniList else { threads = []; return }
        loading = true
        defer { if attempt == current { loading = false } }
        do {
            var ids: [Int] = []
            if selected == .myShows { ids = libraryIDs }
            else {
                if let saved = await store.homeCatalog.cached(.current(), includeAdult: adult) {
                    ids = saved.value.filter { store.isVisible($0) }.map(\.id)
                    if let cached = await store.homeCommunity.cached(mediaIDs: ids, includeAdult: adult) {
                        guard attempt == current, requestKey == key, !Task.isCancelled else { return }
                        threads = cached.value.threads; loadedKey = key
                    }
                }
                do {
                    let lineup = try await store.homeCatalog.season(.current(), includeAdult: adult, refresh: refreshID != appliedRefreshID)
                    ids = lineup.value.filter { store.isVisible($0) }.map(\.id)
                } catch is CancellationError { return }
                catch { if ids.isEmpty { throw error }; failed = true }
            }
            try Task.checkCancellation()
            guard attempt == current, requestKey == key else { return }
            if let cached = await store.homeCommunity.cached(mediaIDs: ids, includeAdult: adult) {
                guard attempt == current, requestKey == key else { return }
                threads = cached.value.threads; loadedKey = key
            }
            let result = try await store.homeCommunity.feed(mediaIDs: ids, includeAdult: adult, refresh: refreshID != appliedRefreshID)
            try Task.checkCancellation()
            guard attempt == current, requestKey == key else { return }
            threads = result.value.threads; loadedKey = key; appliedRefreshID = refreshID
        } catch is CancellationError {} catch { if attempt == current { failed = true } }
    }
}

/// One discussion in two or three lines. Titles that could spoil an unwatched
/// episode arrive here already replaced.
private struct HomeCommunityRow: View {
    @Environment(\.homeVisuals) private var visuals
    @Environment(\.dynamicTypeSize) private var textSize
    let thread: CommunityThread
    let title: String
    let hidden: Bool
    var lines = 2
    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            if !textSize.isAccessibilitySize {
                ArtworkImage(url: thread.media.first?.coverURL, pointSize: 60) { $0.resizable().scaledToFill() } placeholder: {
                    LinearGradient(colors: [Theme.accent.opacity(0.25), Theme.secondarySurface], startPoint: .topLeading, endPoint: .bottomTrailing)
                        .overlay { Image(systemName: "bubble.left.and.bubble.right").font(.caption).foregroundStyle(Theme.accent) }
                }.frame(width: visuals.value(44, 54), height: visuals.value(44, 54)).clipShape(Circle()).accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.callout.weight(.semibold)).foregroundStyle(.primary).lineLimit(textSize.isAccessibilitySize ? nil : lines)
                HStack(spacing: 5) {
                    Text(facts).lineLimit(textSize.isAccessibilitySize ? 3 : 1)
                    if hidden { Image(systemName: "eye.slash").imageScale(.small).accessibilityLabel("Preview hidden: episode not watched yet") }
                }.font(.subheadline).foregroundStyle(.secondary)
            }.frame(maxWidth: .infinity, alignment: .leading)
        }.multilineTextAlignment(.leading).contentShape(Rectangle()).accessibilityElement(children: .combine)
    }
    private var facts: String {
        let name = thread.seriesName.flatMap { title.contains($0) ? nil : $0 }
        let replies = thread.commentCount.map { L($0, "1 reply", "\($0.formatted()) replies") }
        let age = thread.activityAt.map { min($0, .now).formatted(.relative(presentation: .named)) }
        return [name, replies, age].compactMap { $0 }.joined(separator: " · ")
    }
}
