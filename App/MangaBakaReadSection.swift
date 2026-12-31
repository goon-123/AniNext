import SwiftUI
import AnimeCore

/// Looks for one series in the installed sources: with its usual name first, and with
/// its other names right after in a source that didn't know that one, so that each
/// source has its answer as soon as it can. It belongs to the series page, so another
/// tab doesn't stop it and nothing found is lost.
@MainActor
final class SeriesSourceFinder: ObservableObject {
    /// The page keeps its finder here: watching it would draw the whole page
    /// again for every source that answers.
    @MainActor final class Holder { lazy var finder = SeriesSourceFinder() }
    enum Place: Equatable { case nowhere, source(String), everywhere }
    struct Hit {
        var title: MangaTitleReference
        var match: SeriesMatch
        /// How sure the search was. Rows are ordered by this one, so they stay put
        /// while their chapters load.
        let score: Int
        var chapters: [SourceMangaChapter]?
        /// Its chapters were asked for, whatever came of it.
        var opened = false
        var sure: Bool { match.confidence > .possible && !match.reasons.contains(where: \.isCaution) }
        var facts: String? {
            guard let chapters else { return nil }
            guard !chapters.isEmpty else { return L("No chapters yet") }
            let count = chapters.count == 1 ? L("1 chapter") : L("\(chapters.count.formatted()) chapters")
            guard let newest = chapters.map(\.uploadedAt).max(), newest > 0 else { return count }
            let date = min(Date(timeIntervalSince1970: Double(newest) / 1000), .now)
            return count + L(", newest \(date.formatted(.relative(presentation: .named)))")
        }
    }
    enum Answer { case found(Hit), missing(othersFound: Bool), blocked, failed(String) }
    /// Where the person asked it to look.
    @Published private(set) var place = Place.nowhere
    /// Counts "Try again".
    @Published private(set) var attempt = 0
    @Published private(set) var answers: [String: Answer] = [:]
    /// Still without an answer in this search.
    @Published private(set) var asking = Set<String>()
    /// The ones being asked at this moment. The rest wait their turn.
    @Published private(set) var looking = Set<String>()
    /// What a source came up with when none of it looks like this series.
    private(set) var similar: [String: [MangaTitleReference]] = [:]
    /// Sources that have it, in the order they answered, so that a new row never
    /// goes above one that is already there.
    private var arrived: [String] = []
    private var opening = Set<String>()
    /// The source's version and session each answer came from.
    private var revisions: [String: String] = [:]
    private var original: SeriesFingerprint?
    private var maybe: [String: Hit] = [:]
    private var references: [String: MangaSourceReference] = [:]
    private var run = UUID()

    func choose(_ value: Place) { attempt = 0; place = value }
    func tryAgain() { attempt += 1 }
    static func sources(_ extensions: MangaExtensionStore, _ reading: MangaReadingStore, _ preferences: AppStore) -> [MangaSourceReference] {
        reading.state.byUse(extensions.listedSources(mature: preferences.mangaBakaContent.allowsMatureSources))
    }
    func asked(_ sources: [MangaSourceReference]) -> [MangaSourceReference] {
        switch place {
        case .nowhere: return []
        case .source(let id): return sources.filter { $0.id == id }
        case .everywhere: return sources
        }
    }
    func hit(_ source: MangaSourceReference) -> Hit? { if case .found(let hit) = answers[source.id] { return hit }; return nil }
    /// The sources that have it. The best match comes first once all have answered,
    /// so that rows don't change places under a finger before.
    func found(_ sources: [MangaSourceReference]) -> [MangaSourceReference] {
        let asked = Dictionary(self.asked(sources).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let list = arrived.compactMap { asked[$0] }.filter { hit($0) != nil }
        guard waiting(sources) == 0, let best = best(sources) else { return list }
        return [best] + list.filter { $0.id != best.id }
    }
    /// Without an answer yet, also when leaving the page stopped the search.
    func waiting(_ sources: [MangaSourceReference]) -> Int { asked(sources).filter { answers[$0.id] == nil }.count }
    func best(_ sources: [MangaSourceReference]) -> MangaSourceReference? {
        asked(sources).filter { hit($0) != nil }.enumerated().max {
            let a = hit($0.element)?.score ?? 0, b = hit($1.element)?.score ?? 0
            return a == b ? $0.offset > $1.offset : a < b
        }?.element
    }
    func isBlocked(_ source: MangaSourceReference) -> Bool { if case .blocked = answers[source.id] { return true }; return false }
    /// Its titles, where a source had some but not this one.
    func similarTitles(_ source: MangaSourceReference) -> [MangaTitleReference] {
        if case .missing(othersFound: true) = answers[source.id] { return similar[source.id] ?? [] }; return []
    }

    func look(for series: MangaBakaSeries, in sources: [MangaSourceReference], extensions: MangaExtensionStore, again: Bool = false) async {
        let token = UUID(); run = token
        original = SeriesFingerprint(series: series)
        for source in sources {
            references[source.id] = source
            let failed: Bool = { if case .failed = answers[source.id] { return again }; return false }()
            if revisions[source.id] != extensions.searchRevision(source) || failed { answers[source.id] = nil; similar[source.id] = nil }
        }
        let left = sources.filter { answers[$0.id] == nil }, names = series.sourceSearches
        asking = Set(left.map(\.id)); looking = []
        guard !left.isEmpty else { return }
        for source in left { maybe[source.id] = nil; revisions[source.id] = extensions.searchRevision(source) }
        arrived.removeAll { asking.contains($0) }
        await MangaBulkSearch.run(query: names.first ?? series.displayTitle, sources: left, search: { [weak self] source, name in
            guard let self else { throw CancellationError() }
            return try await self.ask(source, names: names.isEmpty ? [name] : names, extensions: extensions)
        }) { event in
            guard self.run == token else { return }
            switch event {
            case .started(let source): looking.insert(source.id)
            case .results(let source, _):
                if let best = maybe[source.id] { show(best, in: source) }
                else { settle(source.id, .missing(othersFound: similar[source.id]?.isEmpty == false)) }
            case .verificationRequired(let source): settle(source.id, .blocked)
            case .failed(let source, let error): settle(source.id, .failed(error))
            }
        }
        if run == token { asking = []; looking = [] }
    }
    /// One source, name after name, until something there is surely this series. What
    /// only may be it is shown meanwhile: another name can still find a better one.
    private func ask(_ source: MangaSourceReference, names: [String], extensions: MangaExtensionStore) async throws -> SourceMangaPage {
        var answer: SourceMangaPage?, failure: Error?
        for name in names {
            do {
                let page = try await InstalledMangaSearchModel.page(name, from: source, extensions: extensions)
                try Task.checkCancellation()
                if answer == nil || !page.mangas.isEmpty { answer = page }
                if judge(page, from: source) { return page }
                if let best = maybe[source.id] { show(best, in: source) }
            } catch {
                if Task.isCancelled { throw error }
                if maybe[source.id] != nil, let answer { return answer }
                // A website that doesn't answer won't for another name either.
                if error is URLError || MangaExtensionError.needsWebsiteVerification(error) { throw error }
                failure = error
            }
        }
        guard let answer else { throw failure ?? MangaExtensionError.sourceUnavailable }
        return answer
    }
    /// The page was left: what was found stays, the rest is asked again on return.
    func stop() { run = UUID(); asking = []; looking = [] }

    /// The same title again keeps the chapters that were counted already.
    private func show(_ best: Hit, in source: MangaSourceReference) {
        if hit(source)?.title.id != best.title.id { settle(source.id, .found(best)) }
    }
    private func settle(_ id: String, _ answer: Answer) {
        if case .found = answer, !arrived.contains(id) { arrived.append(id) }
        answers[id] = answer; asking.remove(id); looking.remove(id)
    }
    /// Keeps the title most like this series. True once there is no doubt.
    private func judge(_ page: SourceMangaPage, from source: MangaSourceReference) -> Bool {
        guard let original, !page.mangas.isEmpty else { return false }
        let titles = page.mangas.prefix(24).map { MangaTitleReference(source: source, manga: $0) }
        if similar[source.id] == nil { similar[source.id] = Array(titles.prefix(12)) }
        guard let best = MangaMigration.rank(titles, for: original).first else { return false }
        if (maybe[source.id]?.match.score ?? 0) < best.match.score { maybe[source.id] = Hit(title: best.title, match: best.match, score: best.match.score) }
        return best.match.confidence > .possible
    }
    /// A source has it and its chapters weren't counted yet.
    var hasUnopened: Bool { answers.values.contains { if case .found(let hit) = $0 { return !hit.opened }; return false } }
    /// Counts the chapters of everything found, also of what arrives meanwhile, two at a time.
    func openFound(extensions: MangaExtensionStore) async {
        async let one: Void = openNext(extensions: extensions)
        async let other: Void = openNext(extensions: extensions)
        _ = await (one, other)
    }
    private func openNext(extensions: MangaExtensionStore) async {
        while !Task.isCancelled, let id = arrived.first(where: { id in
            guard !opening.contains(id), case .found(let hit) = answers[id] else { return false }
            return !hit.opened
        }), let source = references[id] {
            opening.insert(id)
            await open(source, extensions: extensions)
            opening.remove(id)
        }
    }
    /// Its chapters, which also say more about whether it's the same series.
    private func open(_ source: MangaSourceReference, extensions: MangaExtensionStore) async {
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

/// Runs the search for as long as the series page is on screen, whichever tab is open. Draws nothing.
struct SeriesSourceSearch: View {
    @EnvironmentObject private var extensions: MangaExtensionStore
    @EnvironmentObject private var reading: MangaReadingStore
    @EnvironmentObject private var preferences: AppStore
    @ObservedObject var finder: SeriesSourceFinder
    let series: MangaBakaSeries
    private struct Key: Equatable { let place: SeriesSourceFinder.Place, versions: [String], attempt: Int }
    var body: some View {
        let sources = finder.place == .nowhere ? [] : finder.asked(SeriesSourceFinder.sources(extensions, reading, preferences))
        let blocked = finder.waiting(sources) == 0 ? sources.filter(finder.isBlocked) : []
        Color.clear.accessibilityHidden(true)
            .task(id: Key(place: finder.place, versions: sources.map { $0.id + ":" + extensions.searchRevision($0) }, attempt: finder.attempt)) {
                guard !sources.isEmpty else { return }
                await finder.look(for: series, in: sources, extensions: extensions, again: finder.attempt > 0)
            }
            .task(id: finder.hasUnopened) { if finder.hasUnopened { await finder.openFound(extensions: extensions) } }
            .onChange(of: blocked.map(\.id)) { _, _ in MangaAutoVerifier.shared.start(blocked, extensions: extensions) }
            .onDisappear { finder.stop() }
    }
}

/// Beside "Read" while another tab is open: the search goes on.
struct SeriesSourceSearchMark: View {
    @ObservedObject var finder: SeriesSourceFinder
    var body: some View {
        if !finder.asking.isEmpty { ProgressView().controlSize(.mini).accessibilityLabel("Still looking in your sources") }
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
    @ObservedObject private var verifier = MangaAutoVerifier.shared
    @ObservedObject var finder: SeriesSourceFinder
    let series: MangaBakaSeries
    /// Reads it from this source from now on.
    let read: (MangaTitleReference, [SourceMangaChapter]) async -> Void

    @State private var showsMissing = false
    /// The source whose other titles are shown.
    @State private var showsSimilar: String?
    @State private var verifying: MangaSourceReference?
    @State private var starting: String?

    init(finder: SeriesSourceFinder, series: MangaBakaSeries, read: @escaping (MangaTitleReference, [SourceMangaChapter]) async -> Void) {
        self.finder = finder; self.series = series; self.read = read
    }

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
        .sheet(item: $verifying) { source in
            // Saving the session changes the source's version, which looks in it again.
            MangaSourceSessionView(source: source, verifying: true, onContinue: {})
        }
    }

    private var sources: [MangaSourceReference] { SeriesSourceFinder.sources(extensions, reading, preferences) }
    private func choose(_ value: SeriesSourceFinder.Place) {
        showsMissing = false; showsSimilar = nil
        withAnimation(AppMotion.page(reduceMotion)) { finder.choose(value) }
    }

    // MARK: Pieces

    private func icons(_ sources: [MangaSourceReference]) -> some View {
        // One extension can have the same source in several languages.
        let names = Dictionary(grouping: sources, by: \.name).filter { $0.value.count > 1 }
        return HomeShelf(spacing: 6) {
            ForEach(sources) { source in
                let chosen = finder.place == .source(source.id)
                let name = names[source.name] == nil ? source.name : source.name + " " + source.language.uppercased()
                Button { choose(.source(source.id)) } label: {
                    VStack(spacing: 5) {
                        PhoneSourceIcon(source: source, size: 58, cornerRadius: 15).padding(4)
                            .overlay { RoundedRectangle(cornerRadius: 19, style: .continuous).strokeBorder(chosen ? Theme.accent : .clear, lineWidth: 2) }
                        Text(name)
                            .font(.footnote.weight(chosen ? .bold : .medium)).lineLimit(2, reservesSpace: true).multilineTextAlignment(.center)
                    }.frame(width: 80).contentShape(Rectangle())
                }.buttonStyle(.plain)
                    .accessibilityLabel(L("Look in \(source.name)") + ", " + MangaInstalledSourcesView.languageLabel(source.language))
                    .accessibilityAddTraits(chosen ? .isSelected : [])
                    .accessibilityIdentifier("mangabaka-read-source-" + source.sourceID)
            }
        }.environment(\.homeShelfInset, 20)
    }
    @ViewBuilder private func card(_ sources: [MangaSourceReference]) -> some View {
        switch finder.place {
        case .nowhere:
            HStack(spacing: 14) {
                Text("Not sure who has it?").font(.subheadline).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
                everywhere(sources, tint: Theme.accent)
            }.frame(minHeight: 76)
        case .source:
            if let source = finder.asked(sources).first { one(source, sources).padding(.vertical, 16) }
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
                    }.buttonStyle(.plain).disabled(starting != nil).accessibilityLabel(L("Read from \(source.name)")).accessibilityIdentifier("mangabaka-read-here")
                    if sources.count > 1 { everywhere(sources, tint: .primary, wide: true) }
                }
            }
        case .missing(let others):
            VStack(alignment: .leading, spacing: 12) {
                answer(source, others ? L("\(source.name) has similar names, but none looks like this series") : L("\(source.name) doesn't have it"))
                if others { shelf(finder.similarTitles(source)) }
                HStack(spacing: 8) {
                    NavigationLink(value: browse(source)) { pill(L("Search it yourself")) }.buttonStyle(.plain).accessibilityIdentifier("mangabaka-read-browse")
                    if sources.count > 1 { everywhere(sources, tint: Theme.accent, wide: true) }
                }
            }
        case .blocked:
            VStack(alignment: .leading, spacing: 12) {
                answer(source, L("\(source.name) wants to check that you're a person first"))
                verification(source)
            }
        case .failed(let error):
            VStack(alignment: .leading, spacing: 12) {
                answer(source, L("\(source.name) couldn't be searched"))
                Text(error).font(.footnote).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    Button { finder.tryAgain() } label: { pill(L("Try again")) }.buttonStyle(.plain)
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
        Label(MangaBakaPageText.why(hit.match), systemImage: hit.sure ? "checkmark" : "questionmark").font(.footnote.weight(.semibold))
            .foregroundStyle(hit.sure ? LinkStyle.tint : .orange).fixedSize(horizontal: false, vertical: true)
    }
    /// Every source while it is being asked: the ones that have it on top, then the ones
    /// with other titles, the ones at work, and folded away the ones without it.
    @ViewBuilder private func all(_ sources: [MangaSourceReference]) -> some View {
        let found = finder.found(sources), waiting = finder.waiting(sources), best = waiting == 0 ? finder.best(sources) : nil
        let others = sources.filter { finder.answers[$0.id] != nil && finder.hit($0) == nil }
        let similar = others.filter { !finder.similarTitles($0).isEmpty }, blocked = others.filter(finder.isBlocked)
        let shown = Set((similar + blocked).map(\.id)), missing = others.filter { !shown.contains($0.id) }
        let looking = sources.filter { finder.looking.contains($0.id) }
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    Text(summary(found: found.count, waiting: waiting, of: sources.count))
                        .font(.headline).monospacedDigit().contentTransition(.numericText()).frame(maxWidth: .infinity, alignment: .leading)
                    if waiting > 0 { Text(found.count == 1 ? "1 has it" : "\(found.count) have it").font(.subheadline).foregroundStyle(.secondary).monospacedDigit() }
                }
                if waiting > 0 { ProgressView(value: Double(sources.count - waiting), total: Double(max(1, sources.count))).tint(Theme.accent) }
            }.padding(.top, 16).padding(.bottom, 12).accessibilityElement(children: .combine).accessibilityIdentifier("mangabaka-read-summary")
            ForEach(found) { source in
                if let hit = finder.hit(source) { row(source, hit, best: found.count > 1 && best?.id == source.id) }
            }
            ForEach(similar) { alike($0) }
            ForEach(blocked) { stopped($0) }
            ForEach(looking) { atWork($0) }
            if waiting > looking.count {
                HomeLine()
                Text(looking.isEmpty ? "Getting ready…" : waiting - looking.count == 1 ? "1 more after these" : "\(waiting - looking.count) more after these")
                    .font(.subheadline).foregroundStyle(.secondary).monospacedDigit().frame(minHeight: 46)
            }
            if !missing.isEmpty {
                HomeLine()
                Button { withAnimation(AppMotion.page(reduceMotion)) { showsMissing.toggle() } } label: {
                    HStack {
                        Text(missing.count == 1 ? "Not found in 1 source" : "Not found in \(missing.count) sources").font(.subheadline).foregroundStyle(.secondary)
                        Spacer()
                        chevron(open: showsMissing)
                    }.frame(minHeight: 50).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityValue(showsMissing ? "Expanded" : "Collapsed").accessibilityIdentifier("mangabaka-read-missing")
                if showsMissing { ForEach(missing) { lost($0) } }
            }
        }.animation(AppMotion.page(reduceMotion), value: finder.answers.count).animation(AppMotion.page(reduceMotion), value: finder.looking)
    }
    private func chevron(open: Bool) -> some View {
        Image(systemName: "chevron.down").font(.footnote.weight(.semibold)).foregroundStyle(.secondary).rotationEffect(.degrees(open ? 180 : 0)).accessibilityHidden(true)
    }
    private func atWork(_ source: MangaSourceReference) -> some View {
        VStack(spacing: 0) {
            HomeLine()
            HStack(spacing: 13) {
                PhoneSourceIcon(source: source, size: 30, cornerRadius: 8).frame(width: 46)
                Text(source.name).font(.subheadline.weight(.medium)).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                Text("Looking…").font(.footnote).foregroundStyle(.secondary)
                ProgressView().controlSize(.small)
            }.frame(minHeight: 50).accessibilityElement(children: .combine).accessibilityIdentifier("mangabaka-read-at-work-" + source.sourceID)
        }.transition(.opacity)
    }
    /// It answered, only with other titles: they are one tap away, as one of them can be this series after all.
    private func alike(_ source: MangaSourceReference) -> some View {
        let titles = finder.similarTitles(source), open = showsSimilar == source.id
        return VStack(alignment: .leading, spacing: 0) {
            HomeLine()
            Button { withAnimation(AppMotion.page(reduceMotion)) { showsSimilar = open ? nil : source.id } } label: {
                HStack(spacing: 13) {
                    PhoneSourceIcon(source: source, size: 30, cornerRadius: 8).frame(width: 46)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(source.name).font(.subheadline.weight(.medium)).lineLimit(1)
                        Text(titles.count == 1 ? "Only another title" : "Only \(titles.count) other titles").font(.footnote).foregroundStyle(.secondary).monospacedDigit()
                    }.frame(maxWidth: .infinity, alignment: .leading)
                    chevron(open: open)
                }.frame(minHeight: 56).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityElement(children: .combine).accessibilityValue(open ? "Expanded" : "Collapsed").accessibilityIdentifier("mangabaka-read-similar-" + source.sourceID)
            if open { shelf(titles).padding(.top, 4).padding(.bottom, 14) }
        }.transition(.opacity)
    }
    private func shelf(_ titles: [MangaTitleReference]) -> some View {
        HomeShelf(spacing: 10) {
            ForEach(titles) { title in
                NavigationLink(value: MangaTitleRoute(title: title, linkingTo: account.sourceLinkTarget(for: series))) {
                    VStack(alignment: .leading, spacing: 5) {
                        MangaCover(title: title, width: 78).frame(width: 78, height: 114).clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        Text(title.manga.title).font(.caption).lineLimit(2, reservesSpace: true).multilineTextAlignment(.leading)
                    }.frame(width: 78, alignment: .leading).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityLabel(title.manga.title + ", " + title.source.name)
            }
        }.environment(\.homeShelfInset, 16)
    }
    private func stopped(_ source: MangaSourceReference) -> some View {
        VStack(spacing: 0) {
            HomeLine()
            HStack(spacing: 13) {
                PhoneSourceIcon(source: source, size: 30, cornerRadius: 8).frame(width: 46)
                VStack(alignment: .leading, spacing: 1) {
                    Text(source.name).font(.subheadline.weight(.medium)).lineLimit(1)
                    Text("Wants a security check first").font(.footnote).foregroundStyle(.secondary)
                }.frame(maxWidth: .infinity, alignment: .leading)
                verification(source, short: true)
            }.frame(minHeight: 56)
        }.transition(.opacity)
    }
    private func summary(found: Int, waiting: Int, of count: Int) -> String {
        if waiting > 0 { return L("Looked in \(count - waiting) of \(count) sources") }
        return found == 0 ? L("None of your sources has it") : L("Found in \(found) of your \(count) sources")
    }
    private func row(_ source: MangaSourceReference, _ hit: SeriesSourceFinder.Hit, best: Bool) -> some View {
        VStack(spacing: 0) {
            HomeLine()
            HStack(spacing: 13) {
                NavigationLink(value: MangaTitleRoute(title: hit.title, linkingTo: account.sourceLinkTarget(for: series))) {
                    HStack(spacing: 13) {
                        MangaCover(title: hit.title, width: 46).frame(width: 46, height: 68).clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                            .overlay(alignment: .bottomTrailing) {
                                PhoneSourceIcon(source: source, size: 22, cornerRadius: 6)
                                    .overlay { RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Theme.surface, lineWidth: 1.5) }.offset(x: 6, y: 5)
                            }.padding(.trailing, 3)
                        VStack(alignment: .leading, spacing: 2) {
                            // The mark goes under a name that would be cut off next to it.
                            ViewThatFits(in: .horizontal) {
                                HStack(spacing: 8) { sourceName(source); if best { bestMark } }
                                VStack(alignment: .leading, spacing: 3) { sourceName(source); if best { bestMark } }
                            }
                            // What it is called there says more than that the names match.
                            if hit.sure { Text(hit.title.manga.title).font(.footnote).lineLimit(1) } else { reason(hit) }
                            facts(hit)
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityHint("Opens this title in \(source.name)").accessibilityIdentifier("mangabaka-read-row-" + source.sourceID)
                Button { start(hit, source) } label: {
                    Group { if starting == source.id { ProgressView() } else { Text("Read") } }.font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accent)
                        .padding(.horizontal, 14).frame(minWidth: 62, minHeight: 36).background(Spotlight.panel, in: Capsule())
                        .frame(minHeight: 44).contentShape(Rectangle())
                }.buttonStyle(.plain).disabled(starting != nil).accessibilityLabel(L("Read from \(source.name)")).accessibilityIdentifier("mangabaka-read-from-" + source.sourceID)
            }.padding(.vertical, 12)
        }.transition(.opacity)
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
            case .failed: Text("Couldn't be searched").font(.footnote).foregroundStyle(.orange)
            default:
                NavigationLink(value: browse(source)) { Text("Search it").font(.footnote.weight(.semibold)).foregroundStyle(Theme.accent).frame(minHeight: 44).contentShape(Rectangle()) }
                    .buttonStyle(.plain).accessibilityLabel("Search \(source.name) yourself")
            }
        }.frame(minHeight: 48)
    }
    @ViewBuilder private func verification(_ source: MangaSourceReference, short: Bool = false) -> some View {
        if verifier.isChecking(source) {
            HStack(spacing: 8) { ProgressView().controlSize(.small); Text(short ? "Verifying…" : "Verifying \(source.name)…").font(.footnote).foregroundStyle(.secondary) }
                .accessibilityElement(children: .combine)
        } else if let digest = extensions.installed(source.extensionID)?.descriptor.sha256,
                  MangaRuntime.challengedPage(source: MangaRuntime.sessionKey(apkSHA256: digest, sourceID: source.sourceID)) != nil {
            Button("Verify", systemImage: "checkmark.shield") { verifying = source }.font(.subheadline).buttonStyle(.bordered).accessibilityLabel(L("Verify \(source.name)"))
        } else {
            // Some extensions draw their own check inside a search in front.
            NavigationLink(value: browse(source)) { Label("Verify", systemImage: "checkmark.shield").frame(minHeight: 44) }.font(.subheadline).accessibilityLabel(L("Verify \(source.name)"))
        }
    }
    private var noSources: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(extensions.unreadableState ? "Your installed sources could not be read." : "You have no sources yet. Add one to read this series here.")
                .font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            PageLink { MySourcesView(tab: .add) } label: { SpotlightChip(title: L("Add a source"), symbol: "plus") }.buttonStyle(.plain).accessibilityIdentifier("mangabaka-read-add-source")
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
