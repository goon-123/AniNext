import Foundation

/// What a website's page shows, glanced at while its security check runs.
public enum MangaWebsiteCheckState: String, Equatable, Sendable {
    case loading, challenge, blocked, clear
}

/// Decides, glance by glance, how a website's own security check went in a
/// browser nobody is touching. Many checks look at the browser and let it
/// through by themselves; one that asks for a tap or a puzzle is left to the
/// person. Nothing here answers a check.
public struct MangaWebsiteCheckWatch: Equatable, Sendable {
    public enum Verdict: Equatable, Sendable {
        case waiting
        /// The check is gone, or the website opened without one.
        case passed
        /// It wants the person, or the website refused the connection.
        case needsPerson
    }
    /// Seconds between glances: a check that lets the browser through is
    /// noticed right away.
    public static let interval = 0.25
    /// Glances at an unfinished check before it's the person's: 15 seconds.
    static let patience = 60
    /// Glances altogether, a slow website included: half a minute.
    static let limit = 120
    /// Glances at the website itself before it counts, after a check (a second,
    /// as one check can follow another) and without one (long enough for a
    /// check to show up first).
    static let settled = (check: 4, noCheck: 7)
    private var glances = 0, challenges = 0, blocks = 0, clears = 0
    private var sawCheck = false
    public init() {}

    /// `cleared`: the website has handed out a new pass (`cf_clearance`).
    public mutating func read(_ state: MangaWebsiteCheckState, cleared: Bool = false) -> Verdict {
        glances += 1
        switch state {
        case .loading: break
        case .challenge: sawCheck = true; challenges += 1; blocks = 0; clears = 0
        case .blocked: blocks += 1; clears = 0
        case .clear: clears += 1; blocks = 0
        }
        if cleared && state != .blocked { return .passed }
        if clears >= (sawCheck ? Self.settled.check : Self.settled.noCheck) { return .passed }
        if blocks >= 8 || challenges >= Self.patience || glances >= Self.limit { return .needsPerson }
        return .waiting
    }
}

/// Watches a page a source reads behind the app. An extension asks a page over
/// and over whether it is done; one that sits on the website's check, or does
/// nothing at all, kept its source waiting for two minutes.
public struct SourcePageWatch: Equatable, Sendable {
    public enum Verdict: Equatable, Sendable {
        case waiting
        /// It stays on the website's check, which wants the person.
        case check
        /// Nothing happens on it.
        case stalled
    }
    /// Seconds a check gets to let the browser through by itself.
    public static let checkPatience = 12.0
    /// Seconds without any sign of life.
    public static let patience = 45.0
    /// The most one look counts for: the app may have been away in between.
    static let longestLook = 2.0
    private var held = 0.0, still = 0.0
    public init() {}

    /// `seconds` since the last look; `onCheck`: the page is the website's
    /// check; `moved`: something loaded or changed since.
    public mutating func look(after seconds: Double, onCheck: Bool, moved: Bool) -> Verdict {
        let seconds = min(max(0, seconds), Self.longestLook)
        held = onCheck ? held + seconds : 0
        still = moved ? 0 : still + seconds
        if held >= Self.checkPatience { return .check }
        return still >= Self.patience ? .stalled : .waiting
    }
}

/// One website to check, for every source on it.
public struct MangaWebsiteVisit: Equatable, Sendable {
    public struct Source: Equatable, Sendable {
        public let id: String
        /// The key its requests keep cookies under.
        public let key: String
        public let page: URL
        public init(id: String, key: String, page: URL) { self.id = id; self.key = key; self.page = page }
    }
    public let host: String
    public private(set) var sources: [Source]
    public var page: URL { sources[0].page }

    /// Groups sources by website, in order, so sources in several languages
    /// on one website need one visit.
    public static func plan(_ sources: [Source]) -> [MangaWebsiteVisit] {
        var visits: [MangaWebsiteVisit] = []
        for source in sources {
            guard let host = site(source.page) else { continue }
            if let index = visits.firstIndex(where: { $0.host == host }) {
                if !visits[index].sources.contains(where: { $0.id == source.id }) { visits[index].sources.append(source) }
            } else {
                visits.append(MangaWebsiteVisit(host: host, sources: [source]))
            }
        }
        return visits
    }
    /// A page's host without `www.`.
    public static func site(_ url: URL) -> String? {
        guard let host = url.host?.lowercased(), !host.isEmpty else { return nil }
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }
}

/// Which websites were tried by themselves lately, so one that keeps asking is
/// handed to the person instead of being opened over and over.
public struct MangaWebsiteAttempts: Equatable, Sendable {
    public static let pause: TimeInterval = 600
    private var tried: [String: Date] = [:]
    private var passes: [String: Date] = [:]
    public init() {}
    public func mayTry(_ host: String, now: Date = Date()) -> Bool {
        tried[host].map { now.timeIntervalSince($0) >= Self.pause } ?? true
    }
    public mutating func began(_ host: String, now: Date = Date()) { tried[host] = now; passes[host] = nil }
    public mutating func passed(_ host: String, now: Date = Date()) { passes[host] = now }
    public func justPassed(_ host: String, within seconds: TimeInterval = pause, now: Date = Date()) -> Bool {
        passes[host].map { now.timeIntervalSince($0) < seconds } ?? false
    }
    /// A visit that turned out not to be needed doesn't count as a try.
    public mutating func forgot(_ host: String) { tried[host] = nil }
}
