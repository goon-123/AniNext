import SwiftUI
import AnimeCore
import WebKit

/// One conversation: what it is about, its comments and a reply of your own.
struct CommunityThreadReader: View {
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var shelf = CommunityShelf.shared
    @StateObject private var talk = CommunityTalk()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let thread: CommunityThread
    var anime: Anime? = nil
    var localEpisode: Int? = nil
    @State private var spoilersAllowed = false
    @State private var sort = CommunityCommentSort.top
    @State private var comments: [CommunityComment] = []
    @State private var opening: String?
    @State private var replyCount: Int?
    @State private var isLocked = false
    @State private var loading = false
    @State private var loaded = false
    @State private var error: String?
    @State private var page = 1
    @State private var hasMore = false
    @State private var attempt = UUID()
    private var episode: Int? { localEpisode ?? thread.episode }
    private var unwatched: Bool {
        guard thread.mentionsEpisode || localEpisode != nil else { return false }
        guard let episode else { return true }
        let ids = anime.map { [$0.id] } ?? thread.media.filter { $0.type == "ANIME" }.map(\.id)
        return ids.isEmpty || ids.contains { (store.entry(for: $0)?.progressValue ?? 0) < episode }
    }
    private var spoilerGate: Bool { unwatched && !spoilersAllowed }
    private var canLoad: Bool { !spoilerGate }
    /// Own replies stand first until the page is read again.
    private var listed: [CommunityComment] { talk.replies(to: nil, besides: comments) + comments }
    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 18) {
                header
                if spoilerGate { gate } else {
                    if let opening, !opening.isEmpty, CommunityText.preview(opening) != "[No text]" { CommunityTextView(opening).id("body-" + thread.id + opening) }
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(CommunityCommentSort.allCases) { choice in
                                Button { sort = choice } label: { SpotlightChip(title: choice.title, selected: sort == choice) }.buttonStyle(.plain)
                                    .accessibilityAddTraits(sort == choice ? .isSelected : []).accessibilityIdentifier("community-sort-\(choice.rawValue)")
                            }
                        }
                    }.contentMargins(.horizontal, 20, for: .scrollContent).padding(.horizontal, -20)
                    if let error { NoticeView(message: error) { Task { await load(reset: comments.isEmpty, refresh: true) } } }
                    ForEach(listed) { comment in
                        CommunityCommentBranch(comment: comment, canReply: !isLocked).id("\(thread.id)-\(comment.id)")
                    }
                    if loading { ProgressView("Loading comments…").frame(maxWidth: .infinity).padding() }
                    else if listed.isEmpty && loaded { Text(isLocked ? "Nobody can reply to this conversation any more." : "No replies yet. Yours can be the first.").font(.subheadline).foregroundStyle(.secondary).padding(.vertical, 10) }
                    AutomaticPageFooter(cursor: page, ready: canLoad && hasMore && !loading && error == nil) {
                        await load(reset: false)
                    }.id("\(thread.id)-\(sort.rawValue)")
                    CommunityWebButton(title: "Open on \(thread.source.title)", url: thread.url)
                }
            }.padding(.horizontal, 20).padding(.top, 12).padding(.bottom, 28).frame(maxWidth: 860, alignment: .leading).frame(maxWidth: .infinity)
        }.background(Theme.background).scrollDismissesKeyboard(.interactively)
            // Before the reply bar joins it, so the bar's field and buttons keep their own names.
            .accessibilityIdentifier("community-native-reader")
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if !spoilerGate && !isLocked && loaded { CommunityReplyBar(talk: talk, threadID: thread.threadID) { shelf.markSeen(thread, replies: (replyCount ?? thread.commentCount ?? 0) + talk.sentCount) } }
            }
            .environmentObject(talk)
            .navigationTitle("Conversation").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    let saved = shelf.reading.isSaved(thread)
                    Button { shelf.toggleSaved(thread) } label: { Image(systemName: saved ? "bookmark.fill" : "bookmark") }
                        .accessibilityLabel(saved ? "Remove from Saved" : "Save this conversation").accessibilityIdentifier("community-save")
                    ShareLink(item: thread.url) { Image(systemName: "square.and.arrow.up") }.accessibilityLabel("Share this conversation")
                }
            }
            .companionDockHidden()
            .communityConnect(isPresented: $talk.connecting)
            .alert("That didn\u{2019}t work", isPresented: Binding(get: { talk.problem != nil }, set: { if !$0 { talk.problem = nil } })) {
                Button("OK", role: .cancel) {}
            } message: { Text(talk.problem ?? "") }
            .onAppear { shelf.reload() }
            .task(id: "\(thread.id)-\(sort.rawValue)-\(canLoad)-\(store.canTalk)") {
                if canLoad { await load(reset: true) }
                else { attempt = UUID(); comments = []; opening = nil; loading = false; loaded = false }
            }
            .refreshable { if canLoad { await load(reset: true, refresh: true) } }
            .onChange(of: store.viewer?.id) { _, _ in spoilersAllowed = false; talk.forget() }
    }
    private var header: some View {
        HStack(alignment: .center, spacing: 16) {
            CommunityCover(thread: thread, anime: anime, width: 84)
            VStack(alignment: .leading, spacing: 5) {
                if let name = anime?.displayTitle ?? thread.seriesName { Text(name).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accent).lineLimit(2) }
                Text(title).font(.title3.weight(.bold)).fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
                Text(facts).font(.subheadline).foregroundStyle(.secondary)
                if !spoilerGate, loaded, let likes = talk.likes(.thread(thread.threadID)) {
                    CommunityLikeButton(target: .thread(thread.threadID), likes: likes, name: "this conversation").padding(.leading, -10)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
    }
    private var title: String {
        if let episode { return "Episode \(episode) discussion" }
        return thread.mentionsEpisode ? (spoilerGate ? "Episode discussion" : thread.title) : thread.title
    }
    private var facts: String {
        let count = replyCount.map { $0 + talk.sentCount } ?? thread.commentCount
        return [count.map { "\($0.formatted()) repl\($0 == 1 ? "y" : "ies")" }, thread.activityAt.map { "last " + min($0, .now).formatted(.relative(presentation: .named)) }]
            .compactMap { $0 }.joined(separator: ", ")
    }
    private var gate: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("You haven\u{2019}t watched this yet", systemImage: "lock.fill").font(.headline)
            Text("This conversation opens by itself once the episode is marked as watched. Until then its title, comments and pictures stay hidden.").font(.subheadline).foregroundStyle(.secondary)
            Button("Read anyway") { spoilersAllowed = true }.buttonStyle(.bordered).accessibilityIdentifier("community-reveal-unwatched")
        }.padding(18).frame(maxWidth: .infinity, alignment: .leading).background(Spotlight.panel, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }
    @MainActor private func load(reset: Bool, refresh: Bool = false) async {
        guard canLoad, reset || !loading else { return }
        let current = UUID(); attempt = current
        let requestedPage = reset ? 1 : page + 1
        if reset { hasMore = false; page = 1 }
        loading = true; error = nil
        defer { if attempt == current { loading = false } }
        do {
            let result: CommunityCommentPage
            switch thread.source {
            case .aniList: result = try await store.communityComments(threadID: thread.threadID, page: requestedPage, sort: sort, refresh: refresh)
            case .myAnimeList, .reddit: throw ServiceError.message("This Community source is no longer available. Choose AniList.")
            }
            try Task.checkCancellation(); guard attempt == current, canLoad else { return }
            if let number = thread.episode, CommunityEpisodeTitle.parse(result.title)?.episode != number {
                throw ServiceError.message("The discussion’s episode title changed. Return to the discussion list and refresh before reading.")
            }
            if let anime, localEpisode != nil, thread.source == .aniList,
               Set((result.media ?? []).filter { $0.type == "ANIME" }.map(\.id)) != [anime.id] {
                throw ServiceError.message("This discussion no longer has an unambiguous match to this season. Return to the series and choose another thread.")
            }
            if !store.includeAdult && (result.media ?? []).contains(where: { $0.isAdult == true }) {
                throw ServiceError.message("This discussion is hidden by your content preferences.")
            }
            var ids = Set(reset ? [] : comments.map(\.id))
            let incoming = result.comments.filter { ids.insert($0.id).inserted }
            if !reset && incoming.isEmpty && result.hasNextPage {
                throw ServiceError.message("This page repeated the same comments. Try again.")
            }
            comments = reset ? incoming : comments + incoming
            opening = result.body; page = requestedPage; hasMore = result.hasNextPage; isLocked = result.isLocked; loaded = true
            if reset {
                talk.start(thread: thread.threadID, likes: result.likes, read: result.comments)
                replyCount = result.replyCount
                shelf.markSeen(thread, replies: result.replyCount)
            }
        } catch is CancellationError {} catch { if attempt == current { self.error = error.localizedDescription } }
    }
}

/// Likes and replies made here, shown at once and settled when AniList answers.
@MainActor final class CommunityTalk: ObservableObject {
    @Published private var changed: [CommunityLikeTarget: CommunityLikes] = [:]
    @Published private var busy = Set<CommunityLikeTarget>()
    /// Replies sent from here, by the comment they answer; zero is the conversation itself.
    @Published private var sent: [Int: [CommunityComment]] = [:]
    @Published var answering: CommunityComment?
    /// Counts up to move the keyboard to the reply field.
    @Published var focus = 0
    @Published var connecting = false
    @Published var problem: String?
    private var read = Set<Int>()
    var sentCount: Int { sent.values.reduce(0) { $0 + $1.filter { !read.contains($0.id) }.count } }

    func start(thread: Int, likes: CommunityLikes?, read comments: [CommunityComment]) {
        func ids(_ comments: [CommunityComment]) -> [Int] { comments.flatMap { [$0.id] + ids($0.replies) } }
        read = Set(ids(comments)); changed = [:]
        if let likes { changed[.thread(thread)] = likes }
    }
    func forget() { changed = [:]; sent = [:]; answering = nil }
    func likes(_ target: CommunityLikeTarget) -> CommunityLikes? { changed[target] }
    func likes(_ comment: CommunityComment) -> CommunityLikes { changed[.comment(comment.id)] ?? CommunityLikes(count: comment.score ?? 0, isLiked: comment.isLiked) }
    func replies(to comment: Int?, besides known: [CommunityComment]) -> [CommunityComment] {
        guard let own = sent[comment ?? 0] else { return [] }
        let known = Set(known.map(\.id))
        return own.filter { !known.contains($0.id) }
    }
    func toggle(_ target: CommunityLikeTarget, now: CommunityLikes, store: AppStore) async {
        guard store.canTalk else { connecting = true; return }
        guard busy.insert(target).inserted else { return }
        defer { busy.remove(target) }
        changed[target] = CommunityLikes(count: max(0, now.count + (now.isLiked ? -1 : 1)), isLiked: !now.isLiked)
        do { changed[target] = try await store.toggleLike(target) }
        catch { changed[target] = now; problem = error.localizedDescription }
    }
    func answer(_ comment: CommunityComment, store: AppStore) {
        guard store.canTalk else { connecting = true; return }
        answering = comment; focus += 1
    }
    func send(_ text: String, thread: Int, store: AppStore) async -> Bool {
        let parent = answering?.id
        do {
            let comment = try await store.reply(threadID: thread, to: parent, text: text)
            sent[parent ?? 0, default: []].insert(comment, at: 0); answering = nil
            return true
        } catch { problem = error.localizedDescription; return false }
    }
}

private struct CommunityLikeButton: View {
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var talk: CommunityTalk
    let target: CommunityLikeTarget
    let likes: CommunityLikes
    let name: String
    var body: some View {
        Button { Task { await talk.toggle(target, now: likes, store: store) } } label: {
            HStack(spacing: 5) {
                Image(systemName: likes.isLiked ? "heart.fill" : "heart").contentTransition(.symbolEffect(.replace))
                Text(likes.count.formatted()).monospacedDigit()
            }.font(.subheadline.weight(.medium)).foregroundStyle(likes.isLiked ? Theme.accent : Color.secondary)
                .padding(.horizontal, 10).frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
        }.buttonStyle(.plain).sensoryFeedback(.selection, trigger: likes.isLiked)
            .accessibilityLabel(likes.isLiked ? "Take back your like of \(name)" : "Like \(name)").accessibilityValue("\(likes.count) like\(likes.count == 1 ? "" : "s")")
            .accessibilityIdentifier("community-like-\(target.id)")
    }
}

/// Where a reply is written, below the comments.
private struct CommunityReplyBar: View {
    @EnvironmentObject private var store: AppStore
    @ObservedObject var talk: CommunityTalk
    let threadID: Int
    let sent: () -> Void
    @State private var draft = ""
    @State private var sending = false
    @FocusState private var typing: Bool
    private var empty: Bool { draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let comment = talk.answering {
                HStack {
                    Text("Reply to \(comment.author)").font(.footnote.weight(.semibold)).foregroundStyle(Theme.accent).lineLimit(1)
                    Spacer(minLength: 0)
                    Button { talk.answering = nil } label: { Image(systemName: "xmark").font(.footnote.weight(.bold)).foregroundStyle(.secondary).frame(width: 44, height: 30).contentShape(Rectangle()) }
                        .buttonStyle(.plain).accessibilityLabel("Reply to the conversation instead")
                }.padding(.leading, 14)
            }
            if store.canTalk {
                HStack(alignment: .bottom, spacing: 8) {
                    TextField(talk.answering.map { "Reply to \($0.author)" } ?? "Add your reply", text: $draft, axis: .vertical).lineLimit(1...6)
                        .focused($typing).padding(.horizontal, 16).padding(.vertical, 11).frame(minHeight: 46)
                        .background(Spotlight.panel, in: RoundedRectangle(cornerRadius: 23, style: .continuous)).accessibilityIdentifier("community-reply-field")
                    Button { Task { await send() } } label: {
                        Group { if sending { ProgressView().tint(Theme.onAccent) } else { Image(systemName: "arrow.up").font(.body.weight(.bold)) } }
                            .foregroundStyle(Theme.onAccent).frame(width: 46, height: 46).background(Theme.accent.opacity(empty ? 0.4 : 1), in: Circle()).contentShape(Circle())
                    }.buttonStyle(.plain).disabled(empty || sending).accessibilityLabel("Send reply").accessibilityIdentifier("community-reply-send")
                }
            } else {
                Button { talk.connecting = true } label: { SpotlightChip(title: "Connect AniList to like and reply", symbol: "person.crop.circle.badge.plus") }
                    .buttonStyle(.plain).frame(maxWidth: .infinity).accessibilityIdentifier("community-reply-connect")
            }
        }.padding(.horizontal, 16).padding(.vertical, 9).frame(maxWidth: 860).frame(maxWidth: .infinity).background(.bar)
            .onChange(of: talk.focus) { _, _ in typing = true }
    }
    private func send() async {
        guard !empty, !sending else { return }
        sending = true
        defer { sending = false }
        if await talk.send(draft, thread: threadID, store: store) { draft = ""; typing = false; sent() }
    }
}

struct CommunityThreadMetadata: View {
    @Environment(\.homeVisuals) private var visuals
    let thread: CommunityThread
    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) { source; count; time }
            VStack(alignment: .leading, spacing: 4) { source; HStack(spacing: 8) { count; time } }
        }.font(visuals.enlarged ? .caption : .caption2).foregroundStyle(.secondary)
    }
    private var source: some View { Text(thread.source.title).fontWeight(.semibold).foregroundStyle(Theme.accent) }
    @ViewBuilder private var count: some View { if let count = thread.commentCount { Label(count.formatted(), systemImage: "bubble.right").accessibilityLabel("\(count) comments") } }
    @ViewBuilder private var time: some View { if let date = thread.activityAt { Text(date, style: .relative) } }
}

struct CommunityCommentBranch: View {
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var talk: CommunityTalk
    let comment: CommunityComment
    var depth = 0
    var canReply = true
    @State private var chosen: Bool?
    var body: some View {
        let replies = talk.replies(to: comment.id, besides: comment.replies) + comment.replies
        // A few answers are part of the comment; a long exchange opens when asked.
        let expanded = chosen ?? (depth < 2 && replies.count <= 3)
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(comment.author).font(.subheadline.weight(.semibold)).lineLimit(1)
                if let date = comment.createdAt { Text(min(date, .now).formatted(.relative(presentation: .named))).font(.footnote).foregroundStyle(.secondary).lineLimit(1) }
                Spacer(minLength: 0)
            }
            CommunityTextView(comment.body).id(comment.body)
            HStack(spacing: 6) {
                CommunityLikeButton(target: .comment(comment.id), likes: talk.likes(comment), name: "\(comment.author)\u{2019}s comment")
                if canReply {
                    Button { talk.answer(comment, store: store) } label: {
                        Text("Reply").font(.subheadline.weight(.medium)).foregroundStyle(.secondary).padding(.horizontal, 10).frame(minHeight: 44).contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityLabel("Reply to \(comment.author)").accessibilityIdentifier("community-reply-\(comment.id)")
                }
            }.padding(.leading, -10)
            if !replies.isEmpty {
                if !expanded || replies.count > 3 || depth >= 2 {
                    Button { chosen = !expanded } label: {
                        Label(expanded ? "Hide replies" : "\(replies.count) repl\(replies.count == 1 ? "y" : "ies")", systemImage: expanded ? "chevron.up" : "arrow.turn.down.right")
                            .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accent).frame(minHeight: 44, alignment: .leading).contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityIdentifier("community-replies-\(comment.id)")
                }
                if expanded {
                    VStack(alignment: .leading, spacing: 14) {
                        ForEach(replies) { reply in
                            AnyView(CommunityCommentBranch(comment: reply, depth: depth + 1, canReply: canReply))
                        }
                    }.padding(.leading, depth < 3 ? 16 : 0)
                        .overlay(alignment: .leading) { if depth < 3 { Rectangle().fill(Theme.accent.opacity(0.25)).frame(width: 2) } }
                }
            }
            if depth == 0 { HomeLine().padding(.top, 4) }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct CommunityTextView: View {
    private let pieces: [CommunityTextSegment]
    @State private var revealed = Set<Int>()
    init(_ value: String) { pieces = CommunityText.segments(value) }
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(pieces.enumerated()), id: \.offset) { index, piece in
                switch piece {
                case .text(let text):
                    Text((try? AttributedString(markdown: text)) ?? AttributedString(text))
                        .font(.body).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                case .image(let url, let alt): CommunityInlineImage(url: url, alt: alt)
                case .spoiler(let text):
                    if revealed.contains(index) {
                        VStack(alignment: .leading, spacing: 4) {
                            AnyView(CommunityTextView(text))
                            Button("Hide spoiler") { revealed.remove(index) }.font(.caption)
                        }.padding(10).background(Theme.accent.opacity(0.09), in: RoundedRectangle(cornerRadius: 8))
                    } else {
                        Button { revealed.insert(index) } label: {
                            Label("Marked as a spoiler. Tap to read", systemImage: "eye.slash").font(.subheadline.weight(.medium)).padding(.horizontal, 14).padding(.vertical, 10)
                                .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading).foregroundStyle(.secondary)
                                .background(Spotlight.panel, in: RoundedRectangle(cornerRadius: 12, style: .continuous)).contentShape(Rectangle())
                        }.buttonStyle(.plain).accessibilityIdentifier("community-spoiler-\(index)")
                    }
                }
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct CommunityThreadArtwork: View {
    @Environment(\.homeVisuals) private var visuals
    let url: URL?
    var body: some View {
        Group {
            if let url, url.pathExtension.lowercased() == "svg" {
                CommunitySVGImage(url: url)
            } else {
                ArtworkImage(url: url, pointSize: visuals.value(64, 128)) { $0.resizable().scaledToFill() } placeholder: {
                    ZStack {
                        LinearGradient(colors: [Theme.accent.opacity(0.25), Theme.secondarySurface], startPoint: .topLeading, endPoint: .bottomTrailing)
                        Image(systemName: "bubble.left.and.bubble.right").font(visuals.enlarged ? .largeTitle : .body).foregroundStyle(Theme.accent)
                    }
                }
            }
        }.frame(width: visuals.communityCover, height: visuals.value(78, 122)).clipShape(RoundedRectangle(cornerRadius: 9)).accessibilityHidden(true)
    }
}

struct CommunityInlineImage: View {
    let url: URL
    let alt: String
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if url.pathExtension.lowercased() == "svg" {
                CommunitySVGImage(url: url).frame(height: 180).accessibilityLabel(alt)
            } else {
                ArtworkPhaseView(url: url, pointSize: 860) { phase in
                    if let image = phase.image {
                        image.resizable().scaledToFit().frame(maxWidth: .infinity, maxHeight: 420).accessibilityLabel(alt)
                    } else if phase.error != nil {
                        Label("Image unavailable", systemImage: "photo").font(.caption).foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, minHeight: 70)
                    } else {
                        ProgressView("Loading image…").font(.caption).frame(maxWidth: .infinity, minHeight: 70)
                    }
                }
            }
            CommunityWebButton(title: "Open image", url: url)
        }.clipShape(RoundedRectangle(cornerRadius: 10))
    }
}

/// SVGs are image-only documents, isolated from account cookies and with scripts disabled.
private struct CommunitySVGImage: UIViewRepresentable {
    let url: URL
    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.isOpaque = false; view.backgroundColor = .clear
        view.scrollView.isScrollEnabled = false; view.scrollView.backgroundColor = .clear
        return view
    }
    func updateUIView(_ view: WKWebView, context: Context) {
        guard view.accessibilityIdentifier != url.absoluteString else { return }
        view.accessibilityIdentifier = url.absoluteString
        let escaped = url.absoluteString.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "\"", with: "&quot;").replacingOccurrences(of: "<", with: "&lt;")
        view.loadHTMLString("""
        <html><head><meta name="viewport" content="width=device-width, initial-scale=1"><meta http-equiv="Content-Security-Policy" content="default-src 'none'; img-src https:; style-src 'unsafe-inline'; base-uri 'none'; form-action 'none'"><style>html,body{margin:0;height:100%;background:transparent}img{width:100%;height:100%;object-fit:contain}</style></head><body><img src="\(escaped)"></body></html>
        """, baseURL: nil)
    }
}

struct CommunityWebButton: View {
    @Environment(\.homeVisuals) private var visuals
    let title: String
    let url: URL
    @State private var showing = false
    var body: some View {
        Button { showing = true } label: { Label(title, systemImage: "safari").font(visuals.actionTextFont).frame(minHeight: 44) }
            .sheet(isPresented: $showing) { ArticleBrowser(url: url).ignoresSafeArea() }
    }
}

struct CommunitySourcePicker: View {
    @AppStorage(CommunityDestination.storageKey) private var saved = CommunityDestination.aniList.rawValue
    var body: some View {
        Label("AniList", systemImage: "text.bubble").font(.caption).foregroundStyle(.secondary)
            .onAppear { if saved != CommunityDestination.aniList.rawValue { saved = CommunityDestination.aniList.rawValue } }
    }
}

struct CommunitySourcesView: View {
    var body: some View {
        Form {
            Section("Community source") { CommunitySourcePicker() }
            Section("AniList") {
                Text("Read, like, reply and start conversations about this season and your shows. My Shows, likes and replies use your connected AniList account.")
            }
        }.navigationTitle("Community sources").navigationBarTitleDisplayMode(.inline)
    }
}
