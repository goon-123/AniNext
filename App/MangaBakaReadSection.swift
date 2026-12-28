import Combine
import SwiftUI
import AnimeCore

/// Looks for one series in the installed sources: with its usual name first, and
/// with its other names only in the sources that didn't know that one.
@MainActor
final class SeriesSourceFinder: ObservableObject {
    struct Hit {
        var title: MangaTitleReference
        var match: SeriesMatch
        /// How sure the search was. Rows are ordered by this one, so they stay put
        /// while their chapters load.
        let score: Int
        var chapters: [SourceMangaChapter]?
        /// Its chapters were asked for, whatever came of it.
        var opened = false
        var facts: String? {
            guard let chapters else { return nil }
            guard !chapters.isEmpty else { return "No chapters yet" }
            let count = chapters.count == 1 ? "1 chapter" : "\(chapters.count.formatted()) chapters"
            guard let newest = chapters.map(\.uploadedAt).max(), newest > 0 else { return count }
            let date = min(Date(timeIntervalSince1970: Double(newest) / 1000), .now)
            return count + ", newest " + date.formatted(.relative(presentation: .named))
        }
    }
    enum Answer { case found(Hit), missing(othersFound: Bool), blocked, failed(String) }
    @Published private(set) var answers: [String: Answer] = [:]
    private var asking = Set<String>()
    /// The source's version and session each answer came from.
    private var revisions: [String: String] = [:]
    private var original: SeriesFingerprint?
    private var maybe: [String: Hit] = [:]
    private var others = Set<String>(), judged = Set<String>()
    private var references: [String: MangaSourceReference] = [:]
    private var run = UUID()
    private let search = InstalledMangaSearchModel()
    private var arrivals: AnyCancellable?

    func hit(_ source: MangaSourceReference) -> Hit? { if case .found(let hit) = answers[source.id] { return hit }; return nil }

    func look(for series: MangaBakaSeries, in sources: [MangaSourceReference], extensions: MangaExtensionStore, again: Bool = false) async {
        let token = UUID(); run = token
        original = SeriesFingerprint(series: series)
        for source in sources {
            references[source.id] = source
            let failed: Bool = { if case .failed = answers[source.id] { return again }; return false }()
            if revisions[source.id] != extensions.searchRevision(source) || failed { answers[source.id] = nil }
        }
        var left = sources.filter { answers[$0.id] == nil }
        asking = Set(left.map(\.id))
        guard !left.isEmpty else { return }
        for source in left { maybe[source.id] = nil; others.remove(source.id); revisions[source.id] = extensions.searchRevision(source) }
        // What an earlier look left there would count as this one's answers.
        search.cancel()
        arrivals = search.$results.sink { [weak self] results in self?.judge(results) }
        let names = series.sourceSearches
        for (index, name) in names.enumerated() {
            judged = []
            await search.search(name, sources: left, extensions: extensions)
            guard run == token, !Task.isCancelled else { return }
            let last = index == names.count - 1
            left = left.filter { source in
                guard asking.contains(source.id) else { return false }
                if search.verificationRequired.contains(source.id) { settle(source.id, .blocked); return false }
                guard last else { return true }
                if let hit = maybe[source.id] { settle(source.id, .found(hit)) }
                else if let error = search.errors[source.id], !others.contains(source.id) { settle(source.id, .failed(error)) }
                else { settle(source.id, .missing(othersFound: others.contains(source.id))) }
                return false
            }
            if left.isEmpty { break }
        }
        asking = []
    }
    /// The page was left: what was found stays, the rest is asked again on return.
    func stop() { run = UUID(); search.stop(); asking = [] }

    private func settle(_ id: String, _ answer: Answer) { answers[id] = answer; asking.remove(id) }
    private func judge(_ results: [String: SourceMangaPage]) {
        guard let original else { return }
        for (id, page) in results where asking.contains(id) && !judged.contains(id) {
            guard let source = references[id] else { continue }
            judged.insert(id)
            if !page.mangas.isEmpty { others.insert(id) }
            guard let best = MangaMigration.rank(page.mangas.prefix(24).map { MangaTitleReference(source: source, manga: $0) }, for: original).first else { continue }
            let hit = Hit(title: best.title, match: best.match, score: best.match.score)
            if best.match.confidence > .possible { settle(id, .found(hit)) }
            else if (maybe[id]?.match.score ?? 0) < best.match.score { maybe[id] = hit }
        }
    }
    /// Its chapters, which also say more about whether it's the same series.
    func open(_ source: MangaSourceReference, extensions: MangaExtensionStore) async {
        guard var hit = self.hit(source), !hit.opened else { return }
        let book = try? await MigrationBookCache.shared.load(hit.title, extensions: extensions)
        guard !Task.isCancelled, self.hit(source)?.title.id == hit.title.id else { return }
        hit.opened = true
        if let book {
            hit.chapters = book.chapters
            hit.title = MangaTitleReference(source: source, manga: book.manga)
            if let original, let match = SeriesMatcher.compare(original, SeriesFingerprint(title: hit.title), coversUsable: false) { hit.match = match }
        }
        answers[source.id] = .found(hit)
    }
}

/// Read, while the series has no source: the person's own sources, the most used
/// first. Tapping one looks for this series in it.
struct MangaBakaReadSection: View {
    @EnvironmentObject private var extensions: MangaExtensionStore
    @EnvironmentObject private var reading: MangaReadingStore
    @EnvironmentObject private var links: MangaSourceLinkStore
    @EnvironmentObject private var account: MangaBakaStore
    @EnvironmentObject private var preferences: AppStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @StateObject private var finder = SeriesSourceFinder()
    @ObservedObject private var verifier = MangaAutoVerifier.shared
    let series: MangaBakaSeries
    /// Reads it from this source from now on.
    let read: (MangaTitleReference, [SourceMangaChapter]) async -> Void

    private enum Place: Equatable { case nowhere, source(String), everywhere }
    private struct Key: Equatable { let place: Place, versions: [String], attempt: Int }
    @State private var place = Place.nowhere
    @State private var attempt = 0
    @State private var showsMissing = false
    @State private var verifying: MangaSourceReference?
    @State private var starting: String?

    var body: some View {
        let sources = self.sources
        VStack(alignment: .leading, spacing: 0) {
            Text("Where do you want to read?").font(.title3.bold()).accessibilityAddTraits(.isHeader)
            if extensions.loading && sources.isEmpty || reading.loading || links.loading {
                ProgressView("Loading your sources…").padding(.top, 16)
            } else if sources.isEmpty { noSources.padding(.top, 14) } else {
                Text("Tap a source to look for this series in it. The ones you use most come first.")
                    .font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true).padding(.top, 4)
                icons(sources).padding(.top, 14)
                card(sources).padding(.horizontal, 16)
                    .background(Theme.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous)).padding(.top, 14)
            }
            if let error = links.error { Text(error).font(.caption).foregroundStyle(.orange).padding(.top, 10) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain).accessibilityIdentifier("mangabaka-read-sources")
        .task {
            async let installed: Void = extensions.load(refreshCatalog: false)
            async let saved: Void = reading.load()
            async let linked: Void = links.load()
            _ = await (installed, saved, linked)
        }
        .task(id: key(sources)) {
            let asked = self.asked(sources)
            guard !asked.isEmpty else { return }
            await finder.look(for: series, in: asked, extensions: extensions, again: attempt > 0)
        }
        .task(id: found(sources).map(\.id)) {
            for source in found(sources) { guard !Task.isCancelled else { return }; await finder.open(source, extensions: extensions) }
        }
        .onChange(of: blocked(sources).map(\.id)) { _, _ in verifier.start(blocked(sources), extensions: extensions) }
        .onDisappear { finder.stop() }
        .sheet(item: $verifying) { source in
            // Saving the session changes the source's version, which looks in it again.
            MangaSourceSessionView(source: source, verifying: true, onContinue: {})
        }
    }

    // MARK: What is asked

    private var sources: [MangaSourceReference] {
        reading.state.byUse(extensions.listedSources(mature: preferences.mangaBakaContent.allowsMatureSources))
    }
    private func asked(_ sources: [MangaSourceReference]) -> [MangaSourceReference] {
        switch place {
        case .nowhere: return []
        case .source(let id): return sources.filter { $0.id == id }
        case .everywhere: return sources
        }
    }
    private func key(_ sources: [MangaSourceReference]) -> Key {
        Key(place: place, versions: asked(sources).map { $0.id + ":" + extensions.searchRevision($0) }, attempt: attempt)
    }
    /// The sources that have it. The best match comes first once all have answered,
    /// so that rows don't change places under a finger before.
    private func found(_ sources: [MangaSourceReference]) -> [MangaSourceReference] {
        let list = asked(sources).filter { finder.hit($0) != nil }
        guard waiting(sources) == 0, let best = best(list) else { return list }
        return [best] + list.filter { $0.id != best.id }
    }
    /// Without an answer yet, also when leaving the page stopped the search.
    private func waiting(_ sources: [MangaSourceReference]) -> Int { asked(sources).filter { finder.answers[$0.id] == nil }.count }
    private func best(_ list: [MangaSourceReference]) -> MangaSourceReference? {
        list.enumerated().max {
            let a = finder.hit($0.element)?.score ?? 0, b = finder.hit($1.element)?.score ?? 0
            return a == b ? $0.offset > $1.offset : a < b
        }?.element
    }
    private func blocked(_ sources: [MangaSourceReference]) -> [MangaSourceReference] {
        guard waiting(sources) == 0 else { return [] }
        return asked(sources).filter { if case .blocked = finder.answers[$0.id] { return true }; return false }
    }
    private func choose(_ value: Place) {
        attempt = 0; showsMissing = false
        withAnimation(AppMotion.page(reduceMotion)) { place = value }
    }

    // MARK: Pieces

    private func icons(_ sources: [MangaSourceReference]) -> some View {
        // One extension can have the same source in several languages.
        let names = Dictionary(grouping: sources, by: \.name).filter { $0.value.count > 1 }
        return HomeShelf(spacing: 6) {
            ForEach(sources) { source in
                let chosen = place == .source(source.id)
                let name = names[source.name] == nil ? source.name : source.name + " " + source.language.uppercased()
                Button { choose(.source(source.id)) } label: {
                    VStack(spacing: 5) {
                        PhoneSourceIcon(source: source, size: 58, cornerRadius: 15).padding(4)
                            .overlay { RoundedRectangle(cornerRadius: 19, style: .continuous).strokeBorder(chosen ? Theme.accent : .clear, lineWidth: 2) }
                        Text(name)
                            .font(.footnote.weight(chosen ? .bold : .medium)).lineLimit(2, reservesSpace: true).multilineTextAlignment(.center)
                    }.frame(width: 80).contentShape(Rectangle())
                }.buttonStyle(.plain)
                    .accessibilityLabel("Look in " + source.name + ", " + MangaInstalledSourcesView.languageLabel(source.language))
                    .accessibilityAddTraits(chosen ? .isSelected : [])
                    .accessibilityIdentifier("mangabaka-read-source-" + source.sourceID)
            }
        }.environment(\.homeShelfInset, 20)
    }
    @ViewBuilder private func card(_ sources: [MangaSourceReference]) -> some View {
        switch place {
        case .nowhere:
            HStack(spacing: 14) {
                Text("Not sure who has it?").font(.subheadline).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
                everywhere(sources, tint: Theme.accent)
            }.frame(minHeight: 76)
        case .source:
            if let source = asked(sources).first { one(source, sources).padding(.vertical, 16) }
        case .everywhere: all(sources)
        }
    }
    private func everywhere(_ sources: [MangaSourceReference], tint: Color, wide: Bool = false) -> some View {
        Button { choose(.everywhere) } label: {
            Label(sources.count == 1 ? "Look again" : "Look in all \(sources.count)", systemImage: "magnifyingglass").font(.subheadline.weight(.semibold))
                .foregroundStyle(tint).lineLimit(1).padding(.horizontal, 16).frame(maxWidth: wide ? .infinity : nil, minHeight: 44)
                .background(Spotlight.panel, in: Capsule()).contentShape(Capsule())
        }.buttonStyle(.plain).accessibilityIdentifier("manga-find-source-link")
    }
    @ViewBuilder private func one(_ source: MangaSourceReference, _ sources: [MangaSourceReference]) -> some View {
        switch finder.answers[source.id] {
        case .found(let hit):
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 13) {
                    MangaCover(title: hit.title, width: 62).frame(width: 62, height: 93).clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                    VStack(alignment: .leading, spacing: 4) {
                        Text(hit.title.manga.title).font(.headline).lineLimit(3)
                        facts(hit)
                        reason(hit)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }.accessibilityElement(children: .combine).accessibilityIdentifier("mangabaka-read-found")
                HStack(spacing: 8) {
                    Button { start(hit, source) } label: {
                        HStack(spacing: 7) {
                            if starting == source.id { ProgressView().tint(Theme.onAccent) } else { Image(systemName: "play.fill").imageScale(.small) }
                            Text("Read here")
                        }.font(.subheadline.weight(.bold)).foregroundStyle(Theme.onAccent).frame(maxWidth: .infinity, minHeight: 44)
                            .background(Theme.accent, in: Capsule()).contentShape(Capsule())
                    }.buttonStyle(.plain).disabled(starting != nil).accessibilityLabel("Read from " + source.name).accessibilityIdentifier("mangabaka-read-here")
                    if sources.count > 1 { everywhere(sources, tint: .primary, wide: true) }
                }
            }
        case .missing(let others):
            VStack(alignment: .leading, spacing: 12) {
                answer(source, others ? "\(source.name) has similar names, but none looks like this series" : "\(source.name) doesn't have it")
                HStack(spacing: 8) {
                    NavigationLink(value: browse(source)) { pill("Search it yourself") }.buttonStyle(.plain).accessibilityIdentifier("mangabaka-read-browse")
                    if sources.count > 1 { everywhere(sources, tint: Theme.accent, wide: true) }
                }
            }
        case .blocked:
            VStack(alignment: .leading, spacing: 12) {
                answer(source, "\(source.name) wants to check that you're a person first")
                verification(source)
            }
        case .failed(let error):
            VStack(alignment: .leading, spacing: 12) {
                answer(source, "\(source.name) couldn't be searched")
                Text(error).font(.footnote).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    Button { attempt += 1 } label: { pill("Try again") }.buttonStyle(.plain)
                    if sources.count > 1 { everywhere(sources, tint: Theme.accent, wide: true) }
                }
            }
        case nil:
            HStack(spacing: 14) {
                PhoneSourceIcon(source: source, size: 44)
                Text("Looking in \(source.name)…").font(.callout).frame(maxWidth: .infinity, alignment: .leading)
                ProgressView()
            }.frame(minHeight: 60).accessibilityElement(children: .combine).accessibilityIdentifier("mangabaka-read-looking")
        }
    }
    private func answer(_ source: MangaSourceReference, _ text: String) -> some View {
        HStack(spacing: 14) {
            PhoneSourceIcon(source: source, size: 44)
            Text(text).font(.callout).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
        }.accessibilityElement(children: .combine).accessibilityIdentifier("mangabaka-read-answer")
    }
    private func pill(_ text: String) -> some View {
        Text(text).font(.subheadline.weight(.semibold)).lineLimit(1).padding(.horizontal, 14).frame(maxWidth: .infinity, minHeight: 44)
            .background(Spotlight.panel, in: Capsule()).contentShape(Capsule())
    }
    @ViewBuilder private func facts(_ hit: SeriesSourceFinder.Hit) -> some View {
        if let facts = hit.facts { Text(facts).font(.footnote).foregroundStyle(.secondary).monospacedDigit().fixedSize(horizontal: false, vertical: true) }
        else if !hit.opened { Text("Counting its chapters…").font(.footnote).foregroundStyle(.secondary) }
    }
    private func reason(_ hit: SeriesSourceFinder.Hit) -> some View {
        let sure = hit.match.confidence > .possible && !hit.match.reasons.contains(where: \.isCaution)
        return Label(MangaBakaPageText.why(hit.match), systemImage: sure ? "checkmark" : "questionmark").font(.footnote.weight(.semibold))
            .foregroundStyle(sure ? LinkStyle.tint : .orange).fixedSize(horizontal: false, vertical: true)
    }
    @ViewBuilder private func all(_ sources: [MangaSourceReference]) -> some View {
        let found = self.found(sources), waiting = self.waiting(sources), best = waiting == 0 ? self.best(found) : nil
        let missing = sources.filter { source in finder.answers[source.id] != nil && !found.contains { $0.id == source.id } }
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Text(summary(found: found.count, waiting: waiting, of: sources.count))
                    .font(.headline).monospacedDigit().frame(maxWidth: .infinity, alignment: .leading)
                if waiting > 0 { ProgressView().controlSize(.small) }
            }.padding(.top, 14).padding(.bottom, 10).accessibilityElement(children: .combine).accessibilityIdentifier("mangabaka-read-summary")
            ForEach(found) { source in
                if let hit = finder.hit(source) { row(source, hit, best: found.count > 1 && best?.id == source.id) }
            }
            if !missing.isEmpty {
                HomeLine()
                Button { withAnimation(AppMotion.page(reduceMotion)) { showsMissing.toggle() } } label: {
                    HStack {
                        Text(missing.count == 1 ? "Not found in 1 source" : "Not found in \(missing.count) sources").font(.subheadline).foregroundStyle(.secondary)
                        Spacer()
                        Image(systemName: "chevron.down").font(.footnote.weight(.semibold)).foregroundStyle(.secondary).rotationEffect(.degrees(showsMissing ? 180 : 0))
                    }.frame(minHeight: 50).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityValue(showsMissing ? "Expanded" : "Collapsed").accessibilityIdentifier("mangabaka-read-missing")
                if showsMissing { ForEach(missing) { lost($0) } }
            }
        }
    }
    private func summary(found: Int, waiting: Int, of count: Int) -> String {
        if waiting > 0 { return "Looked in \(count - waiting) of \(count) sources" }
        return found == 0 ? "None of your sources has it" : "Found in \(found) of your \(count) sources"
    }
    private func row(_ source: MangaSourceReference, _ hit: SeriesSourceFinder.Hit, best: Bool) -> some View {
        VStack(spacing: 0) {
            HomeLine()
            HStack(spacing: 13) {
                NavigationLink(value: MangaTitleRoute(title: hit.title, linkingTo: account.sourceLinkTarget(for: series))) {
                    HStack(spacing: 13) {
                        PhoneSourceIcon(source: source, size: 44)
                        VStack(alignment: .leading, spacing: 2) {
                            // The mark goes under a name that would be cut off next to it.
                            ViewThatFits(in: .horizontal) {
                                HStack(spacing: 8) { sourceName(source); if best { bestMark } }
                                VStack(alignment: .leading, spacing: 3) { sourceName(source); if best { bestMark } }
                            }
                            facts(hit)
                            if !best { reason(hit) }
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityHint("Opens this title in \(source.name)").accessibilityIdentifier("mangabaka-read-row-" + source.sourceID)
                Button { start(hit, source) } label: {
                    Group { if starting == source.id { ProgressView() } else { Text("Read") } }.font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accent)
                        .padding(.horizontal, 14).frame(minWidth: 62, minHeight: 36).background(Spotlight.panel, in: Capsule())
                        .frame(minHeight: 44).contentShape(Rectangle())
                }.buttonStyle(.plain).disabled(starting != nil).accessibilityLabel("Read from " + source.name).accessibilityIdentifier("mangabaka-read-from-" + source.sourceID)
            }.padding(.vertical, 12)
        }
    }
    private func sourceName(_ source: MangaSourceReference) -> some View { Text(source.name).font(.headline).lineLimit(1) }
    private var bestMark: some View {
        Text("Best match").font(.caption.weight(.semibold)).foregroundStyle(LinkStyle.tint).lineLimit(1).fixedSize()
            .padding(.horizontal, 8).padding(.vertical, 3).background(LinkStyle.tint.opacity(0.15), in: RoundedRectangle(cornerRadius: 7))
    }
    @ViewBuilder private func lost(_ source: MangaSourceReference) -> some View {
        HStack(spacing: 12) {
            PhoneSourceIcon(source: source, size: 30, cornerRadius: 8)
            Text(source.name).font(.subheadline).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
            switch finder.answers[source.id] {
            case .blocked: verification(source)
            case .failed: Text("Couldn't be searched").font(.footnote).foregroundStyle(.orange)
            default:
                NavigationLink(value: browse(source)) { Text("Search it").font(.footnote.weight(.semibold)).foregroundStyle(Theme.accent).frame(minHeight: 44).contentShape(Rectangle()) }
                    .buttonStyle(.plain).accessibilityLabel("Search \(source.name) yourself")
            }
        }.frame(minHeight: 48)
    }
    @ViewBuilder private func verification(_ source: MangaSourceReference) -> some View {
        if verifier.isChecking(source) {
            HStack(spacing: 8) { ProgressView().controlSize(.small); Text("Verifying \(source.name)…").font(.footnote).foregroundStyle(.secondary) }
                .accessibilityElement(children: .combine)
        } else if let digest = extensions.installed(source.extensionID)?.descriptor.sha256,
                  MangaRuntime.challengedPage(source: MangaRuntime.sessionKey(apkSHA256: digest, sourceID: source.sourceID)) != nil {
            Button("Verify", systemImage: "checkmark.shield") { verifying = source }.font(.subheadline).buttonStyle(.bordered).accessibilityLabel("Verify " + source.name)
        } else {
            // Some extensions draw their own check inside a search in front.
            NavigationLink(value: browse(source)) { Label("Verify", systemImage: "checkmark.shield").frame(minHeight: 44) }.font(.subheadline).accessibilityLabel("Verify " + source.name)
        }
    }
    private var noSources: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(extensions.unreadableState ? "Your installed sources could not be read." : "You have no sources yet. Add one to read this series here.")
                .font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            PageLink { PhoneAddSources() } label: { SpotlightChip(title: "Add a source", symbol: "plus") }.buttonStyle(.plain).accessibilityIdentifier("mangabaka-read-add-source")
        }
    }
    private func browse(_ source: MangaSourceReference) -> MangaSourceBrowseRoute {
        MangaSourceBrowseRoute(source: source, initialQuery: series.sourceSearches.first ?? series.displayTitle, linkingTo: account.sourceLinkTarget(for: series))
    }
    private func start(_ hit: SeriesSourceFinder.Hit, _ source: MangaSourceReference) {
        guard starting == nil else { return }
        starting = source.id
        Task { await read(hit.title, hit.chapters ?? []); starting = nil }
    }
}
