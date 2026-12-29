import SwiftUI
import AnimeCore

/// Keeps every cover in the person's AniList and MangaBaka libraries, and of
/// their saved series, on the device, not only the ones already scrolled past.
/// Covers already kept cost nothing; new ones download a few at a time, and
/// only off cellular and Low Data Mode. Once a week, on the same networks,
/// kept library covers are checked for a new picture: an unchanged cover costs
/// a short reply, and a cover that cannot be checked keeps its picture.
struct LibraryCoverKeeper: ViewModifier {
    @ObservedObject var anime: AppStore
    @ObservedObject var reading: MangaBakaStore
    @ObservedObject var saved: MangaReadingStore
    let extensions: MangaExtensionStore
    let enabled: Bool
    /// Saved source covers load through their extension; a launch keeps at most
    /// this many, so a large library catches up over a few launches.
    private static let savedPerLaunch = 60

    /// The libraries, by their versions: this view is asked for every change of
    /// three stores, and putting the lists together each time cost a frame.
    private struct Library: Equatable { let anime: Int?, reading: Int? }
    private struct Saved: Equatable { let version: Int, loading: Bool, sources: Int }
    /// What was last gone through to the end, so a change of something else does nothing.
    @MainActor private final class Done { var covers: [URL] = []; var titles: [String] = [] }
    @State private var done = Done()

    func body(content: Content) -> some View {
        let library = enabled ? Library(anime: anime.isSignedIn ? anime.entriesVersion : nil, reading: reading.connected ? reading.libraryVersion : nil) : nil
        let titles = enabled ? Saved(version: saved.version, loading: saved.loading, sources: extensions.version) : nil
        content.task(id: library) {
            guard let library else { return }
            // Let the first screen finish loading before background downloads.
            do { try await Task.sleep(for: .seconds(4)) } catch { return }
            let shows = library.anime == nil ? [] : anime.entries, books = library.reading == nil ? [] : reading.library
            let wanted = await Task.detached(priority: .utility) { Self.covers(shows, books) }.value
            guard !wanted.isEmpty, wanted != done.covers, !Task.isCancelled, await LibraryNetwork.unmetered() else { return }
            await ArtworkPipeline.shared.keep(wanted)
            guard !Task.isCancelled else { return }
            let changed = await ArtworkPipeline.shared.revalidate(wanted, olderThan: 7 * 86_400)
            ArtworkRevisions.shared.changed(changed)
            if !Task.isCancelled { done.covers = wanted }
        }
        .task(id: titles) {
            guard let titles, !titles.loading else { return }
            // After the library covers, and only while the app is otherwise quiet.
            do { try await Task.sleep(for: .seconds(10)) } catch { return }
            let state = saved.state
            let listed = await Task.detached(priority: .utility) { Self.titles(state) }.value
            let found = listed.filter { extensions.canRead($0) }
            let ids = found.map(\.id)
            guard !found.isEmpty, ids != done.titles, !Task.isCancelled, await LibraryNetwork.unmetered() else { return }
            await Self.keepSaved(found, extensions: extensions)
            if !Task.isCancelled { done.titles = ids }
        }
    }
    private nonisolated static func covers(_ anime: [LibraryEntry], _ reading: [MangaBakaLibraryEntry]) -> [URL] {
        var seen = Set<URL>()
        return (anime.compactMap { $0.media?.coverURL } + reading.compactMap { $0.series?.coverURL }).filter { seen.insert($0).inserted }
    }
    /// Saved series, grouped by source so each extension is started once.
    private nonisolated static func titles(_ state: MangaReadingState) -> [MangaTitleReference] {
        state.records.filter { $0.saved && !$0.title.manga.thumbnailURL.isEmpty }
            .map(\.title).sorted { $0.source.id == $1.source.id ? $0.id < $1.id : $0.source.id < $1.source.id }
    }

    /// Two covers at a time, quietly: a source that needs website verification
    /// or is offline is skipped and tried on a later launch.
    private static func keepSaved(_ titles: [MangaTitleReference], extensions: MangaExtensionStore) async {
        var missing: [(MangaTitleReference, SourceCoverStore, SourceMangaImage)] = []
        for title in titles {
            guard !Task.isCancelled, missing.count < savedPerLaunch else { break }
            let address = title.coverAddress
            guard !address.isEmpty else { continue }
            let cover = SourceCoverStore(source: title.source.id, title: title.manga.url, address: address)
            if await !cover.isKept() { missing.append((title, cover, SourceMangaImage(index: 0, imageURL: address))) }
        }
        var pending = missing[...]
        await withTaskGroup(of: Void.self) { group in
            func next() -> (@Sendable () async -> Void)? {
                guard let (title, cover, image) = pending.popFirst() else { return nil }
                let source = title.source
                return { _ = try? await cover.load(keep: true) { try await extensions.coverData(source, image: image) } }
            }
            for _ in 0..<2 { if let work = next() { group.addTask(operation: work) } }
            while await group.next() != nil {
                guard !Task.isCancelled, let work = next() else { continue }
                group.addTask(operation: work)
            }
        }
    }
}

extension View {
    func keepsLibraryCovers(anime: AppStore, reading: MangaBakaStore, saved: MangaReadingStore, extensions: MangaExtensionStore, enabled: Bool) -> some View {
        modifier(LibraryCoverKeeper(anime: anime, reading: reading, saved: saved, extensions: extensions, enabled: enabled))
    }
}
