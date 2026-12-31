import SwiftUI
import AnimeCore

/// An anime in a library list. Every row with the same cover width is the
/// same height; the genres sit in a reserved row along the bottom.
struct LibraryAnimeRow: View {
    @Environment(\.showsListStatus) private var showsStatus
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.libraryMarks) private var marks
    @EnvironmentObject private var dubs: ExploreDubStore
    let entry: LibraryEntry
    let anime: Anime
    var dub: LibraryDubProgress? = nil
    var posterWidth: CGFloat = 128

    private var coverWidth: CGFloat { textSize.isAccessibilitySize ? min(posterWidth, 100) : posterWidth }

    var body: some View {
        SeriesListRow(posterWidth: coverWidth) {
            AnimeLink(id: anime.id) {
                SeriesRowContent(title: anime.displayTitle, posterWidth: coverWidth) {
                    AnimePoster(anime: anime, dub: dub, identifierPrefix: "library", cornerRadius: 0,
                                badgeStyle: marks == .cover ? .compact : .none, showsRating: false)
                        .overlay { SeriesCoverProgress(value: completion) }
                } details: {
                    if showsStatus || marks == .words {
                        HStack(spacing: 8) {
                            if showsStatus { AnimeListStatusBadge(entry: entry, identifier: "library-list-status-\(anime.id)") }
                            if marks == .words { words }
                        }
                    }
                    HStack(spacing: 8) {
                        Text("Watched \(entry.progressValue)/\(anime.episodes.map(String.init) ?? "?")").foregroundStyle(.secondary)
                        rating
                    }.font(.caption.monospacedDigit())
                    LibraryNextEpisodeLabel(entry: entry, anime: anime)
                }
            }.buttonStyle(.plain).accessibilityIdentifier("library-entry-\(anime.id)")
        } footer: {
            AnimeGenres(anime: anime).accessibilityIdentifier("library-genres-\(anime.id)")
        }
        .modifier(LibraryEntryActions(entry: entry, anime: anime))
    }
    /// "Airing" and "Dub", instead of marks on the cover.
    @ViewBuilder private var words: some View {
        if anime.isCurrentlyAiring { LibraryMarkWords.airing(size: 8).font(.caption).accessibilityLabel("Airing").accessibilityIdentifier("library-airing-\(anime.id)") }
        if (dubs.progress(for: anime) ?? dub)?.hasAvailableDub == true {
            LibraryMarkWords.dub.font(.caption).accessibilityLabel("English dub available").accessibilityIdentifier("library-dub-\(anime.id)")
        }
    }
    @ViewBuilder private var rating: some View {
        if let score = anime.averageScore {
            let value = (Double(score) / 10).formatted(.number.precision(.fractionLength(1)))
            LibraryMarkWords.score(value).accessibilityLabel("AniList rating \(value) out of 10").accessibilityIdentifier("library-rating-\(anime.id)")
        }
    }
    private var completion: Double? {
        guard let total = anime.episodes, total > 0 else { return nil }
        return min(1, Double(entry.progressValue) / Double(total))
    }
}

struct LibraryNextEpisodeLabel: View {
    let entry: LibraryEntry
    let anime: Anime
    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            let broadcast = LibraryBroadcastSummary(anime: anime, watched: entry.progressValue, now: context.date)
            let countdown = broadcast.countdown(at: context.date) ?? (anime.isCurrentlyAiring ? L("Next airing TBA") : nil)
            Text(LibraryWatchProgress(anime: anime, entry: entry).label + (countdown.map { " · \($0)" } ?? ""))
                .font(.caption.weight(.semibold)).foregroundStyle(broadcast.state.color)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityValue(broadcast.state == .caughtUp ? "Caught up with original broadcast" : broadcast.state == .behind ? "Behind original broadcast" : "Broadcast count unavailable")
                .accessibilityIdentifier("library-next-episode-\(anime.id)")
        }
    }
}

/// What touching and holding an anime in My Library does. The page has one of
/// these, with the sheets it opens: a set on every title was made again for each
/// one that scrolled in, and every change to the library redrew them all.
@MainActor final class LibraryEntryEditor: ObservableObject {
    struct Request: Identifiable {
        enum Page { case tracking, watching }
        let page: Page
        let anime: Anime
        var id: String { "\(page)-\(anime.id)" }
    }
    @Published var request: Request?
    @Published var error: String?
    fileprivate weak var store: AppStore?

    func updating(_ anime: Anime) -> Bool { store.map { $0.loadingLibrary || $0.savingMedia.contains(anime.id) } ?? true }
    func canMarkNext(_ entry: LibraryEntry, _ anime: Anime) -> Bool {
        !updating(anime) && store?.savedAt != nil && !(anime.episodes.map { $0 > 0 && entry.progressValue >= $0 } ?? false)
    }
    func watch(_ anime: Anime) { request = Request(page: .watching, anime: anime) }
    func edit(_ anime: Anime) { if !updating(anime) { request = Request(page: .tracking, anime: anime) } }
    func markNext(_ entry: LibraryEntry, _ anime: Anime) {
        guard let store, canMarkNext(entry, anime) else { return }
        Task { do { try await store.markNextWatched(anime: anime) } catch { self.error = error.localizedDescription } }
    }
    func move(_ entry: LibraryEntry, _ anime: Anime, to status: LibraryStatus) {
        guard let store else { return }
        Task { do { try await store.save(anime: anime, progress: entry.progressValue, status: status) } catch { self.error = error.localizedDescription } }
    }
}

private struct LibraryEntryEditorKey: EnvironmentKey { static let defaultValue: LibraryEntryEditor? = nil }
extension EnvironmentValues {
    /// Not watched: a title only hands its own action over.
    var libraryEntryEditor: LibraryEntryEditor? { get { self[LibraryEntryEditorKey.self] } set { self[LibraryEntryEditorKey.self] = newValue } }
}

/// On every page that shows titles with `LibraryEntryActions`.
struct LibraryEntryPage: ViewModifier {
    @EnvironmentObject private var store: AppStore
    @StateObject private var editor = LibraryEntryEditor()
    func body(content: Content) -> some View {
        content.environment(\.libraryEntryEditor, editor)
            .onAppear { editor.store = store }
            .sheet(item: $editor.request) { request in
                switch request.page {
                case .tracking: TrackingEditorView(anime: request.anime, entry: store.entry(for: request.anime.id))
                case .watching: WatchAnimeView(anime: request.anime)
                }
            }
            .alert("Couldn’t update your library", isPresented: Binding(get: { editor.error != nil }, set: { if !$0 { editor.error = nil } })) {
                Button("OK") { editor.error = nil }
            } message: { Text(editor.error ?? "") }
    }
}

/// Keep artwork unobstructed. The same actions remain available on a long press
/// and through named VoiceOver actions; opening a card never changes progress.
struct LibraryEntryActions: ViewModifier {
    @Environment(\.libraryEntryEditor) private var editor
    let entry: LibraryEntry
    let anime: Anime
    func body(content: Content) -> some View {
        content.contextMenu { if let editor { LibraryEntryMenu(editor: editor, entry: entry, anime: anime) } }
            .accessibilityHint("Touch and hold for playback and tracking actions")
            .accessibilityAction(named: Text("Edit tracking")) { editor?.edit(anime) }
            .accessibilityAction(named: Text("Mark next episode watched")) { editor?.markNext(entry, anime) }
    }
}

/// Watches the library itself, so it is right when it opens.
private struct LibraryEntryMenu: View {
    @EnvironmentObject private var store: AppStore
    let editor: LibraryEntryEditor
    let entry: LibraryEntry
    let anime: Anime
    var body: some View {
        let episode = PlaybackEpisodeSelection.initial(anime: anime, entry: entry, resumeEpisode: nil)
        Button("Watch episode \(episode)", systemImage: "play.fill") { editor.watch(anime) }
            .disabled(anime.status == "NOT_YET_RELEASED")
            .accessibilityLabel("Watch episode \(episode) of \(anime.displayTitle) in your video player")
            .accessibilityIdentifier("library-watch-\(anime.id)")
        Button("Mark next episode watched", systemImage: "plus") { editor.markNext(entry, anime) }
            .disabled(!editor.canMarkNext(entry, anime))
            .accessibilityLabel("Mark next episode of \(anime.displayTitle) watched").accessibilityIdentifier("library-next-\(anime.id)")
        Button("Edit tracking, rating and notes", systemImage: "pencil") { editor.edit(anime) }.disabled(editor.updating(anime))
            .accessibilityIdentifier("library-edit-\(anime.id)")
        Menu("Move to list") {
            ForEach(LibraryStatus.allCases) { status in Button(status.label) { editor.move(entry, anime, to: status) } }
        }.disabled(editor.updating(anime))
    }
}

struct LibraryGuestView: View {
    @EnvironmentObject private var store: AppStore
    @Binding var showSettings: Bool
    var body: some View {
        VStack(spacing: 18) {
            Image(systemName: "books.vertical").font(.system(size: 46))
            Text("Your anime, together").font(.title2.bold())
            Text("Connect AniList to see your lists and update episode progress.").multilineTextAlignment(.center).foregroundStyle(.secondary)
            Button {
                if AppConfiguration.clientID == nil { showSettings = true } else { Task { await store.connect() } }
            } label: {
                if store.connecting { ProgressView() } else { Text("Connect AniList").frame(maxWidth: .infinity) }
            }.buttonStyle(.borderedProminent).controlSize(.large).disabled(store.connecting).tint(Theme.accent).foregroundStyle(Theme.background)
            if let error = store.accountError { NoticeView(message: error) }
            Text("Browsing and news work without an account.").font(.caption).foregroundStyle(.secondary)
        }.padding(28).frame(maxWidth: 480).frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

