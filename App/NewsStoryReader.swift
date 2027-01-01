import SwiftUI
import AnimeCore

/// A tapped story: a page of the app where the publisher offers the whole text,
/// the publisher's own page otherwise.
struct NewsArticlePage: View {
    let article: NewsArticle
    /// The list it was opened from, for the story after it.
    var stories: [NewsArticle] = []
    /// Called for each story that is opened from this page.
    var opened: (NewsArticle) -> Void = { _ in }
    var body: some View {
        if article.source.hasFullStories { NewsStoryReader(article: article, stories: stories, opened: opened).modifier(WidePage()) } else { ArticleBrowser(url: article.url).ignoresSafeArea() }
    }
}

/// As large as a page on an iPad, where a sheet is a small window otherwise.
private struct WidePage: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) { content.presentationSizing(.page) } else { content }
    }
}

/// The window a story opens in, one story after the other. Nothing in it leaves
/// the app.
private struct NewsStoryReader: View {
    @Environment(\.dismiss) private var dismiss
    @State private var article: NewsArticle
    /// As the list was when the page opened: reading a story can take it off the list.
    @State private var stories: [NewsArticle]
    private let opened: (NewsArticle) -> Void
    init(article: NewsArticle, stories: [NewsArticle], opened: @escaping (NewsArticle) -> Void) {
        _article = State(initialValue: article)
        _stories = State(initialValue: stories.filter(\.source.hasFullStories))
        self.opened = opened
    }
    private var next: NewsArticle? {
        guard let index = stories.firstIndex(where: { $0.id == article.id }), index + 1 < stories.count else { return nil }
        return stories[index + 1]
    }
    var body: some View {
        AppNavigationStack {
            NewsStoryScreen(article: article, next: next, opened: opened, read: { article = $0; opened($0) }, close: { dismiss() })
        }
    }
}

/// One story with its buttons: the first of the window, or one that another story links to.
private struct NewsStoryScreen: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.stackNavigator) private var navigator
    @AppStorage("news.reader.v1") private var readerJSON = ""
    private var look = NewsTextLook()
    let article: NewsArticle
    var next: NewsArticle?
    let opened: (NewsArticle) -> Void
    var read: (NewsArticle) -> Void = { _ in }
    /// Nil for a page that has a Back button.
    var close: (() -> Void)?
    @State private var isSaved = false
    @State private var showsText = false
    @State private var website: NewsWebsite?

    var body: some View {
        Group {
            if article.source.isAdult && !store.includeAdult { ContentUnavailableView("Adult content is hidden", systemImage: "eye.slash") }
            else { NewsStoryPage(article: article, next: next, website: $website, read: read).id(article.id) }
        }
        .newsPaper(look.paper)
        .navigationTitle(article.source.label).navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let close { ToolbarItem(placement: .cancellationAction) { Button("Close", action: close).accessibilityIdentifier("news-reader-close") } }
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button { showsText = true } label: { Image(systemName: "textformat.size") }
                    .accessibilityLabel("Text options").accessibilityIdentifier("news-reader-text")
                    // Beside the button on an iPad, low on the screen on an iPhone.
                    .popover(isPresented: $showsText) { NewsTextOptionsView().frame(minWidth: 340, minHeight: 320) }
                Button { toggleSaved() } label: { Image(systemName: isSaved ? "bookmark.fill" : "bookmark") }
                    .accessibilityLabel(isSaved ? "Remove saved story" : "Save story").accessibilityIdentifier("news-reader-save")
                ShareLink(item: article.url) { Image(systemName: "square.and.arrow.up") }.accessibilityLabel("Share story")
            }
        }
        .environment(\.openURL, OpenURLAction { url in open(url) })
        .sheet(item: $website) { ArticleBrowser(url: $0.url).ignoresSafeArea() }
        .onChange(of: readerJSON, initial: true) { _, _ in isSaved = reader.isSaved(article) }
        .onChange(of: article) { _, story in isSaved = reader.isSaved(story) }
    }
    private func open(_ url: URL) -> OpenURLAction.Result {
        guard url.scheme == "https" || url.scheme == "http" else { return .discarded }
        let source = article.source
        if source.isStory(url), let navigator {
            guard url.path != article.url.path else { return .discarded }
            let opened = opened
            navigator.open { NewsLinkedStory(url: url, source: source, opened: opened) }
        } else { website = NewsWebsite(url: url) }
        return .handled
    }
    private var reader: NewsReaderState { (try? JSONDecoder().decode(NewsReaderState.self, from: Data(readerJSON.utf8))) ?? NewsReaderState() }
    private func toggleSaved() {
        var value = reader; value.toggleSaved(article)
        if let data = try? JSONEncoder().encode(value) { readerJSON = String(decoding: data, as: UTF8.self) }
    }
}

/// A story another story links to. Only its address is known at first.
private struct NewsLinkedStory: View {
    @EnvironmentObject private var store: AppStore
    private var look = NewsTextLook()
    let url: URL
    let source: NewsSource
    let opened: (NewsArticle) -> Void
    @State private var article: NewsArticle?
    @State private var problem: String?
    @State private var attempt = 0
    @State private var website: NewsWebsite?
    var body: some View {
        if let article { NewsStoryScreen(article: article, opened: opened) }
        else {
            VStack(spacing: 16) {
                if let problem {
                    NoticeView(message: problem) { attempt += 1 }
                    Button("Open on \(source.label)") { website = NewsWebsite(url: url) }.buttonStyle(.bordered)
                } else { ProgressView("Loading the story…") }
            }.padding(18).frame(maxWidth: .infinity, maxHeight: .infinity)
                .newsPaper(look.paper)
                .navigationTitle(source.label).navigationBarTitleDisplayMode(.inline)
                .sheet(item: $website) { ArticleBrowser(url: $0.url).ignoresSafeArea() }
                .task(id: attempt) { await load() }
        }
    }
    private func load() async {
        problem = nil
        do {
            guard let found = try await store.news.posts.article(at: url, source: source) else {
                problem = L("This page can only be opened on the website."); return
            }
            guard !Task.isCancelled else { return }
            opened(found); article = found
        } catch is CancellationError {} catch { if !Task.isCancelled { problem = error.localizedDescription } }
    }
}

/// The anime a review is about: its page with a tap, and into Planning with the plus.
private struct NewsSeriesCard: View {
    @EnvironmentObject private var store: AppStore
    let article: NewsArticle
    let name: String
    let paper: NewsPaper
    @State private var anime: Anime?
    @State private var searching = true
    @State private var saving = false
    @State private var problem: String?
    var body: some View {
        Group {
            if let anime { card(anime) }
            // Keeps the text below from moving when the card comes.
            else if searching { RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Spotlight.panel).frame(height: 104).overlay { ProgressView() } }
        }.task { await find() }
    }
    private func card(_ anime: Anime) -> some View {
        let entry = store.entry(for: anime.id)
        return NavigationLink(value: AnimeRoute(id: anime.id, preview: anime)) {
            HStack(spacing: 14) {
                ArtworkImage(url: anime.coverURL, pointSize: 90) { $0.resizable().scaledToFill() } placeholder: { Rectangle().fill(Spotlight.panel) }
                    .frame(width: 54, height: 80).clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous)).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(anime.displayTitle).font(.headline).lineLimit(2).multilineTextAlignment(.leading)
                    Text(detail(anime)).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                    Text(problem ?? state(entry)).font(.subheadline).foregroundStyle(paper.accent).lineLimit(2).multilineTextAlignment(.leading)
                }.frame(maxWidth: .infinity, alignment: .leading)
                if entry == nil { Color.clear.frame(width: 44, height: 44) }
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.secondary).accessibilityHidden(true)
            }.padding(12).background(Spotlight.panel, in: RoundedRectangle(cornerRadius: 18, style: .continuous)).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityIdentifier("news-reader-series")
            .overlay(alignment: .trailing) {
                if entry == nil {
                    Button { Task { await add(anime) } } label: {
                        Group { if saving { ProgressView().tint(paper.onAccent) } else { Image(systemName: "plus").font(.headline).foregroundStyle(paper.onAccent) } }
                            .frame(width: 44, height: 44).background(paper.accent, in: Circle())
                    }.buttonStyle(.plain).disabled(saving).padding(.trailing, 36)
                        .accessibilityLabel("Add to Planning").accessibilityIdentifier("news-reader-series-add")
                }
            }
    }
    private func state(_ entry: LibraryEntry?) -> String {
        guard let entry else { return L("Not in your library") }
        return [L("In your library"), entry.status?.label].compactMap { $0 }.joined(separator: " · ")
    }
    private func detail(_ anime: Anime) -> String {
        let format = anime.format.map { ["TV", "OVA", "ONA"].contains($0) ? $0 : tr($0.replacingOccurrences(of: "_", with: " ").capitalized) }
        let episodes = anime.episodes.flatMap { $0 > 0 ? L($0, "1 episode", "\($0.formatted()) episodes") : nil }
        return [format, episodes, anime.seasonYear.map(String.init)].compactMap { $0 }.joined(separator: " · ")
    }
    private func find() async {
        guard anime == nil, searching else { return }
        let found = (try? await store.aniList.search(name, includeAdult: store.includeAdult).media ?? []) ?? []
        guard !Task.isCancelled else { return }
        let year = article.publishedAt.map { Calendar.current.component(.year, from: $0) }
        anime = NewsSeries.match(name, in: found.filter { store.isVisible($0) }, year: year)
        searching = false
    }
    private func add(_ anime: Anime) async {
        guard !saving else { return }
        saving = true; problem = nil
        defer { saving = false }
        do { try await store.save(anime: anime, progress: 0, status: .planning) } catch { problem = error.localizedDescription }
    }
}

private struct NewsWebsite: Identifiable { let url: URL; var id: URL { url } }

/// One story's text and pictures. Pictures open in the full-screen viewer. A
/// story left half read opens where it was left.
private struct NewsStoryPage: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var look = NewsTextLook()
    let article: NewsArticle
    let next: NewsArticle?
    @Binding var website: NewsWebsite?
    let read: (NewsArticle) -> Void
    /// What stands in one line of the page.
    private enum Row { case block(NewsStoryBody.Block), pictures([NewsStoryBody.Picture], ratio: Double) }
    private static let top = -1
    private static let across = UIDevice.current.userInterfaceIdiom == .pad ? 3 : 2
    @State private var rows: [Row]?
    @State private var previews: [AnimeImagePreview] = []
    @State private var problem: String?
    @State private var attempt = 0
    @State private var picture: AnimeImagePreview?
    @State private var place: Int?
    @State private var finished = false
    @State private var resumed = false

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(article.title).font(look.font(.title2, .bold)).fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader).accessibilityIdentifier("news-reader-title")
                    Text([article.source.label, article.homeAge].compactMap { $0 }.joined(separator: " · ")).font(.subheadline).foregroundStyle(.secondary)
                    if let name = NewsSeries.name(in: article.title) { NewsSeriesCard(article: article, name: name, paper: look.paper).padding(.top, 8) }
                }.padding(.bottom, 4).id(Self.top)
                if let rows {
                    ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                        switch row {
                        case .block(let block): view(block)
                        case .pictures(let pictures, let ratio): line(pictures, ratio: ratio)
                        }
                    }
                    end
                } else {
                    if let summary = article.summary { Text(summary).font(look.font(.body)).foregroundStyle(.secondary) }
                    if let problem {
                        NoticeView(message: problem) { attempt += 1 }
                        Button("Open on \(article.source.label)") { website = NewsWebsite(url: article.url) }.buttonStyle(.bordered)
                    } else {
                        ProgressView("Loading the story…").frame(maxWidth: .infinity).padding(40)
                    }
                }
            }.scrollTargetLayout()
                .padding(.horizontal, 18).padding(.top, 14).padding(.bottom, 40)
                .frame(maxWidth: 760, alignment: .leading).frame(maxWidth: .infinity)
        }
        .scrollPosition(id: $place, anchor: .top)
        .accessibilityIdentifier("news-reader")
        .overlay(alignment: .bottom) { if resumed { resumedNote } }
        .fullScreenCover(item: $picture) { AnimeImageViewer(preview: $0, gallery: previews) }
        .task(id: attempt) { await load() }
        .onDisappear { keepPlace() }
        .onChange(of: scenePhase) { _, phase in if phase != .active { keepPlace() } }
    }

    private var end: some View {
        VStack(alignment: .leading, spacing: 14) {
            Button { website = NewsWebsite(url: article.url) } label: {
                Label("Open on \(article.source.label)", systemImage: "globe").frame(maxWidth: .infinity, minHeight: 32)
            }.buttonStyle(.bordered).accessibilityIdentifier("news-reader-website")
            if let next {
                Button { keepPlace(); read(next) } label: {
                    HStack(spacing: 14) {
                        NewsPicture(article: next, size: 110).frame(width: 110, height: 74).clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Next story").font(.footnote.weight(.semibold)).foregroundStyle(look.paper.accent)
                            Text(next.title).font(.callout.weight(.semibold)).lineLimit(3).multilineTextAlignment(.leading)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
                    }.padding(12).background(Spotlight.panel, in: RoundedRectangle(cornerRadius: 16, style: .continuous)).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityIdentifier("news-reader-next")
            }
        }.padding(.top, 8).onAppear { finished = true }.onDisappear { finished = false }
    }
    private var resumedNote: some View {
        HStack(spacing: 14) {
            Text("Continued where you stopped").font(.subheadline)
            Button("Start over") {
                resumed = false
                withAnimation(AppMotion.content(reduceMotion)) { place = Self.top }
            }.font(.subheadline.weight(.semibold)).foregroundStyle(look.paper.accent).accessibilityIdentifier("news-reader-start-over")
        }.padding(.horizontal, 18).frame(minHeight: 46).background(.regularMaterial, in: Capsule()).padding(.bottom, 14)
            .transition(.opacity)
            .task {
                try? await Task.sleep(for: .seconds(6))
                if !Task.isCancelled { withAnimation { resumed = false } }
            }
    }

    @ViewBuilder private func view(_ block: NewsStoryBody.Block) -> some View {
        switch block {
        case .heading(let runs): Text(text(runs)).font(look.font(.title3, .bold)).fixedSize(horizontal: false, vertical: true).padding(.top, 10).accessibilityAddTraits(.isHeader)
        case .paragraph(let runs): Text(text(runs)).font(look.font(.body)).lineSpacing(look.spacing.points).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
        case .item(let runs):
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(verbatim: "•").foregroundStyle(look.paper.accent).accessibilityHidden(true)
                Text(text(runs)).font(look.font(.body)).lineSpacing(look.spacing.points).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            }
        case .quote(let runs):
            Text(text(runs)).font(look.font(.body)).lineSpacing(look.spacing.points).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                .padding(.leading, 14).overlay(alignment: .leading) { Capsule().fill(look.paper.accent).frame(width: 3) }
        case .pictures(let pictures):
            VStack(spacing: 8) {
                ForEach(Array(pictures.enumerated()), id: \.offset) { _, item in tile(item, ratio: item.ratio ?? 16 / 9, size: 720) }
            }
        case .video(let url):
            Button { website = NewsWebsite(url: url) } label: {
                HStack(spacing: 12) {
                    Image(systemName: "play.circle.fill").font(.title).foregroundStyle(look.paper.accent)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Play video").font(.callout.weight(.semibold))
                        Text(verbatim: url.host ?? "").font(.footnote).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                }.padding(14).background(Spotlight.panel, in: RoundedRectangle(cornerRadius: 16, style: .continuous)).contentShape(Rectangle())
            }.buttonStyle(.plain)
        }
    }
    /// Pictures side by side, so a review with a hundred of them stays readable.
    private func line(_ pictures: [NewsStoryBody.Picture], ratio: Double) -> some View {
        HStack(spacing: 6) {
            ForEach(Array(pictures.enumerated()), id: \.offset) { _, item in tile(item, ratio: ratio, size: 260) }
            ForEach(0..<max(0, Self.across - pictures.count), id: \.self) { _ in Color.clear.aspectRatio(CGFloat(ratio), contentMode: .fit) }
        }.padding(.bottom, -10)
    }
    /// One or two pictures go across the page, more of them stand in lines.
    private static func rows(of story: NewsStoryBody) -> [Row] {
        story.blocks.flatMap { block -> [Row] in
            guard case .pictures(let all) = block, all.count > 2 else { return [.block(block)] }
            let ratio = all.first?.ratio ?? 16 / 9
            return stride(from: 0, to: all.count, by: across).map { .pictures(Array(all[$0..<min(all.count, $0 + across)]), ratio: ratio) }
        }
    }
    private func tile(_ item: NewsStoryBody.Picture, ratio: Double, size: CGFloat) -> some View {
        Button { picture = preview(item) } label: {
            Color.clear.aspectRatio(CGFloat(ratio), contentMode: .fit).overlay {
                ArtworkImage(url: item.url, pointSize: size) { $0.resizable().scaledToFill() } placeholder: { Theme.secondarySurface }
            }.clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous)).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel("Picture").accessibilityIdentifier("news-reader-picture")
    }
    private func preview(_ item: NewsStoryBody.Picture) -> AnimeImagePreview {
        AnimeImagePreview(url: item.full, title: article.title, source: article.source.label, thumbnail: item.url)
    }
    private func text(_ runs: [NewsStoryBody.Run]) -> AttributedString {
        runs.reduce(into: AttributedString()) { whole, run in
            var part = AttributedString(run.text)
            var intent: InlinePresentationIntent = []
            if run.bold { intent.insert(.stronglyEmphasized) }
            if run.italic { intent.insert(.emphasized) }
            if run.struck { intent.insert(.strikethrough) }
            if !intent.isEmpty { part.inlinePresentationIntent = intent }
            if let link = run.link { part.link = link; part.foregroundColor = look.paper.accent }
            whole += part
        }
    }

    private func load() async {
        guard rows == nil, !article.source.isAdult || store.includeAdult else { return }
        problem = nil
        do {
            let found = try await store.news.posts.story(article)
            guard !Task.isCancelled else { return }
            previews = found.pictures.map(preview)
            let rows = Self.rows(of: found)
            self.rows = rows
            if let row = Self.places.row(in: article), row < rows.count {
                // The rows have to be there before one of them can be gone to.
                try? await Task.sleep(for: .milliseconds(80))
                guard !Task.isCancelled else { return }
                place = row; resumed = true
            }
        } catch is CancellationError { return } catch { if !Task.isCancelled { problem = error.localizedDescription }; return }
        if let next { await store.news.posts.prepare([next]) }
    }
    private static var places: NewsReadingPlaces {
        UserDefaults.standard.data(forKey: NewsReadingPlaces.storageKey).flatMap { try? JSONDecoder().decode(NewsReadingPlaces.self, from: $0) } ?? NewsReadingPlaces()
    }
    private func keepPlace() {
        guard rows != nil else { return }
        var places = Self.places
        places.keep(place, in: article, finished: finished)
        if let data = try? JSONEncoder().encode(places) { UserDefaults.standard.set(data, forKey: NewsReadingPlaces.storageKey) }
    }
}
