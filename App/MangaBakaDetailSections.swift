import SwiftUI
import AnimeCore

/// Genres and tags as one flow of chips, the genres first.
struct MangaBakaSeriesTags: View {
    @EnvironmentObject private var account: MangaBakaStore
    let series: MangaBakaSeries
    @State private var expanded = false
    @State private var spoilers = true
    @State private var implied = true
    @State private var information: String?
    private var tags: [MangaBakaTag] {
        var seen = Set<String>()
        return series.tags.map(account.resolvedTag).filter {
            (spoilers || !$0.isSpoiler) && (implied || !$0.isImplied) && seen.insert($0.name).inserted
        }.sorted {
            let order = ["core", "defining", "recurrent", "incidental"]
            let left = order.firstIndex(of: $0.weightLabel ?? "") ?? 4
            let right = order.firstIndex(of: $1.weightLabel ?? "") ?? 4
            return left == right ? $0.path < $1.path : left < right
        }
    }
    private let previewCount = 6
    private var visibleTags: [MangaBakaTag] { expanded ? tags : Array(tags.prefix(previewCount)) }
    var body: some View {
        chips
            .task { await account.loadTaxonomy() }
            .alert("Tag details", isPresented: Binding(get: { information != nil }, set: { if !$0 { information = nil } })) {
                Button("Done", role: .cancel) { information = nil }
            } message: { Text(information ?? "") }
    }
    private func genre(_ genre: MangaBakaTag) -> MangaBakaGenre {
        account.catalogGenres.first { $0.value == genre.name } ?? MangaBakaGenre(value: genre.name, label: genre.label)
    }
    @ViewBuilder private var displayOptions: some View {
        Toggle("Show spoiler tags", isOn: $spoilers)
        Toggle("Include implied tags", isOn: $implied)
    }
    private var chips: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 14) {
                Text("Genres and tags").font(.title3.bold()).lineLimit(1).minimumScaleFactor(0.8).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                Menu { displayOptions } label: {
                    Image(systemName: "line.3.horizontal.decrease").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accent)
                        .frame(minWidth: 32, minHeight: 44).contentShape(Rectangle())
                }.accessibilityLabel("Which tags to show").accessibilityIdentifier("mangabaka-tags-display")
                PageLink { MangaBakaTaxonomyView() } label: { SpotlightLink(title: L("Browse all")) }.buttonStyle(.plain)
                    .accessibilityLabel("Browse every genre and tag").accessibilityIdentifier("mangabaka-tags-browse")
            }
            MangaBakaFlowLayout {
                ForEach(series.genres, id: \.self) { value in
                    let genre = self.genre(value)
                    NavigationLink(value: MangaBakaBrowseRoute(query: .init(genres: [genre]))) {
                        Text(genre.shown).font(.subheadline.weight(.semibold)).foregroundStyle(LinkStyle.tint).lineLimit(1)
                            .padding(.horizontal, 15).frame(minHeight: 44).background(LinkStyle.tint.opacity(0.14), in: Capsule()).contentShape(Capsule())
                    }.buttonStyle(.plain)
                }
                ForEach(visibleTags, id: \.self) { tag in
                    if tag.id != nil {
                        NavigationLink(value: MangaBakaBrowseRoute(query: .init(tags: [tag]))) { chip(tag) }.buttonStyle(.plain)
                            .contextMenu { Button("About this tag") { information = about(tag) } }
                    } else { chip(tag) }
                }
                if tags.count > previewCount {
                    Button { expanded.toggle() } label: {
                        Text(expanded ? "Fewer tags" : "All \(tags.count) tags").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accent)
                            .padding(.horizontal, 15).frame(minHeight: 44)
                            .overlay { Capsule().strokeBorder(Theme.accent.opacity(0.45)) }.contentShape(Capsule())
                    }.buttonStyle(.plain).accessibilityIdentifier("mangabaka-tags-expand").accessibilityValue(expanded ? "Expanded" : "Collapsed")
                }
            }
            if tags.isEmpty && series.genres.isEmpty { Text("MangaBaka lists none for this series yet.").font(.subheadline).foregroundStyle(.secondary) }
        }
    }
    private func chip(_ tag: MangaBakaTag) -> some View {
        HStack(spacing: 6) {
            Text(tag.label).lineLimit(2)
            if tag.isSpoiler { Image(systemName: "eye.slash").foregroundStyle(.orange).accessibilityLabel("Spoiler") }
            if tag.isImplied { Image(systemName: "sparkles").foregroundStyle(.cyan).accessibilityLabel("Implied") }
        }.font(.subheadline.weight(.medium)).padding(.horizontal, 15).padding(.vertical, 6).frame(minHeight: 44)
            .background(Spotlight.panel, in: Capsule()).contentShape(Capsule())
    }
    private func about(_ tag: MangaBakaTag) -> String {
        tag.path + (tag.weightLabel.map { "\n" + L("\(tr($0.capitalized)) in this series") } ?? "") + (tag.description.isEmpty ? "" : "\n\n" + tag.description)
    }
}

struct MangaBakaCoverGallery: View {
    @EnvironmentObject private var account: MangaBakaStore
    @EnvironmentObject private var preferences: AppStore
    let series: MangaBakaSeries
    var refreshToken = 0
    /// A row on the series page, or every cover on a page of its own.
    enum Look { case row, page }
    let look: Look
    @State private var total: Int?
    @State private var covers: [MangaBakaCoverImage] = []
    @State private var loading = false
    @State private var error: String?
    @State private var page = 0
    @State private var hasMore = false
    @State private var retry = 0
    @State private var generation = UUID()
    @State private var preview: AnimeImagePreview?
    private var visible: [MangaBakaCoverImage] { covers.filter { $0.isVisible(contentFilter: preferences.mangaBakaContent) && $0.thumbnailURL != nil } }
    private var gallery: [AnimeImagePreview] {
        visible.compactMap { cover in
            cover.fullURL.map { AnimeImagePreview(url: $0, title: series.displayTitle + " · " + cover.caption, credit: cover.note, source: "MangaBaka", thumbnail: cover.thumbnailURL) }
        }
    }
    @ViewBuilder private var heading: some View {
        switch look {
        case .row:
            HStack {
                Text("Covers").font(.title3.bold()).accessibilityAddTraits(.isHeader)
                Spacer()
                if visible.count > 3 {
                    PageLink { MangaBakaCoversPage(series: series) } label: { SpotlightLink(title: total.map { L("All \($0)") } ?? L("See all")) }.buttonStyle(.plain)
                        .accessibilityLabel("See every cover").accessibilityIdentifier("mangabaka-covers-all")
                }
            }.frame(minHeight: 44)
        case .page: EmptyView()
        }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: look == .row ? 6 : 14) {
            heading
            if look == .page {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: 12, alignment: .top)], alignment: .leading, spacing: 18) {
                    ForEach(visible) { cover in coverCell(cover, width: nil) }
                }
            } else if !visible.isEmpty {
                HomeShelf(spacing: 10) {
                    ForEach(visible) { cover in coverCell(cover, width: 112) }
                    if hasMore && error == nil {
                        Color.clear.frame(width: 1, height: 168).task(id: page) { await load(next: true) }.accessibilityHidden(true)
                    }
                }.environment(\.homeShelfInset, 20)
            }
            if loading { ProgressView("Loading covers…") }
            if let error { NoticeView(message: error) { retry += 1 } }
            if !loading && visible.isEmpty && error == nil { Text("No additional covers are available for this title and content setting.").font(.subheadline).foregroundStyle(.secondary) }
            if visible.isEmpty || look == .page {
                AutomaticPageFooter(cursor: page, ready: hasMore && !loading && error == nil) {
                    await load(next: true)
                }
            }
        }.task(id: "\(series.id)-\(preferences.mangaBakaContent)-\(retry)-\(refreshToken)") { await load() }
            .fullScreenCover(item: $preview) { item in AnimeImageViewer(preview: item, gallery: gallery) }
            .onChange(of: preferences.mangaBakaContent) { _, _ in preview = nil }
    }
    private func coverCell(_ cover: MangaBakaCoverImage, width: CGFloat?) -> some View {
        Button {
            if let url = cover.fullURL { preview = AnimeImagePreview(url: url, title: series.displayTitle + " · " + cover.caption, credit: cover.note, source: "MangaBaka", thumbnail: cover.thumbnailURL) }
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                Color.clear.aspectRatio(2 / 3, contentMode: .fit).overlay {
                    ArtworkImage(url: cover.thumbnailURL, pointSize: 168) { $0.resizable().scaledToFill() } placeholder: { Theme.surface }
                }.clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
                Text(cover.caption).font(.footnote).foregroundStyle(.secondary).lineLimit(2).multilineTextAlignment(.leading)
            }.frame(width: width, alignment: .leading).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel(L("Enlarge \(cover.caption)"))
    }
    private func load(next: Bool = false) async {
        if next && loading { return }
        if !next { generation = UUID(); covers = []; page = 0; hasMore = false }
        let request = generation, targetPage = next ? page + 1 : 1
        loading = true; error = nil
        defer { if generation == request { loading = false } }
        do {
            let result = try await account.api.covers(id: series.id, page: targetPage, refresh: retry > 0 || refreshToken > 0)
            try Task.checkCancellation(); guard request == generation else { return }
            var seen = Set(covers.map(\.id))
            let additions = result.items.filter { seen.insert($0.id).inserted }
            if next && additions.isEmpty && result.hasNext { throw MangaBakaError.message(L("No new covers were returned. Refresh this series to try again.")) }
            covers += additions; page = targetPage; hasMore = result.hasNext; total = result.total
        } catch is CancellationError {} catch { if generation == request { self.error = error.localizedDescription } }
    }
}

/// Every cover of a series, three or more across.
struct MangaBakaCoversPage: View {
    let series: MangaBakaSeries
    var body: some View {
        ScrollView { MangaBakaCoverGallery(series: series, look: .page).padding(20).readableContent(width: 1060) }
            .background(Theme.background).navigationTitle("Covers").navigationBarTitleDisplayMode(.inline)
            .companionDockHidden().accessibilityIdentifier("mangabaka-covers-page")
    }
}
