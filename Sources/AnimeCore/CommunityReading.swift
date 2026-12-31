import Foundation

/// The conversations kept under Saved, and how many replies each conversation
/// had when it was last open, so that new ones can be counted.
public struct CommunityReading: Codable, Equatable, Sendable {
    public static let storageKey = "community.reading.v1"
    private struct Seen: Codable, Equatable, Sendable { let id: Int; let replies: Int }
    /// Newest first, without the messages themselves.
    public private(set) var saved: [CommunityThread] = []
    private var seen: [Seen] = []
    public init() {}
    public init(saved text: String) {
        self = (try? JSONDecoder().decode(Self.self, from: Data(text.utf8))) ?? Self()
    }
    public var text: String { (try? JSONEncoder().encode(self)).flatMap { String(data: $0, encoding: .utf8) } ?? "" }

    public func isSaved(_ thread: CommunityThread) -> Bool { saved.contains { $0.id == thread.id } }
    /// Replies written since it was last open. A conversation never opened has none.
    public func newReplies(_ thread: CommunityThread) -> Int {
        guard let last = seen.first(where: { $0.id == thread.threadID }), let count = thread.commentCount else { return 0 }
        return max(0, count - last.replies)
    }
    public mutating func toggleSaved(_ thread: CommunityThread) {
        if isSaved(thread) { saved.removeAll { $0.id == thread.id }; return }
        saved.insert(thread.withoutBody, at: 0)
        if saved.count > 200 { saved.removeLast(saved.count - 200) }
        if !seen.contains(where: { $0.id == thread.threadID }) { note(thread.threadID, replies: thread.commentCount ?? 0) }
    }
    /// It was opened and had this many replies.
    public mutating func markSeen(_ thread: CommunityThread, replies: Int?) {
        guard let replies = replies ?? thread.commentCount else { return }
        note(thread.threadID, replies: replies)
        update([thread.withReplies(replies)])
    }
    /// What AniList says about saved conversations now.
    public mutating func update(_ threads: [CommunityThread]) {
        let fresh = Dictionary(threads.map { ($0.id, $0.withoutBody) }, uniquingKeysWith: { first, _ in first })
        saved = saved.map { fresh[$0.id] ?? $0 }
    }
    private mutating func note(_ id: Int, replies: Int) {
        seen.removeAll { $0.id == id }
        seen.insert(Seen(id: id, replies: replies), at: 0)
        if seen.count > 400 { seen.removeLast(seen.count - 400) }
    }
}

extension CommunityThread {
    var withoutBody: CommunityThread { copy(replies: commentCount) }
    func withReplies(_ count: Int) -> CommunityThread { copy(replies: count) }
    private func copy(replies: Int?) -> CommunityThread {
        CommunityThread(source: source, threadID: threadID, title: title, author: author, activityAt: activityAt, commentCount: replies, media: media, url: url)
    }
    /// How many episodes are left to watch before this conversation can be read
    /// without spoilers, or nothing when the episode isn't known.
    public func episodesToWatch(progress: [Int: Int]) -> Int? {
        guard let episode, let watched = media.filter({ $0.type == "ANIME" }).map({ progress[$0.id] ?? 0 }).min() else { return nil }
        return max(0, episode - watched)
    }
}

/// Conversations to read now, and those about episodes still to watch.
public struct CommunityFeedParts: Equatable, Sendable {
    public let ready: [CommunityThread]
    public let watchFirst: [CommunityThread]
    public init(_ threads: [CommunityThread], progress: [Int: Int]) {
        ready = threads.filter { !$0.hidesPreview(progress: progress) }
        watchFirst = threads.filter { $0.hidesPreview(progress: progress) }
    }
}

public enum CommunityHighlight {
    /// The most liked comment that says something and hides nothing.
    public static func best(_ comments: [CommunityComment]) -> CommunityComment? {
        comments.filter { comment in
            let pieces = CommunityText.segments(comment.body)
            guard !pieces.contains(where: { if case .spoiler = $0 { return true }; return false }) else { return false }
            return CommunityText.preview(comment.body).count >= 12 && comment.body != L("[Comment unavailable]")
        }.enumerated().max { ($0.element.score ?? 0, -$0.offset) < ($1.element.score ?? 0, -$1.offset) }?.element
    }
}
