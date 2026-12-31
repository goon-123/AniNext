import SwiftUI
import AnimeCore
import CryptoKit

/// Two saved series that may be one series, with what suggests it.
struct SeriesMatchPair: Identifiable {
    let first: MangaLibraryEntry
    let second: MangaLibraryEntry
    let match: SeriesMatch
    var id: String { [first.id, second.id].sorted().joined(separator: ":") }
}

/// What the device knows about saved series, to suggest which are one series:
/// catalog entries (looked up slowly, at most one every few seconds, and
/// cached for a week), alternative titles and authors from the sources, and
/// fingerprints of covers already kept on the device. Matching runs off the
/// main thread; nothing is linked without the person's confirmation.
@MainActor
final class SavedCatalog: ObservableObject {
    struct Item: Equatable, Sendable {
        let title: MangaTitleReference
        let link: MangaSourceLinkTarget?
        var id: String { title.id }
        var name: String { title.manga.title }
    }
    private struct Cache: Codable, Sendable {
        let identity: SavedIdentity
        let expires: Date
    }
    private static let dismissals = "savedSeries.ignoredPairs"
    @Published private(set) var identities: [String: SavedIdentity] = [:]
    /// Saved series that may be one series, best first.
    @Published private(set) var matches: [SeriesMatch] = []
    @Published var warning: String?
    /// The series bar has a sheet up, which an alert would close.
    @Published var barSheetOpen = false
    private var ignored = Set(UserDefaults.standard.stringArray(forKey: dismissals) ?? [])
    private var pendingWarnings = Set<String>()
    /// Record ID → linked series ID. Sources of one series are never duplicates of each other.
    private var series: [String: String] = [:]
    private var items: [Item] = []
    private var covers: [String: UInt64] = [:]
    private(set) var fingerprints: [String: SeriesFingerprint] = [:]
    private var matching: Task<Void, Never>?

    func saved(_ id: String) { pendingWarnings.insert(id) }
    /// The person linked or unlinked these themselves, so they know what they have.
    func settled(_ ids: [String]) { pendingWarnings.subtract(ids) }

    /// The fingerprint of a saved title's kept cover, when it has one.
    func cover(of id: String) -> UInt64? { covers[id] }

    /// "Not the same series": every pair of their sources stays apart.
    func ignore(_ pair: SeriesMatchPair) {
        for a in pair.first.memberIDs {
            for b in pair.second.memberIDs { ignored.insert(min(a, b) + ":" + max(a, b)) }
        }
        UserDefaults.standard.set(Array(ignored), forKey: Self.dismissals)
        let gone = Set(pair.first.memberIDs + pair.second.memberIDs)
        matches.removeAll { gone.contains($0.first) && gone.contains($0.second) }
    }

    /// Series-level pairs among `entries`: the best match between any of their sources.
    func pairs(in entries: [MangaLibraryEntry]) -> [SeriesMatchPair] {
        let byMember = Dictionary(entries.flatMap { entry in entry.memberIDs.map { ($0, entry) } }, uniquingKeysWith: { first, _ in first })
        var seen = Set<String>()
        var pairs: [SeriesMatchPair] = []
        for match in matches {
            guard let a = byMember[match.first], let b = byMember[match.second], a.id != b.id else { continue }
            let pair = SeriesMatchPair(first: a, second: b, match: match)
            if seen.insert(pair.id).inserted { pairs.append(pair) }
        }
        return pairs
    }

    /// Saved series that look like `title`, best first, for the person to confirm.
    func matches(for title: MangaTitleReference, cover: UInt64?, among entries: [MangaLibraryEntry]) -> [(entry: MangaLibraryEntry, match: SeriesMatch)] {
        let wanted = SeriesFingerprint(title: title, identity: identities[title.id], cover: cover ?? covers[title.id])
        let candidates = entries.filter { !$0.contains(title.id) }
        let byMember = Dictionary(candidates.flatMap { entry in entry.memberIDs.map { ($0, entry) } }, uniquingKeysWith: { first, _ in first })
        let others = candidates.flatMap(\.sources).map { record in
            fingerprints[record.id] ?? SeriesFingerprint(record: record, identity: identities[record.id], cover: covers[record.id])
        }
        var seen = Set<String>()
        var found: [(entry: MangaLibraryEntry, match: SeriesMatch)] = []
        for match in SeriesMatcher.matches(for: wanted, among: others) {
            guard let entry = byMember[match.other(than: title.id)], seen.insert(entry.id).inserted else { continue }
            found.append((entry, match))
        }
        return found
    }

    func check(_ items: [Item], linked: [String: String] = [:], filter: MangaBakaContentFilter, api: MangaBakaClient) async {
        series = linked
        self.items = items
        let known = await Task.detached(priority: .utility) { Self.lookedUp(items, filter: filter.saved) }.value
        guard !Task.isCancelled else { return }
        let missing = known.missing
        identities = known.values
        covers = await CoverFingerprints.shared.known(items.map(\.id))
        await rebuild()

        // Covers already on the device, a batch at a time.
        var titles = items.map(\.title)[...]
        while !Task.isCancelled, !titles.isEmpty {
            let batch = await CoverFingerprints.shared.compute(titles)
            guard batch.examined > 0 else { break }
            titles = titles.dropFirst(batch.examined)
            guard !batch.hashes.isEmpty else { continue }
            covers.merge(batch.hashes) { _, new in new }
            await rebuild()
        }

        #if DEBUG
        if MangaReaderPreview.active { return }
        #endif
        for (item, key) in missing {
            do {
                try await Task.sleep(for: .seconds(3))
                let result: MangaBakaSeries?
                if let link = item.link {
                    result = try await api.details(id: link.seriesID)
                } else {
                    guard !SavedIdentity.normalize(item.name).isEmpty else { continue }
                    // Release notes in a title ("(Official)", "RAW") would find nothing.
                    let name = SeriesTitleCleaner.clean(item.name)
                    let page = try await api.browse(MangaBakaQuery(text: name), limit: 100, contentFilter: filter)
                    result = SavedIdentity.uniqueMatch(item.name, results: page) ?? SavedIdentity.uniqueMatch(name, results: page)
                }
                try Task.checkCancellation()
                let visible = result.flatMap { $0.isVisible(contentFilter: filter) ? $0 : nil }
                let identity = SavedIdentity(title: item.name, link: item.link, series: visible)
                let cache = Cache(identity: identity, expires: Date().addingTimeInterval(visible == nil ? 86400 : 604800))
                UserDefaults.standard.set(try JSONEncoder().encode(cache), forKey: key)
                identities[item.id] = identity
                fingerprints[item.id] = SeriesFingerprint(title: item.title, identity: identity, cover: covers[item.id])
                rematch()
            } catch is CancellationError { return }
            catch MangaBakaError.rateLimited(let seconds) {
                try? await Task.sleep(for: .seconds(max(3, seconds)))
            } catch { continue }
        }
    }

    /// What earlier launches found for each title, and what still has to be looked up.
    private nonisolated static func lookedUp(_ items: [Item], filter: String) -> (values: [String: SavedIdentity], missing: [(Item, String)]) {
        var values: [String: SavedIdentity] = [:], missing: [(Item, String)] = []
        for item in items {
            let keyParts = [item.id, item.name, item.link?.id ?? "", filter]
            let digest = SHA256.hash(data: Data(keyParts.joined(separator: "\u{0}").utf8))
            let key = "savedSeries.lookup." + Data(digest).base64EncodedString()
            let cached = UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(Cache.self, from: $0) }
            values[item.id] = cached?.identity ?? SavedIdentity(title: item.name, link: item.link)
            if (cached?.expires ?? .distantPast) <= Date() { missing.append((item, key)) }
        }
        return (values, missing)
    }
    private func rebuild() async {
        let items = items, identities = identities, covers = covers
        let prints = await Task.detached(priority: .utility) {
            Dictionary(items.map { item in
                (item.id, SeriesFingerprint(title: item.title, identity: identities[item.id], cover: covers[item.id]))
            }, uniquingKeysWith: { first, _ in first })
        }.value
        guard !Task.isCancelled else { return }
        fingerprints = prints
        rematch()
    }

    /// Finds pairs off the main thread; a newer request replaces an older one.
    private func rematch() {
        let prints = Array(fingerprints.values), group = series, ignored = ignored
        matching?.cancel()
        matching = Task { [weak self] in
            let found = await Task.detached(priority: .utility) {
                SeriesMatcher.matches(prints, group: group, ignored: ignored)
            }.value
            guard !Task.isCancelled, let self else { return }
            self.matches = found
            self.warnAboutNewSaves()
        }
    }

    /// A series saved just now that is likely a saved series already.
    private func warnAboutNewSaves() {
        guard !pendingWarnings.isEmpty else { return }
        for match in matches where match.confidence >= .likely {
            guard let id = [match.first, match.second].first(where: pendingWarnings.contains) else { continue }
            pendingWarnings.remove(id)
            let name = items.first { $0.id == id }?.name ?? L("This series")
            warning = L("“\(name)” looks like another saved series. Both are saved. Review them in My Library → Local → Possible duplicates.")
            return
        }
    }
}

struct SavedCatalogWorker: View {
    @EnvironmentObject private var reading: MangaReadingStore
    @EnvironmentObject private var links: MangaSourceLinkStore
    @EnvironmentObject private var account: MangaBakaStore
    @EnvironmentObject private var preferences: AppStore
    @Environment(\.scenePhase) private var phase
    /// What the lists are made from. They are only put together when it changed:
    /// this view is asked for every change of four stores.
    private struct Input: Equatable {
        let reading: Int
        let links: Int
        let account: String?
        let filter: MangaBakaContentFilter
        let active: Bool
    }
    private struct Work: Equatable {
        let items: [SavedCatalog.Item]
        let linked: [String: String]
        let filter: MangaBakaContentFilter
    }
    /// The last one gone through to its end.
    @State private var done: Work?
    var body: some View {
        let input = Input(reading: reading.version, links: links.version, account: account.connected ? account.profile?.id : nil,
                          filter: preferences.mangaBakaContent, active: phase == .active && !reading.loading && !links.loading)
        Color.clear.task(id: input, priority: .background) {
            guard input.active else { return }
            // Several changes in a row are one.
            do { try await Task.sleep(for: .seconds(1)) } catch { return }
            let state = reading.state, linked = links.state, account = account
            let work = await Task.detached(priority: .utility) { Self.work(state, linked, account: input.account, filter: input.filter) }.value
            guard !Task.isCancelled, work != done else { return }
            await reading.catalog.check(work.items, linked: work.linked, filter: input.filter, api: account.api)
            if !Task.isCancelled { done = work }
        }
    }
    private nonisolated static func work(_ reading: MangaReadingState, _ links: MangaSourceLinkState, account: String?, filter: MangaBakaContentFilter) -> Work {
        let byTitle = Dictionary(links.links.values.filter { $0.library.accountID == account }
            .map { ($0.title.id, $0) }, uniquingKeysWith: { $0.updatedAt > $1.updatedAt ? $0 : $1 })
        let items = reading.records.filter { $0.saved && (filter.allowsMatureSources || !$0.title.source.adult) }
            .map { SavedCatalog.Item(title: $0.title, link: byTitle[$0.id]?.library) }
        // Sources of one series: never reported as duplicates of each other.
        let linked = Dictionary(reading.linkedGroups.flatMap { group in group.members.map { ($0, group.id) } },
                                uniquingKeysWith: { first, _ in first })
        return Work(items: items, linked: linked, filter: filter)
    }
}
