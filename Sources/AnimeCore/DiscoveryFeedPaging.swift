import Foundation

extension MangaBakaQuery {
    /// "Rising in libraries" and "Hidden gems" are one short selection by
    /// MangaBaka, without a second page. What comes after it: a list of the
    /// same kind that goes on. Nil for every other list, which has pages.
    public var onward: MangaBakaQuery? {
        guard isSelection else { return nil }
        var next = self
        next.shelf = shelf == .rising ? .trending : .topRated
        return next
    }
    /// MangaBaka answers this with one selection of at most 20 series.
    public var isSelection: Bool { discoveryPath != nil }
}

/// Where an open feed is in MangaBaka's lists: its own pages, then, after a
/// short selection, the list that follows it.
public struct DiscoveryFeedPaging: Equatable, Sendable {
    public struct Step: Equatable, Sendable {
        public let query: MangaBakaQuery
        public let page: Int
        /// From the list that follows the feed's own.
        public let onward: Bool
    }
    /// Pages in a row that may bring nothing to show before the person is asked.
    public static let emptyPages = 5
    /// The last page that is there. The first comes with the feed itself.
    public private(set) var page = 1
    public private(set) var onward = false
    /// MangaBaka has nothing more.
    public private(set) var ended = false
    public init() {}

    /// What to ask for next.
    public func next(_ query: MangaBakaQuery) -> Step? {
        guard !ended else { return nil }
        if onward { return query.onward.map { Step(query: $0, page: page + 1, onward: true) } }
        if let next = query.onward { return Step(query: next, page: 1, onward: true) }
        return Step(query: query, page: page + 1, onward: false)
    }
    /// A step came in.
    public mutating func took(_ step: Step, count: Int, hasNext: Bool) {
        page = step.page; onward = step.onward
        ended = !hasNext || count == 0
    }
    /// Goes up with every page, for the end of the list to notice.
    public var cursor: String { (onward ? "onward-" : "") + "\(page)" }
}
