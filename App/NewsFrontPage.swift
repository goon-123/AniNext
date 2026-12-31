import SwiftUI
import AnimeCore

/// What can be done with a story, wherever it stands on the page.
struct NewsStoryActions {
    let open: (NewsArticle) -> Void
    let openExternally: (NewsArticle) -> Void
    let save: (NewsArticle) -> Void
    let markRead: (NewsArticle) -> Void
    let source: (NewsSource) -> Void
    let plan: (NewsStory) -> Void
}
/// A story about a new anime, and whether it is in Planning by now.
struct NewsPlanState: Equatable {
    let name: String
    let label: String
    let isDone: Bool
    let isBusy: Bool
}
struct NewsPlanningChoice: Identifiable {
    let id: String
    let name: String
    let found: [Anime]
}

extension NewsStory {
    /// The first kind of news it is, from its headline.
    var topic: NewsTopic? { [NewsTopic.dubs, .trailers, .manga, .reviews, .events, .industry, .announcements].first { $0.matches(lead) } }
    /// "Anime News Network and 2 more · 3 hours ago"
    var byline: String {
        [lead.source.label + (others.isEmpty ? "" : L(" and \(others.count) more")), lead.homeAge].compactMap { $0 }.joined(separator: " · ")
    }
    var identifier: String { lead.url.lastPathComponent }
}

/// Clear over the picture, solid once the page moved under it. Only this reads
/// the place, so the page isn't drawn again while it scrolls.
struct NewsBar: ViewModifier {
    @ObservedObject var place: HeaderPlace
    let onPicture: Bool
    func body(content: Content) -> some View {
        content.toolbarBackground(place.passed ? Visibility.visible : Visibility.hidden, for: .navigationBar)
            .toolbarColorScheme(onPicture && !place.passed ? .dark : nil, for: .navigationBar)
    }
}

/// What a story is about: its kind and the library title in it.
private struct NewsKicker: View {
    let story: NewsStory
    let title: String?
    var note: String? = nil
    var unread = false
    var body: some View {
        HStack(spacing: 7) {
            if unread { Circle().fill(Theme.accent).frame(width: 7, height: 7).accessibilityLabel("Unread") }
            Text([story.topic?.label ?? "News", title ?? note].compactMap { $0 }.joined(separator: " · ")).lineLimit(1)
        }.font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accent)
    }
}

/// Fills its place with a story's picture, found on the publisher's page when
/// the feed has none.
struct NewsPicture: View {
    @EnvironmentObject private var store: AppStore
    let article: NewsArticle
    let size: CGFloat
    @State private var found: URL?
    var body: some View {
        GeometryReader { geometry in
            ArtworkImage(url: article.imageURL ?? found, pointSize: size) { $0.resizable().scaledToFill() } placeholder: {
                LinearGradient(colors: [Theme.accent.opacity(0.32), Theme.accent.opacity(0.10)], startPoint: .topLeading, endPoint: .bottomTrailing)
                    .overlay { Image(systemName: "newspaper").font(.title3).foregroundStyle(Theme.accent.opacity(0.6)) }
            }.frame(width: geometry.size.width, height: geometry.size.height).clipped()
        }.task(id: article.id) { if article.imageURL == nil { found = await store.news.thumbnail(for: article) } }
            .allowsHitTesting(false).accessibilityHidden(true)
    }
}

/// The first story: its picture as large as it stays sharp, over a soft copy of
/// itself, with the headline under it. Beside it where there is room.
struct NewsLead: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.displayScale) private var displayScale
    @Environment(\.dynamicTypeSize) private var textSize
    let story: NewsStory
    let title: String?
    let isRead: Bool
    let isSaved: Bool
    let viewport: SpotlightViewport
    let header: HeaderPlace
    let listen: [NewsArticle]
    let plan: NewsPlanState?
    @Binding var playing: String?
    let actions: NewsStoryActions
    @State private var picture: CGImage?
    @State private var pictureOf: String?
    private var beside: Bool { viewport.width >= 700 && !textSize.isAccessibilitySize }
    /// How wide the picture may be without being enlarged past what the eye sees.
    private func width(within space: CGFloat) -> CGFloat {
        guard let picture else { return space }
        return min(space, CGFloat(picture.width) / displayScale * 1.35)
    }
    var body: some View {
        Group { if beside { wide } else { tall } }
            .overlay(alignment: .top) { veil }
            .background(alignment: .top) { backdrop }
            .animation(.easeOut(duration: 0.3), value: picture != nil)
            .task(id: story.id) {
                var address = story.articles.lazy.compactMap(\.imageURL).first
                if address == nil { address = await store.news.thumbnail(for: story.lead) }
                guard let address, let bitmap = try? await ArtworkPipeline.shared.image(at: address, pixels: 1536), !Task.isCancelled else {
                    if !Task.isCancelled { picture = nil; pictureOf = story.id }
                    return
                }
                picture = bitmap.image; pictureOf = story.id
            }
            .accessibilityElement(children: .contain).accessibilityIdentifier("news-lead")
    }
    private var tall: some View {
        let room = viewport.width, shown = width(within: room), full = shown >= room * 0.98
        let height = (full ? room : shown) * 9 / 16
        return VStack(alignment: .leading, spacing: 0) {
            Button { actions.open(story.lead) } label: {
                art.frame(width: full ? room : shown, height: height)
                    .mask { if full { LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.16), .init(color: .black, location: 0.74), .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom) } else { RoundedRectangle(cornerRadius: 18, style: .continuous) } }
                    .frame(maxWidth: .infinity).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityHidden(true)
                .padding(.top, full ? max(0, viewport.top - 14) : viewport.top + 8)
            words(lines: 5).padding(.top, full ? -6 : 18).padding(.horizontal, viewport.inset)
        }
    }
    private var wide: some View {
        let room = min(620, (viewport.width - viewport.inset * 2) * 0.5), shown = width(within: room)
        return HStack(alignment: .center, spacing: 36) {
            words(lines: 4).frame(maxWidth: .infinity, alignment: .leading)
            Button { actions.open(story.lead) } label: {
                art.frame(width: shown, height: shown * 9 / 16).clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                    .shadow(color: .black.opacity(0.3), radius: 24, y: 12).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityHidden(true)
        }.padding(.horizontal, viewport.inset).padding(.top, viewport.top + 14).padding(.bottom, 10)
    }
    private var art: some View {
        ZStack {
            Rectangle().fill(Spotlight.panel).overlay { if pictureOf == story.id, picture == nil { Image(systemName: story.topic?.symbol ?? "newspaper").font(.system(size: 52, weight: .light)).foregroundStyle(.secondary) } }
            if let picture { Image(decorative: picture, scale: displayScale).resizable().scaledToFill().transition(.opacity) }
        }
    }
    /// The page's own color behind the top bar, so its words and buttons read on any picture.
    private var veil: some View {
        LinearGradient(stops: [.init(color: Theme.background.opacity(0.88), location: 0), .init(color: Theme.background.opacity(0.8), location: 0.72), .init(color: Theme.background.opacity(0), location: 1)],
                       startPoint: .top, endPoint: .bottom)
            .frame(height: viewport.top + 26).allowsHitTesting(false).accessibilityHidden(true)
    }
    /// The same picture, far out of focus, running out into the page.
    private var backdrop: some View {
        GeometryReader { geometry in
            ZStack {
                if let picture {
                    Image(decorative: picture, scale: displayScale).resizable().scaledToFill()
                        .frame(width: geometry.size.width, height: geometry.size.height).blur(radius: 50, opaque: true).opacity(0.75)
                }
                LinearGradient(stops: [.init(color: Theme.background.opacity(beside ? 0.45 : 0.1), location: 0.1), .init(color: Theme.background.opacity(0.86), location: beside ? 0.7 : 0.55), .init(color: Theme.background, location: 1)], startPoint: .top, endPoint: .bottom)
            }.frame(width: geometry.size.width, height: geometry.size.height).clipped()
        }.allowsHitTesting(false).accessibilityHidden(true)
    }
    private func words(lines: Int) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            SpotlightTopMarker(top: viewport.top - Spotlight.header - 4, header: header)
            NewsKicker(story: story, title: title)
            Button { actions.open(story.lead) } label: {
                VStack(alignment: .leading, spacing: 8) {
                    Text(story.lead.title).font(.system(.title, weight: .bold)).lineLimit(lines).minimumScaleFactor(0.8).fixedSize(horizontal: false, vertical: true)
                    if let summary = story.lead.summary, !summary.isEmpty { Text(summary).font(.callout).foregroundStyle(.secondary).lineLimit(3) }
                    Text(story.byline).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                }.multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading).padding(.top, 5).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityElement(children: .combine).accessibilityIdentifier("news-story-\(story.identifier)")
            NewsStoryControls(story: story, plan: plan, playing: $playing, actions: actions, stacked: true) {
                HStack(spacing: 8) {
                    NewsListenButton(articles: listen)
                    Button { actions.save(story.lead) } label: { SpotlightRound(symbol: isSaved ? "bookmark.fill" : "bookmark", size: 44) }
                        .accessibilityLabel(isSaved ? "Remove saved story" : "Save story").accessibilityIdentifier("news-save-\(story.identifier)")
                    ShareLink(item: story.lead.url) { SpotlightRound(symbol: "square.and.arrow.up", size: 44) }.accessibilityLabel("Share story")
                    NewsStoryMenu(story: story, isRead: isRead, actions: actions) { SpotlightRound(symbol: "ellipsis", size: 44) }
                }
            }.padding(.top, 14)
        }
    }
}

/// Starts reading the page's headlines aloud, and stops it.
private struct NewsListenButton: View {
    @ObservedObject private var listening = NewsListening.shared
    let articles: [NewsArticle]
    var body: some View {
        let on = listening.current != nil
        Button { if on { listening.stop() } else { listening.start(articles) } } label: { SpotlightChip(title: on ? L("Stop") : L("Listen"), symbol: on ? "stop.fill" : "speaker.wave.2.fill") }
            .buttonStyle(.plain).accessibilityLabel(on ? "Stop reading aloud" : "Read the headlines aloud").accessibilityIdentifier("news-listen")
    }
}

/// Everything else that can be done with a story.
private struct NewsStoryMenu<Icon: View>: View {
    let story: NewsStory
    let isRead: Bool
    let actions: NewsStoryActions
    @ViewBuilder let icon: () -> Icon
    var body: some View {
        Menu {
            Button(isRead ? "Mark as unread" : "Mark as read", systemImage: isRead ? "circle" : "checkmark.circle") { actions.markRead(story.lead) }
            Button("Open in Safari", systemImage: "safari") { actions.openExternally(story.lead) }
            Button("More from \(story.lead.source.label)", systemImage: "newspaper") { actions.source(story.lead.source) }
        } label: { icon() }.accessibilityLabel("Story options").accessibilityIdentifier("news-options-\(story.identifier)")
    }
}

/// A story about something in the library, as a card in the row under the filters.
struct NewsLibraryCard: View {
    let story: NewsStory
    let isRead: Bool
    let width: CGFloat
    let open: (NewsArticle) -> Void
    var body: some View {
        Button { open(story.lead) } label: {
            VStack(alignment: .leading, spacing: 4) {
                NewsPicture(article: story.lead, size: width).frame(width: width, height: (width * 0.6).rounded()).clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                Text(story.lead.title).font(.callout.weight(.semibold)).lineLimit(3, reservesSpace: true).padding(.top, 5)
                Text(story.byline).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
            }.multilineTextAlignment(.leading).frame(width: width, alignment: .topLeading).opacity(isRead ? 0.6 : 1).contentShape(Rectangle()).accessibilityElement(children: .combine)
        }.buttonStyle(.plain).accessibilityIdentifier("news-mine-\(story.identifier)")
    }
}

/// A picture that opens another page of the app.
struct NewsDoor: View {
    let title: String
    let detail: String
    let symbol: String
    let picture: URL?
    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Image(systemName: symbol).font(.body.weight(.semibold))
            Spacer(minLength: 0)
            Text(title).font(.headline).lineLimit(1)
            Text(detail).font(.footnote).opacity(0.85).lineLimit(1)
        }.foregroundStyle(.white).padding(14).frame(maxWidth: .infinity, minHeight: 104, alignment: .leading)
            .background {
                GeometryReader { geometry in
                    ArtworkImage(url: picture, pointSize: 260) { $0.resizable().scaledToFill() } placeholder: {
                        LinearGradient(colors: [Theme.accent.opacity(0.7), Theme.accent.opacity(0.35)], startPoint: .topLeading, endPoint: .bottomTrailing)
                    }.frame(width: geometry.size.width, height: geometry.size.height).clipped()
                        .overlay { LinearGradient(colors: [.black.opacity(0.35), .black.opacity(0.65)], startPoint: .top, endPoint: .bottom) }
                }
            }.clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous)).contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }
}

/// One line of the list: the headline, its picture and what can be done with it.
struct NewsHeadlineRow: View {
    @Environment(\.dynamicTypeSize) private var textSize
    let story: NewsStory
    let title: String?
    /// Why it is in For You, when no library title is.
    let followed: String?
    let compact: Bool
    let isRead: Bool
    let isSaved: Bool
    let plan: NewsPlanState?
    @Binding var playing: String?
    let actions: NewsStoryActions
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button { actions.open(story.lead) } label: {
                HStack(alignment: .top, spacing: 14) {
                    VStack(alignment: .leading, spacing: 5) {
                        NewsKicker(story: story, title: title, note: followed, unread: !isRead)
                        Text(story.lead.title).font(compact ? .callout.weight(.semibold) : .headline).fixedSize(horizontal: false, vertical: true)
                        Text(story.byline).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                    if !textSize.isAccessibilitySize {
                        let side: CGFloat = compact ? 72 : 104
                        NewsPicture(article: story.lead, size: side * 1.6).frame(width: side, height: side).clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                }.multilineTextAlignment(.leading).opacity(isRead ? 0.6 : 1).contentShape(Rectangle()).accessibilityElement(children: .combine)
            }.buttonStyle(.plain).accessibilityIdentifier("news-story-\(story.identifier)")
            NewsStoryControls(story: story, plan: plan, playing: $playing, actions: actions) {
                HStack(spacing: 0) {
                    Button { actions.save(story.lead) } label: { icon(isSaved ? "bookmark.fill" : "bookmark", isSaved ? Theme.accent : Color.secondary) }
                        .accessibilityLabel(isSaved ? "Remove saved story" : "Save story").accessibilityIdentifier("news-save-\(story.identifier)")
                    ShareLink(item: story.lead.url) { icon("square.and.arrow.up", .secondary) }.accessibilityLabel("Share story")
                    NewsStoryMenu(story: story, isRead: isRead, actions: actions) { icon("ellipsis", .secondary) }
                }.padding(.leading, -13)
            }.padding(.vertical, 2)
            HomeLine()
        }.padding(.top, 15)
    }
    private func icon(_ symbol: String, _ color: Color) -> some View {
        Image(systemName: symbol).font(.body).foregroundStyle(color).frame(width: 44, height: 44).contentShape(Rectangle())
    }
}

/// A story's buttons, with what they open: its other publishers, its trailer in
/// place, and Planning for a show just announced.
private struct NewsStoryControls<Icons: View>: View {
    @EnvironmentObject private var store: AppStore
    let story: NewsStory
    let plan: NewsPlanState?
    @Binding var playing: String?
    let actions: NewsStoryActions
    /// The words on a line of their own instead of beside the icons.
    var stacked = false
    @ViewBuilder let icons: () -> Icons
    @State private var trailer: Trailer?
    @State private var showsAll = false
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if stacked {
                icons()
                if !story.others.isEmpty || plan != nil || (trailer != nil && playing != story.id) { words.padding(.top, 4) }
            } else {
                HStack(spacing: 0) { icons(); Spacer(minLength: 8); words }
            }
            if let trailer, playing == story.id { NewsTrailerPlayer(trailer: trailer) { playing = nil }.padding(.vertical, 8) }
            if showsAll, !story.others.isEmpty { publishers }
        }.buttonStyle(.plain)
            .task(id: story.id) {
                trailer = nil; showsAll = false
                for article in story.articles where trailer == nil && !Task.isCancelled { trailer = await store.news.trailer(for: article) }
            }
    }
    private var words: some View {
        HStack(spacing: 16) {
            if !story.others.isEmpty {
                Button { showsAll.toggle() } label: { word(L("\(story.articles.count) publishers"), showsAll ? "chevron.up" : "chevron.down", trailing: true) }
                    .accessibilityValue(showsAll ? "Shown" : "Hidden").accessibilityIdentifier("news-publishers-\(story.identifier)")
            }
            if trailer != nil, playing != story.id {
                Button { playing = story.id } label: { word(L("Trailer"), "play.fill") }.accessibilityLabel("Play trailer").accessibilityIdentifier("news-play-\(story.identifier)")
            }
            if let plan {
                Button { actions.plan(story) } label: { word(plan.label, plan.isDone ? "checkmark" : "plus") }
                    .disabled(plan.isDone || plan.isBusy).opacity(plan.isBusy ? 0.5 : 1).accessibilityLabel(plan.isDone ? "\(plan.name), \(plan.label)" : "Add \(plan.name) to Planning")
                    .accessibilityIdentifier("news-plan-\(story.identifier)")
            }
        }
    }
    private func word(_ text: String, _ symbol: String, trailing: Bool = false) -> some View {
        HStack(spacing: 5) {
            if !trailing { Image(systemName: symbol).imageScale(.small) }
            Text(text).lineLimit(1).minimumScaleFactor(0.8)
            if trailing { Image(systemName: symbol).imageScale(.small) }
        }.font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accent).frame(minHeight: 44).contentShape(Rectangle())
    }
    /// The same news in every publisher's words.
    private var publishers: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(story.articles) { article in
                Button { actions.open(article) } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(article.source.label).font(.footnote.weight(.semibold)).foregroundStyle(Theme.accent)
                        Text(article.title).font(.subheadline).fixedSize(horizontal: false, vertical: true)
                    }.multilineTextAlignment(.leading).frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).padding(.vertical, 7).contentShape(Rectangle()).accessibilityElement(children: .combine)
                }
            }
        }.padding(.horizontal, 14).padding(.vertical, 5).background(Spotlight.panel, in: RoundedRectangle(cornerRadius: 14, style: .continuous)).padding(.bottom, 14)
    }
}

/// The shows a headline may mean, when it isn't certain which one.
struct NewsPlanningView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    let choice: NewsPlanningChoice
    let added: (String) -> Void
    @State private var found: [Anime]
    @State private var query: String
    @State private var searching = false
    @State private var saving: Int?
    @State private var error: String?
    init(choice: NewsPlanningChoice, added: @escaping (String) -> Void) {
        self.choice = choice; self.added = added
        _found = State(initialValue: choice.found); _query = State(initialValue: choice.name)
    }
    var body: some View {
        AppNavigationStack {
            List {
                if let error { Label(error, systemImage: "exclamationmark.circle").foregroundStyle(.secondary) }
                ForEach(found) { anime in
                    let saved = store.entry(for: anime.id) != nil
                    Button { Task { await add(anime) } } label: {
                        HStack(spacing: 12) {
                            ArtworkImage(url: anime.coverURL, pointSize: 80) { $0.resizable().scaledToFill() } placeholder: { Rectangle().fill(Spotlight.panel) }
                                .frame(width: 48, height: 70).clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous)).accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(anime.displayTitle).font(.headline).lineLimit(3)
                                Text(detail(anime)).font(.subheadline).foregroundStyle(.secondary)
                            }.frame(maxWidth: .infinity, alignment: .leading)
                            if saving == anime.id { ProgressView() } else { Image(systemName: saved ? "checkmark" : "plus").foregroundStyle(saved ? Color.secondary : Theme.accent) }
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain).disabled(saved || saving != nil).accessibilityValue(saved ? "In your library" : "").accessibilityIdentifier("news-planning-\(anime.id)")
                }
                if found.isEmpty, !searching { Text("Nothing found on AniList yet. A show just announced can take a day to appear.").foregroundStyle(.secondary) }
            }.overlay { if searching { ProgressView() } }
                .navigationTitle("Add to Planning").navigationBarTitleDisplayMode(.inline)
                .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search anime")
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
                .task(id: query) {
                    let words = query.trimmingCharacters(in: .whitespaces)
                    guard words != choice.name, words.count >= 2 else { return }
                    do { try await Task.sleep(for: .milliseconds(400)) } catch { return }
                    searching = true; error = nil
                    defer { searching = false }
                    do {
                        let page = try await store.aniList.search(words, includeAdult: store.includeAdult)
                        if !Task.isCancelled { found = (page.media ?? []).filter { store.isVisible($0) } }
                    } catch is CancellationError {} catch { if !Task.isCancelled { self.error = error.localizedDescription } }
                }
        }.presentationDetents([.medium, .large])
    }
    private func detail(_ anime: Anime) -> String {
        let format = anime.format.map { $0 == "TV" || $0 == "OVA" || $0 == "ONA" ? $0 : tr($0.replacingOccurrences(of: "_", with: " ").capitalized) }
        return [format, anime.seasonYear.map(String.init), anime.status == "NOT_YET_RELEASED" ? L("Not out yet") : nil].compactMap { $0 }.joined(separator: " · ")
    }
    private func add(_ anime: Anime) async {
        guard saving == nil else { return }
        saving = anime.id; error = nil
        defer { saving = nil }
        do { try await store.save(anime: anime, progress: 0, status: .planning); added(L("In Planning")); dismiss() }
        catch { self.error = error.localizedDescription }
    }
}
