import Foundation

/// The dub releases and dates by show, so a cover finds its own without going
/// through all of them. Every cover asks while the page scrolls, and the lists
/// hold thousands of episodes. The answers are the ones `LibraryDubProgress`
/// gives for the whole snapshot.
public struct DubLookup: Sendable {
    private let index: DubIndex?
    private var historyByID: [Int: [RawDubFeedItem]] = [:]
    private var historyByMAL: [Int: [RawDubFeedItem]] = [:]
    private var upcomingByID: [Int: [RawDubItem]] = [:]
    private var upcomingByMAL: [Int: [RawDubItem]] = [:]
    private let hasSnapshot: Bool

    public init(snapshot: DubSnapshot?, index: DubIndex?) {
        self.index = index; hasSnapshot = snapshot != nil
        for item in snapshot?.history ?? [] {
            historyByID[item.id, default: []].append(item)
            if let mal = item.idMal { historyByMAL[mal, default: []].append(item) }
        }
        for item in snapshot?.upcoming ?? [] {
            guard let media = item.media?.media else { continue }
            upcomingByID[media.id, default: []].append(item)
            if let mal = media.idMal { upcomingByMAL[mal, default: []].append(item) }
        }
    }
    /// What this show has, in the snapshot's own rules. One that is listed under
    /// another AniList ID is found by its MyAnimeList ID.
    private func snapshot(for anime: Anime) -> DubSnapshot {
        var history = historyByID[anime.id] ?? [], upcoming = upcomingByID[anime.id] ?? []
        if let mal = anime.idMal {
            history += (historyByMAL[mal] ?? []).filter { $0.id != anime.id }
            upcoming += (upcomingByMAL[mal] ?? []).filter { $0.media?.media?.id != anime.id }
        }
        return DubSnapshot(upcoming: upcoming, history: history)
    }
    public func progress(for anime: Anime, now: Date = Date()) -> LibraryDubProgress {
        LibraryDubProgress(anime: anime, snapshot: hasSnapshot ? snapshot(for: anime) : nil, index: index, now: now)
    }
}
