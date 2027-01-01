#if DEBUG
import Foundation
import AnimeCore

/// Made-up conversations for UI tests, on top of the made-up library. Likes and
/// replies change them, so a test sees what AniList would answer.
enum CommunityPreview {
    static var active: Bool { ProcessInfo.processInfo.arguments.contains("--ui-community-preview") }
    static func resetIfNeeded() {
        guard active, !ProcessInfo.processInfo.arguments.contains("--ui-community-keep-state") else { return }
        UserDefaults.standard.removeObject(forKey: CommunityReading.storageKey)
    }
}

actor CommunityPreviewState {
    static let shared = CommunityPreviewState()
    private(set) var liked = Set<Int>()
    private(set) var replies: [(id: Int, parent: Int?, text: String)] = []
    func toggle(_ id: Int) -> Bool { if liked.remove(id) != nil { return false }; liked.insert(id); return true }
    func add(_ text: String, parent: Int?) -> Int { replies.append((8_000 + replies.count, parent, text)); return replies[replies.count - 1].id }
}

struct CommunityPreviewTransport: HTTPTransport {
    private static let now = Int(Date().timeIntervalSince1970)
    /// Thread, title, show, replies, minutes ago.
    private static let talks: [(Int, String, Int, Int, Int)] = ShowcasePreview.active ? showcase : [
        (7101, "Phase 2 tracked title - Episode 8 Discussion", 1, 41, 12), (7102, "The best song so far", 1, 9, 90),
        (7103, "Phase 2 tracked title - Episode 11 Discussion", 1, 88, 5), (7104, "Phase 2 title 990101 - Episode 4 Discussion", 990101, 23, 200),
        (7105, "Phase 2 title 990101 - Episode 6 Discussion", 990101, 64, 30)]
    /// The same conversations about the showcase's own shows.
    private static let showcase: [(Int, String, Int, Int, Int)] = {
        func talk(_ id: Int, _ show: Int, _ ahead: Int, _ replies: Int, _ minutes: Int) -> (Int, String, Int, Int, Int) {
            let media = ShowcasePreview.media(show)
            return (id, "\(ShowcasePreview.name(media)) - Episode \(max(ShowcasePreview.watched(show) + ahead, 1)) Discussion", media["id"] as? Int ?? 0, replies, minutes)
        }
        return [talk(7101, 0, 0, 214, 12), talk(7102, 1, 0, 97, 90), talk(7103, 2, 0, 63, 25), talk(7104, 3, 0, 41, 200), talk(7105, 4, 1, 88, 5)]
    }()
    private static func thread(_ talk: (Int, String, Int, Int, Int)) -> [String: Any] {
        ["id": talk.0, "title": talk.1, "body": "<p>A made-up conversation.</p>", "replyCount": talk.3, "repliedAt": now - talk.4 * 60, "createdAt": now - 90_000,
         "user": ["name": "ren"], "mediaCategories": [media(talk.2)]]
    }
    private static func media(_ id: Int) -> [String: Any] {
        var show = ShowcasePreview.library.compactMap { $0["media"] as? [String: Any] }.first { $0["id"] as? Int == id } ?? PhaseTwoPreviewTransport.media(id)
        show["type"] = "ANIME"; show["isAdult"] = false
        return show
    }
    private static func comment(_ id: Int, _ author: String, _ text: String, likes: Int, liked: Bool, children: [[String: Any]] = []) -> [String: Any] {
        ["id": id, "comment": text, "likeCount": likes + (liked ? 1 : 0), "isLiked": liked, "createdAt": now - id, "user": ["name": author], "childComments": children]
    }
    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let body = try JSONSerialization.jsonObject(with: request.httpBody ?? Data()) as? [String: Any]
        let query = body?["query"] as? String ?? "", variables = body?["variables"] as? [String: Any] ?? [:]
        let state = CommunityPreviewState.shared, none: [String: Any] = ["hasNextPage": false]
        let payload: [String: Any]
        if query.contains("query CommunityShows") {
            // Each show is asked for under its own name in one request.
            let shows = query.components(separatedBy: "mediaCategoryId: ").dropFirst().compactMap { Int($0.prefix { $0.isNumber }) }
            var pages: [String: Any] = [:]
            for (index, show) in shows.enumerated() { pages["s\(index)"] = ["pageInfo": none, "threads": Self.talks.filter { $0.2 == show }.map(Self.thread)] as [String: Any] }
            payload = pages
        } else if query.contains("query CommunityThreads") {
            let words = (variables["search"] as? String ?? "").lowercased()
            payload = ["Page": ["pageInfo": none, "threads": Self.talks.filter { $0.1.lowercased().contains(words) }.map(Self.thread)] as [String: Any]]
        } else if query.contains("query CommunitySaved") {
            let ids = variables["ids"] as? [Int] ?? []
            payload = ["Page": ["threads": Self.talks.filter { ids.contains($0.0) }.map { talk in Self.thread((talk.0, talk.1, talk.2, talk.3 + 3, 1)) }] as [String: Any]]
        } else if query.contains("query CommunityHighlights") {
            var pages: [String: Any] = [:]
            for talk in Self.talks { pages["t\(talk.0)"] = ["threadComments": [Self.comment(1, "mio", ShowcasePreview.active ? "That last scene was worth the wait." : "The rain on the harbor was worth the wait.", likes: 30, liked: false)]] as [String: Any] }
            payload = pages
        } else if query.contains("query CommunityComments") {
            let id = variables["id"] as? Int ?? 7101, liked = await state.liked, own = await state.replies
            guard let talk = Self.talks.first(where: { $0.0 == id }) else { throw ServiceError.invalidResponse }
            var thread = Self.thread(talk); thread["likeCount"] = 12; thread["isLiked"] = liked.contains(id); thread["isLocked"] = false
            let answers = [Self.comment(202, "sol", "Same here.", likes: 2, liked: liked.contains(202))]
                + own.filter { $0.parent == 201 }.map { Self.comment($0.id, "you", $0.text, likes: 0, liked: false) }
            let comments = [Self.comment(201, "mio", ShowcasePreview.active ? "That last scene was worth the wait. ~!And that reveal!!~" : "The rain on the harbor was worth the wait. ~!The letter was hers.!~", likes: 30, liked: liked.contains(201), children: answers),
                            Self.comment(203, "ada", "The music carried this one.", likes: 4, liked: liked.contains(203))]
                + own.filter { $0.parent == nil }.map { Self.comment($0.id, "you", $0.text, likes: 0, liked: false) }
            payload = ["Thread": thread, "Page": ["pageInfo": none, "threadComments": comments] as [String: Any]]
        } else if query.contains("mutation ToggleLike") {
            let id = variables["id"] as? Int ?? 0, liked = await state.toggle(id)
            payload = ["ToggleLikeV2": ["likeCount": (id == 201 ? 30 : 4) + (liked ? 1 : 0), "isLiked": liked] as [String: Any]]
        } else if query.contains("mutation SaveReply") {
            let text = variables["comment"] as? String ?? "", id = await state.add(text, parent: variables["parent"] as? Int)
            payload = ["SaveThreadComment": Self.comment(id, "you", text, likes: 0, liked: false)]
        } else { return try await PhaseTwoPreviewTransport().data(for: request) }
        guard let url = request.url, let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil) else { throw ServiceError.invalidResponse }
        return (try JSONSerialization.data(withJSONObject: ["data": payload]), response)
    }
}
#endif
