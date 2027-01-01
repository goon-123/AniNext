import SwiftUI
import AnimeCore

/// A small presentation of the existing feed, preferences, bookmarks and read
/// history. The full NewsView remains the place for searching and filtering.
struct HomeNewsSection: View {
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var navigation: AppNavigationStore
    @Environment(\.homeVisuals) private var visuals
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.homeWidgetLayout) private var layout
    @Environment(\.homeWidgetStyle) private var style
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("news.reader.v1") private var readerJSON = ""
    @AppStorage("news.readingHistory") private var historyJSON = ""
    @AppStorage("news.preferences.v1") private var preferencesJSON = ""
    var limit = 4
    var refreshID = 0
    @State private var appliedRefreshID = 0
    @State private var appliedPostsRefresh = 0
    @State private var snapshot: NewsSnapshot?
    /// Stories of publishers with whole posts, asked for only while the widget shows them.
    @State private var posts: [NewsArticle] = []
    @State private var postsRound = 0
    @State private var loadingPosts = false
    @State private var selected: NewsArticle?
    @State private var loading = true
    @State private var error: String?
    @State private var requestID = UUID()
    @State private var worked = LastAnswer<Key, Page>()
    /// What the widget shows, read from the saved news once for each change of it.
    private struct Page {
        let reader: NewsReaderState, preferences: NewsPreferences
        let stories: [NewsArticle]
        let savedCount: Int
        private let saved: Set<String>, read: Set<String>
        init(reader: NewsReaderState, preferences: NewsPreferences, stories: [NewsArticle], savedCount: Int) {
            self.reader = reader; self.preferences = preferences; self.stories = stories; self.savedCount = savedCount
            saved = Set(stories.filter { reader.isSaved($0) }.map(\.id)); read = Set(stories.filter { reader.isRead($0) }.map(\.id))
        }
        func isSaved(_ article: NewsArticle) -> Bool { saved.contains(article.id) }
        func isRead(_ article: NewsArticle) -> Bool { read.contains(article.id) }
    }
    private struct Key: Equatable { let reader: String, history: String, preferences: String, news: Date?, posts: Int, adult: Bool, limit: Int }
    private var page: Page {
        worked.value(for: Key(reader: readerJSON, history: historyJSON, preferences: preferencesJSON, news: snapshot?.updatedAt, posts: postsRound, adult: store.includeAdult, limit: limit)) {
            let reader: NewsReaderState = decode(readerJSON) ?? NewsReaderState(), history: NewsReadingHistory = decode(historyJSON) ?? NewsReadingHistory()
            var preferences = (decode(preferencesJSON) ?? NewsPreferences()).forHome
            preferences.showsAdult = store.includeAdult
            var kept = NewsFeedQuery(); kept.collection = .saved
            let stories = NewsFeed.articles((snapshot?.articles ?? []) + posts, query: NewsFeedQuery(), preferences: preferences, reader: reader, history: history, library: [])
            return Page(reader: reader, preferences: preferences, stories: Array(stories.prefix(limit)),
                        savedCount: NewsFeed.articles([], query: kept, preferences: preferences, reader: reader, history: history, library: []).count)
        }
    }

    var body: some View {
        let page = self.page, stories = page.stories
        VStack(alignment: .leading, spacing: 14) {
            HomeWidgetHeader(title: L("Headlines")) {
                // A tap opens News; holding it offers its collections.
                Menu {
                    Button("Latest headlines") { navigation.openNews() }
                    Button("For You", systemImage: "sparkles") { navigation.openNews(.forYou) }
                    Button("Saved stories", systemImage: "bookmark") { navigation.openNews(.saved) }
                    Button("Reading history", systemImage: "clock") { navigation.openNews(.history) }
                } label: { SpotlightLink(title: L("All news")) } primaryAction: { navigation.openNews() }
                    .accessibilityLabel("All news").accessibilityIdentifier("home-news-collections")
            }
            if !stories.isEmpty {
                if style == .list || textSize.isAccessibilitySize { rows(stories, page) }
                else if style == .featured {
                    VStack(alignment: .leading, spacing: 8) {
                        if let first = stories.first { button(first, page) { HomeNewsBanner(article: first, isSaved: page.isSaved(first), layout: .banner) } }
                        if stories.count > 1 { rows(Array(stories.dropFirst()), page) }
                    }
                } else {
                    HomeShelf {
                        ForEach(stories) { article in
                            button(article, page) { HomeNewsBanner(article: article, isSaved: page.isSaved(article), layout: layout).frame(width: cardWidth) }
                        }
                    }
                }
                if snapshot?.isStale == true || error != nil {
                    Text("Showing saved headlines. Pull down to refresh.").font(.footnote).foregroundStyle(.secondary)
                }
                savedStories(page.savedCount)
            } else if loading || loadingPosts {
                HomeRowPlaceholder(height: layout == .compact ? 84 : visuals.newsBannerHeight)
            } else {
                Button { navigation.openNews() } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "newspaper").font(.title3).foregroundStyle(Theme.accent)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(error == nil ? "Your anime briefing" : "Headlines are taking a break").font(.callout.weight(.semibold))
                            Text(page.preferences.shownSources.isEmpty ? "Choose publishers under Edit Home, Headlines." : "Open News for stories, saved articles and your interests.")
                                .font(.subheadline).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right").foregroundStyle(Theme.accent)
                    }.foregroundStyle(.primary).companionPanel(padding: 14)
                }.buttonStyle(.plain)
            }
        }.animation(AppMotion.content(reduceMotion), value: stories.map(\.id))
            .animation(AppMotion.content(reduceMotion), value: loading)
            .accessibilityElement(children: .contain).accessibilityIdentifier("home-news-widget")
            .task(id: "\(scenePhase)-\(refreshID)") {
                guard scenePhase == .active else { return }
                await load(refresh: refreshID != appliedRefreshID)
                if !Task.isCancelled { appliedRefreshID = refreshID }
            }
            .task(id: PostsKey(sources: page.preferences.shownSources.filter(\.hasFullStories), active: scenePhase == .active, refresh: refreshID)) {
                await loadPosts(page.preferences.shownSources.filter(\.hasFullStories))
            }
            .onChange(of: store.includeAdult) { _, adult in if !adult, selected?.source.isAdult == true { selected = nil } }
            .sheet(item: $selected) { NewsArticlePage(article: $0, stories: stories, opened: record) }
    }
    /// Under the last headline, with a hairline above it like the rows have.
    @ViewBuilder private func savedStories(_ count: Int) -> some View {
        if count > 0 {
            VStack(alignment: .leading, spacing: 0) {
                if style != .carousel { HomeLine() }
                Button { navigation.openNews(.saved) } label: {
                    Label(L(count, "1 saved story", "\(count) saved stories"), systemImage: "bookmark").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accent)
                        .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityIdentifier("home-news-saved")
            }.padding(.top, -6)
        }
    }
    private var cardWidth: CGFloat {
        let preferred = layout == .compact ? visuals.value(264, 340) : (layout == .poster ? visuals.value(216, 280) : visuals.value(320, 460))
        return min(preferred, visuals.pageWidth * 0.94)
    }
    private func rows(_ stories: [NewsArticle], _ page: Page) -> some View {
        HomeRows(items: stories) { article in button(article, page) { HomeNewsRow(article: article, isSaved: page.isSaved(article), isRead: page.isRead(article)) } }
    }
    private func button<Label: View>(_ article: NewsArticle, _ page: Page, @ViewBuilder label: () -> Label) -> some View {
        Button { open(article) } label: { label() }.buttonStyle(.plain).accessibilityIdentifier("home-news-story-" + article.id)
            .contextMenu {
                Button(page.isSaved(article) ? "Remove saved story" : "Save story", systemImage: "bookmark") { toggleSaved(article) }
                Button("More headlines", systemImage: "newspaper") { navigation.openNews() }
            }
            .accessibilityAction(named: page.isSaved(article) ? "Remove saved story" : "Save story") { toggleSaved(article) }
    }
    @MainActor private func load(refresh: Bool = false) async {
        let attempt = UUID(); requestID = attempt; loading = snapshot == nil; error = nil
        defer { if requestID == attempt { loading = false } }
        if let cached = await store.news.cachedSnapshot(), requestID == attempt, !Task.isCancelled { snapshot = cached }
        do {
            let fresh = try await store.news.snapshot(refresh: refresh)
            try Task.checkCancellation()
            if requestID == attempt { snapshot = fresh }
        } catch is CancellationError {} catch { if requestID == attempt { self.error = error.localizedDescription } }
    }
    private struct PostsKey: Equatable { let sources: [NewsSource], active: Bool, refresh: Int }
    @MainActor private func loadPosts(_ sources: [NewsSource]) async {
        guard scenePhase == .active else { return }
        guard !sources.isEmpty else { if !posts.isEmpty { posts = []; postsRound += 1 }; loadingPosts = false; return }
        let client = store.news.posts, refresh = refreshID != appliedPostsRefresh
        var found: [NewsArticle] = []
        for source in sources { found += await client.cached(source).prefix(30) }
        guard !Task.isCancelled else { return }
        show(found)
        loadingPosts = found.isEmpty
        defer { if !Task.isCancelled { loadingPosts = false } }
        found = []
        for source in sources {
            // What was there last time stays when the website doesn't answer.
            if let fresh = try? await client.articles(from: source, refresh: refresh) { found += fresh.prefix(30) }
            else { found += await client.cached(source).prefix(30) }
        }
        guard !Task.isCancelled else { return }
        appliedPostsRefresh = refreshID
        show(found)
    }
    private func show(_ found: [NewsArticle]) {
        if posts != found { posts = found; postsRound += 1 }
    }
    private func open(_ article: NewsArticle) {
        guard article.source.accepts(article.url) else { return }
        record(article); selected = article
    }
    private func record(_ article: NewsArticle) {
        var history: NewsReadingHistory = decode(historyJSON) ?? NewsReadingHistory()
        history.record(article); historyJSON = encode(history)
        var state = page.reader; state.migrate(history); state.markRead(article); readerJSON = encode(state)
    }
    private func toggleSaved(_ article: NewsArticle) {
        var state = page.reader; state.toggleSaved(article); readerJSON = encode(state)
    }
    private func decode<T: Decodable>(_ value: String) -> T? { try? JSONDecoder().decode(T.self, from: Data(value.utf8)) }
    private func encode<T: Encodable>(_ value: T) -> String { (try? JSONEncoder().encode(value)).flatMap { String(data: $0, encoding: .utf8) } ?? "" }
}

/// Which publishers the headlines on Home come from: those of News, or its own.
/// In the widget's own options and in Customize News.
struct HomeNewsPublishers: View {
    @Binding var preferences: NewsPreferences
    let showsAdult: Bool
    var body: some View {
        Section {
            Toggle("Same as in News", isOn: Binding(get: { preferences.homeSources == nil }, set: { same in
                preferences.homeSources = same ? nil : Set(NewsSource.allCases.filter(preferences.isOn))
            })).accessibilityIdentifier("home-news-same")
            if let chosen = preferences.homeSources {
                ForEach(showsAdult ? NewsSource.allCases : NewsSource.standard, id: \.self) { source in
                    Toggle(source.label, isOn: Binding(get: { chosen.contains(source) }, set: { on in
                        if on { preferences.homeSources?.insert(source) } else { preferences.homeSources?.remove(source) }
                    })).accessibilityIdentifier("home-news-from-" + source.rawValue)
                }
            }
        } header: { Text("Publishers on Home") } footer: {
            Text(preferences.homeSources == nil ? L("Turn this off to choose other publishers for the headlines on Home.") : L("Only for the headlines on Home. News keeps its own publishers."))
        }
    }
}
/// The same, for pages that don't hold the news preferences themselves.
struct HomeNewsPublisherOptions: View {
    @EnvironmentObject private var store: AppStore
    @AppStorage("news.preferences.v1") private var json = ""
    var body: some View {
        HomeNewsPublishers(preferences: Binding(get: { (try? JSONDecoder().decode(NewsPreferences.self, from: Data(json.utf8))) ?? NewsPreferences() }, set: { value in
            if let data = try? JSONEncoder().encode(value) { json = String(decoding: data, as: UTF8.self) }
        }), showsAdult: store.includeAdult)
    }
}

extension NewsArticle {
    /// "2 hours ago", "yesterday".
    var homeAge: String? { publishedAt.map { min($0, .now).formatted(.relative(presentation: .named)) } }
}

/// A story's picture, from the feed or found on the publisher's page.
private struct HomeNewsArtwork: View {
    @EnvironmentObject private var store: AppStore
    let article: NewsArticle
    let size: CGFloat
    @State private var found: URL?
    var body: some View {
        GeometryReader { geometry in
            ArtworkImage(url: found ?? article.imageURL, pointSize: size) { $0.resizable().scaledToFill() } placeholder: {
                LinearGradient(colors: [Theme.accent.opacity(0.35), Theme.accent.opacity(0.12)], startPoint: .topLeading, endPoint: .bottomTrailing)
                    .overlay { Image(systemName: "newspaper").foregroundStyle(Theme.accent.opacity(0.6)) }
            }.frame(width: geometry.size.width, height: geometry.size.height).clipped()
        }.task(id: article.id) { found = await store.news.thumbnail(for: article) }.accessibilityHidden(true)
    }
}

private struct HomeNewsRow: View {
    @Environment(\.homeVisuals) private var visuals
    @Environment(\.dynamicTypeSize) private var textSize
    let article: NewsArticle
    let isSaved: Bool
    let isRead: Bool
    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(article.title).font(.callout.weight(.semibold)).lineLimit(textSize.isAccessibilitySize ? nil : 2)
                    .foregroundStyle(isRead ? Color.secondary : Color.primary)
                HomeNewsByline(article: article, isSaved: isSaved).foregroundStyle(.secondary)
            }.frame(maxWidth: .infinity, alignment: .leading)
            if !textSize.isAccessibilitySize {
                HomeNewsArtwork(article: article, size: 110).frame(width: visuals.value(92, 120), height: visuals.value(64, 80))
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
        }.multilineTextAlignment(.leading).contentShape(Rectangle()).accessibilityElement(children: .combine)
    }
}

/// Who wrote it and when.
private struct HomeNewsByline: View {
    let article: NewsArticle
    let isSaved: Bool
    var body: some View {
        HStack(spacing: 5) {
            Text([article.source.label, article.homeAge].compactMap { $0 }.joined(separator: " · "))
            if isSaved { Image(systemName: "bookmark.fill").imageScale(.small).accessibilityLabel("Saved") }
        }.font(.footnote).lineLimit(1)
    }
}

private struct HomeNewsBanner: View {
    @Environment(\.homeVisuals) private var visuals
    @Environment(\.dynamicTypeSize) private var textSize
    let article: NewsArticle
    let isSaved: Bool
    let layout: HomeWidgetLayout
    var body: some View {
        Group {
            switch layout {
            case .banner: lead
            case .poster: upright
            case .compact: slim
            }
        }.accessibilityElement(children: .combine)
    }
    private var slim: some View {
        HStack(spacing: 12) {
            HomeNewsArtwork(article: article, size: 96).frame(width: 84, height: 72).clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            VStack(alignment: .leading, spacing: 4) {
                Text(article.title).font(.subheadline.weight(.semibold)).lineLimit(2).multilineTextAlignment(.leading)
                HomeNewsByline(article: article, isSaved: isSaved).foregroundStyle(.secondary)
            }.frame(maxWidth: .infinity, alignment: .leading)
        }.foregroundStyle(.primary).padding(10).frame(height: 92).panelBackground(18).contentShape(Rectangle())
    }
    private var upright: some View {
        VStack(alignment: .leading, spacing: 9) {
            HomeNewsArtwork(article: article, size: 280).frame(height: visuals.value(124, 164)).clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            Text(article.title).font(.subheadline.weight(.semibold)).lineLimit(2, reservesSpace: true).multilineTextAlignment(.leading)
            HomeNewsByline(article: article, isSaved: isSaved).foregroundStyle(.secondary)
        }.foregroundStyle(.primary).contentShape(Rectangle())
    }
    private var lead: some View {
        HomePictureCard(height: visuals.newsBannerHeight * (textSize.isAccessibilitySize ? 1.4 : 1)) { HomeNewsArtwork(article: article, size: max($0.width, $0.height)) } content: {
            VStack(alignment: .leading, spacing: 7) {
                Spacer(minLength: 0)
                Text(article.title).font(.title3.weight(.bold)).lineLimit(3)
                HomeNewsByline(article: article, isSaved: isSaved).foregroundStyle(.white.opacity(0.86))
            }.padding(18).frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
