import SwiftUI
import AnimeCore

struct MangaBakaAnimeRoute: Hashable { let id: Int }
struct MangaBakaAnimeSearchRoute: Hashable { let title: String }

/// Resolve the written work's exact AniList identity; never guess an anime ID
/// from a MangaBaka ID or turn a title search into an automatic selection.
struct MangaBakaAnimeSection: View {
    @EnvironmentObject private var store: AppStore
    let series: MangaBakaSeries
    var refreshToken = 0
    /// One card with the anime and the chapters it covers.
    var tidy = false
    @State private var matches: [RelatedAnime]?
    @State private var error: String?
    @State private var retry = 0
    @State private var generation = UUID()
    @State private var loadedKey: String?
    private var loadKey: String { "\(series.id)-\(series.anilistID ?? 0)-\(store.includeAdult)-\(refreshToken)-\(retry)" }
    private var visible: [RelatedAnime] {
        (matches ?? []).filter { store.includeAdult || $0.isAdult == false }
    }

    var body: some View {
        Group { if tidy { card } else { classic } }
            .task(id: loadKey) {
                // Runs again on every return to this page: keep what it already shows.
                if matches == nil || loadedKey != loadKey { await load() }
            }
    }
    private var searchLink: some View {
        NavigationLink(value: MangaBakaAnimeSearchRoute(title: series.displayTitle)) { SpotlightLink(title: "Search anime") }
            .buttonStyle(.plain).accessibilityIdentifier("mangabaka-search-anime")
    }
    private var card: some View {
        let coverage = series.animeAdaptation
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Anime").font(.title3.bold()).accessibilityAddTraits(.isHeader)
                Spacer()
                searchLink
            }
            VStack(alignment: .leading, spacing: 0) {
                ForEach(visible) { anime in
                    if anime.id != visible.first?.id { HomeLine() }
                    NavigationLink(value: MangaBakaAnimeRoute(id: anime.id)) {
                        HStack(spacing: 13) {
                            AnimeCover(anime: Anime(related: anime), width: 50, cornerRadius: 9, identifierPrefix: "adaptation")
                            VStack(alignment: .leading, spacing: 3) {
                                if visible.count == 1 { Text("There is an anime").font(.footnote.weight(.semibold)).foregroundStyle(LinkStyle.tint) }
                                Text(anime.displayTitle).font(.headline).lineLimit(2).multilineTextAlignment(.leading)
                            }.frame(maxWidth: .infinity, alignment: .leading)
                            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary).accessibilityHidden(true)
                        }.padding(.vertical, 12).contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityIdentifier("mangabaka-open-anime-\(anime.id)")
                }
                if matches == nil && error == nil { ProgressView("Finding its anime…").frame(maxWidth: .infinity, minHeight: 60) }
                if matches != nil && visible.isEmpty && error == nil {
                    Text(coverage?.exists == true ? "There is an anime, but it isn't linked here. Search for it by name." : "No anime is linked to this series.")
                        .font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true).padding(.vertical, 16)
                }
                if let coverage, coverage.hasCoverage {
                    VStack(alignment: .leading, spacing: 0) {
                        if let start = coverage.start { HomeLine(); MangaBakaFactRow(label: "Starts at", value: start) }
                        if let end = coverage.end { HomeLine(); MangaBakaFactRow(label: "Ends at", value: end) }
                    }.accessibilityElement(children: .contain).accessibilityIdentifier("mangabaka-anime-coverage")
                }
            }.padding(.horizontal, 16).frame(maxWidth: .infinity, alignment: .leading)
                .background(Theme.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            if let error { NoticeView(message: error) { retry += 1 } }
        }.accessibilityElement(children: .contain).accessibilityIdentifier("mangabaka-anime-adaptations")
    }
    private var classic: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Related anime", systemImage: "play.rectangle").font(.title2.bold())
            ForEach(visible) { anime in
                NavigationLink(value: MangaBakaAnimeRoute(id: anime.id)) {
                    HStack(spacing: 14) {
                        AnimeCover(anime: Anime(related: anime), width: 56, cornerRadius: 8, identifierPrefix: "adaptation")
                        VStack(alignment: .leading, spacing: 5) {
                            Text(anime.displayTitle).font(.headline).foregroundStyle(.primary)
                            Text("Open anime").font(.caption).foregroundStyle(.mint)
                        }
                        Spacer(minLength: 8)
                        Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.secondary)
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(12)
                        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 14)).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityIdentifier("mangabaka-open-anime-\(anime.id)")
            }
            if matches == nil && error == nil { ProgressView("Finding related anime…") }
            if let error { NoticeView(message: error) { retry += 1 } }
            if matches != nil && visible.isEmpty && error == nil {
                Text("No anime is linked for this listing. You can search the anime catalog below.")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            NavigationLink(value: MangaBakaAnimeSearchRoute(title: series.displayTitle)) {
                Label("Search anime", systemImage: "magnifyingglass").font(.subheadline.bold()).frame(minHeight: 44)
            }.accessibilityIdentifier("mangabaka-search-anime")
        }.accessibilityIdentifier("mangabaka-anime-adaptations")
    }

    @MainActor private func load() async {
        let request = UUID(), key = loadKey; generation = request; matches = nil; error = nil
        guard let id = series.anilistID, id > 0 else { matches = []; loadedKey = key; return }
        do {
            let result = try await store.aniList.animeAdaptations(mangaID: id, includeAdult: store.includeAdult,
                refresh: refreshToken > 0 || retry > 0)
            try Task.checkCancellation()
            guard generation == request else { return }
            matches = result; loadedKey = key
        } catch is CancellationError { }
        catch {
            guard generation == request, !Task.isCancelled else { return }
            self.error = error.localizedDescription
        }
    }
}
