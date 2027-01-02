import SwiftUI
import AnimeCore

/// An anime a story is about: its page with a tap, and into Planning with the plus.
struct NewsSeriesCard: View {
    @EnvironmentObject private var store: AppStore
    let anime: Anime
    let paper: NewsPaper
    /// Lower, where several stand in one story.
    let small: Bool
    @State private var saving = false
    @State private var problem: String?
    init(anime: Anime, paper: NewsPaper, small: Bool = false) { self.anime = anime; self.paper = paper; self.small = small }
    var body: some View {
        let entry = store.entry(for: anime.id)
        return NavigationLink(value: AnimeRoute(id: anime.id, preview: anime)) {
            HStack(spacing: 14) {
                ArtworkImage(url: anime.coverURL, pointSize: 90) { $0.resizable().scaledToFill() } placeholder: { Rectangle().fill(Spotlight.panel) }
                    .frame(width: small ? 40 : 54, height: small ? 58 : 80).clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous)).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(anime.displayTitle).font(small ? .subheadline.weight(.semibold) : .headline).lineLimit(2).multilineTextAlignment(.leading)
                    Text(detail).font(small ? .footnote : .subheadline).foregroundStyle(.secondary).lineLimit(1)
                    Text(problem ?? state(entry)).font(small ? .footnote : .subheadline).foregroundStyle(paper.accent).lineLimit(2).multilineTextAlignment(.leading)
                }.frame(maxWidth: .infinity, alignment: .leading)
                if entry == nil { Color.clear.frame(width: 44, height: 44) }
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.secondary).accessibilityHidden(true)
            }.padding(small ? 10 : 12).background(Spotlight.panel, in: RoundedRectangle(cornerRadius: 18, style: .continuous)).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityIdentifier(small ? "news-listed-series" : "news-reader-series")
            .overlay(alignment: .trailing) {
                if entry == nil {
                    Button { Task { await add() } } label: {
                        Group { if saving { ProgressView().tint(paper.onAccent) } else { Image(systemName: "plus").font(.headline).foregroundStyle(paper.onAccent) } }
                            .frame(width: 44, height: 44).background(paper.accent, in: Circle())
                    }.buttonStyle(.plain).disabled(saving).padding(.trailing, 36)
                        .accessibilityLabel("Add to Planning").accessibilityIdentifier(small ? "news-listed-series-add" : "news-reader-series-add")
                }
            }
    }
    private func state(_ entry: LibraryEntry?) -> String {
        guard let entry else { return L("Not in your library") }
        return [L("In your library"), entry.status?.label].compactMap { $0 }.joined(separator: " · ")
    }
    private var detail: String {
        let format = anime.format.map { ["TV", "OVA", "ONA"].contains($0) ? $0 : tr($0.replacingOccurrences(of: "_", with: " ").capitalized) }
        let episodes = anime.episodes.flatMap { $0 > 0 ? L($0, "1 episode", "\($0.formatted()) episodes") : nil }
        return [format, episodes, anime.seasonYear.map(String.init)].compactMap { $0 }.joined(separator: " · ")
    }
    private func add() async {
        guard !saving else { return }
        saving = true; problem = nil
        defer { saving = false }
        do { try await store.save(anime: anime, progress: 0, status: .planning) } catch { problem = error.localizedDescription }
    }
}

/// Keeps a card's place while its anime is looked up.
struct NewsSeriesPlace: View {
    let height: CGFloat
    var body: some View {
        RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Spotlight.panel).frame(height: height).overlay { ProgressView() }
    }
}

/// Words picked in a story.
struct NewsAnimeWords: Identifiable {
    let id = UUID()
    let text: String
}

/// Anime with the words picked in a story. The words can be changed, a result
/// opens its page, and its plus puts it into the library.
struct NewsAnimeSearch: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    var look = NewsTextLook()
    let words: String
    @State private var query = ""
    @State private var started = false
    @State private var results: [Anime]?
    @State private var problem: String?
    @State private var attempt = 0
    init(words: String) { self.words = words }
    var body: some View {
        AppNavigationStack {
            ScrollView {
                LazyVStack(spacing: 10) {
                    if let problem { NoticeView(message: problem) { attempt += 1 } }
                    else if let results, results.isEmpty {
                        ContentUnavailableView("No anime with that name", systemImage: "magnifyingglass", description: Text("Change the words above, or try fewer of them."))
                    } else if let results { ForEach(results) { NewsSeriesCard(anime: $0, paper: look.paper, small: true) } }
                    else { ProgressView().padding(40) }
                }.padding(.horizontal, 18).padding(.vertical, 12).frame(maxWidth: 760).frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.immediately)
            .newsPaper(look.paper)
            .navigationTitle("Find anime").navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search anime")
            .autocorrectionDisabled()
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() }.accessibilityIdentifier("news-find-close") } }
            .task(id: Request(query: query, attempt: attempt)) { await search() }
        }
        .tint(look.paper.accent)
        .onAppear { if !started { started = true; query = NewsSeries.searches(for: words).first ?? "" } }
    }
    private struct Request: Equatable { let query: String, attempt: Int }
    private func search() async {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { if started { results = []; problem = nil }; return }
        let picked = NewsSeries.searches(for: words)
        let first = text == picked.first
        do {
            if !first { try await Task.sleep(for: .milliseconds(450)) }
            problem = nil
            var found: [Anime] = []
            // Picked words can be more than the name: then with less of them.
            for name in first ? picked : [text] {
                found = (try await store.aniList.search(name, includeAdult: store.includeAdult).media ?? []).filter { store.isVisible($0) }
                if !found.isEmpty { break }
            }
            try Task.checkCancellation()
            results = found
        } catch is CancellationError {} catch { if !Task.isCancelled { problem = error.localizedDescription } }
    }
}
