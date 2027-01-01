import SwiftUI
import AnimeCore

/// A tapped story: a page of the app where the publisher offers the whole text,
/// the publisher's own page otherwise.
struct NewsArticlePage: View {
    let article: NewsArticle
    var body: some View {
        if article.source.hasFullStories { NewsStoryReader(article: article).modifier(WidePage()) } else { ArticleBrowser(url: article.url).ignoresSafeArea() }
    }
}

/// As large as a page on an iPad, where a sheet is a small window otherwise.
private struct WidePage: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) { content.presentationSizing(.page) } else { content }
    }
}

/// The story's text and pictures. Pictures open in the full-screen viewer, and
/// links and videos open over the page instead of leaving the app.
private struct NewsStoryReader: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @AppStorage("news.reader.v1") private var readerJSON = ""
    let article: NewsArticle
    @State private var story: NewsStoryBody?
    @State private var previews: [AnimeImagePreview] = []
    @State private var problem: String?
    @State private var attempt = 0
    @State private var picture: AnimeImagePreview?
    @State private var website: Website?
    private struct Website: Identifiable { let url: URL; var id: URL { url } }

    private var reader: NewsReaderState { (try? JSONDecoder().decode(NewsReaderState.self, from: Data(readerJSON.utf8))) ?? NewsReaderState() }

    var body: some View {
        AppNavigationStack {
            Group {
                if article.source.isAdult && !store.includeAdult { ContentUnavailableView("Adult content is hidden", systemImage: "eye.slash") }
                else { page }
            }
            .background(Theme.background)
            .navigationTitle(article.source.label).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() }.accessibilityIdentifier("news-reader-close") }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    let saved = reader.isSaved(article)
                    Button { toggleSaved() } label: { Image(systemName: saved ? "bookmark.fill" : "bookmark") }
                        .accessibilityLabel(saved ? "Remove saved story" : "Save story").accessibilityIdentifier("news-reader-save")
                    ShareLink(item: article.url) { Image(systemName: "square.and.arrow.up") }.accessibilityLabel("Share story")
                }
            }
        }
        .environment(\.openURL, OpenURLAction { url in
            guard url.scheme == "https" || url.scheme == "http" else { return .discarded }
            website = Website(url: url)
            return .handled
        })
        .sheet(item: $website) { ArticleBrowser(url: $0.url).ignoresSafeArea() }
        .fullScreenCover(item: $picture) { AnimeImageViewer(preview: $0, gallery: previews) }
        .task(id: attempt) { await load() }
    }

    private var page: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(article.title).font(.title2.bold()).fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader).accessibilityIdentifier("news-reader-title")
                    Text([article.source.label, article.homeAge].compactMap { $0 }.joined(separator: " · ")).font(.subheadline).foregroundStyle(.secondary)
                }.padding(.bottom, 4)
                if let story {
                    ForEach(Array(story.blocks.enumerated()), id: \.offset) { _, block in view(block) }
                    Button { website = Website(url: article.url) } label: {
                        Label("Open on \(article.source.label)", systemImage: "globe").frame(maxWidth: .infinity, minHeight: 32)
                    }.buttonStyle(.bordered).padding(.top, 8).accessibilityIdentifier("news-reader-website")
                } else {
                    if let summary = article.summary { Text(summary).font(.body).foregroundStyle(.secondary) }
                    if let problem {
                        NoticeView(message: problem) { attempt += 1 }
                        Button("Open on \(article.source.label)") { website = Website(url: article.url) }.buttonStyle(.bordered)
                    } else {
                        ProgressView("Loading the story…").frame(maxWidth: .infinity).padding(40)
                    }
                }
            }.padding(.horizontal, 18).padding(.top, 14).padding(.bottom, 40)
                .frame(maxWidth: 760, alignment: .leading).frame(maxWidth: .infinity)
        }.accessibilityIdentifier("news-reader")
    }

    @ViewBuilder private func view(_ block: NewsStoryBody.Block) -> some View {
        switch block {
        case .heading(let runs): Text(text(runs)).font(.title3.bold()).fixedSize(horizontal: false, vertical: true).padding(.top, 10).accessibilityAddTraits(.isHeader)
        case .paragraph(let runs): Text(text(runs)).font(.body).lineSpacing(4).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
        case .item(let runs):
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(verbatim: "•").foregroundStyle(Theme.accent).accessibilityHidden(true)
                Text(text(runs)).font(.body).lineSpacing(4).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            }
        case .quote(let runs):
            Text(text(runs)).font(.body).lineSpacing(4).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                .padding(.leading, 14).overlay(alignment: .leading) { Capsule().fill(Theme.accent).frame(width: 3) }
        case .pictures(let pictures): gallery(pictures)
        case .video(let url):
            Button { website = Website(url: url) } label: {
                HStack(spacing: 12) {
                    Image(systemName: "play.circle.fill").font(.title).foregroundStyle(Theme.accent)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Play video").font(.callout.weight(.semibold))
                        Text(verbatim: url.host ?? "").font(.footnote).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                }.padding(14).background(Spotlight.panel, in: RoundedRectangle(cornerRadius: 16, style: .continuous)).contentShape(Rectangle())
            }.buttonStyle(.plain)
        }
    }
    /// One or two pictures go across the page. More stand side by side, so a
    /// review with a hundred of them stays readable.
    @ViewBuilder private func gallery(_ pictures: [NewsStoryBody.Picture]) -> some View {
        if pictures.count <= 2 {
            VStack(spacing: 8) {
                ForEach(Array(pictures.enumerated()), id: \.offset) { _, item in tile(item, ratio: item.ratio ?? 16 / 9, size: 720) }
            }
        } else {
            let columns = Array(repeating: GridItem(.flexible(), spacing: 6), count: UIDevice.current.userInterfaceIdiom == .pad ? 3 : 2)
            LazyVGrid(columns: columns, spacing: 6) {
                ForEach(Array(pictures.enumerated()), id: \.offset) { _, item in tile(item, ratio: pictures.first?.ratio ?? 16 / 9, size: 260) }
            }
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
            if let link = run.link { part.link = link; part.foregroundColor = Theme.accent }
            whole += part
        }
    }

    private func load() async {
        guard story == nil, !article.source.isAdult || store.includeAdult else { return }
        problem = nil
        do {
            let found = try await store.news.posts.story(article)
            guard !Task.isCancelled else { return }
            previews = found.pictures.map(preview)
            story = found
        } catch is CancellationError {} catch { if !Task.isCancelled { problem = error.localizedDescription } }
    }
    private func toggleSaved() {
        var value = reader; value.toggleSaved(article)
        if let data = try? JSONEncoder().encode(value) { readerJSON = String(decoding: data, as: UTF8.self) }
    }
}
