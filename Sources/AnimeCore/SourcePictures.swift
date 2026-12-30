import Foundation

/// Where a picture is, from the address a source hands over. Comix writes after
/// a # which other hosts of its website have the same picture. Anything else
/// there is about the picture itself, such as how to put its pieces back in
/// order, and only the source knows what to do with it: no address, then.
public struct SourcePictureAddress: Equatable, Sendable {
    public let url: URL
    /// The same picture on the website's other hosts, in the order to try them.
    public let others: [URL]

    public init?(_ text: String) {
        guard var parts = URLComponents(string: text) else { return nil }
        let note = parts.fragment
        parts.fragment = nil
        guard let url = parts.url else { return nil }
        self.url = url
        guard let note else { others = []; return }
        guard note.hasPrefix("alt=") else { return nil }
        let hosts = note.dropFirst(4).lowercased().split(separator: ",").map(String.init)
        guard !hosts.isEmpty, hosts.count <= 8, hosts.allSatisfy(Self.isHost) else { return nil }
        let query = parts.percentEncodedQuery
        others = hosts.enumerated().compactMap { index, host in
            parts.host = host
            // Says which try it is, as the source itself does.
            parts.percentEncodedQuery = [query, "r=\(index + 1)"].compactMap { $0 }.joined(separator: "&")
            return parts.url
        }
    }
    /// All of them, those that failed a moment ago last.
    public func candidates(avoiding failing: Set<String>) -> [URL] {
        let all = [url] + others
        return all.filter { !failing.contains($0.host?.lowercased() ?? "") } + all.filter { failing.contains($0.host?.lowercased() ?? "") }
    }
    private static func isHost(_ text: String) -> Bool {
        let labels = text.split(separator: ".", omittingEmptySubsequences: false)
        return labels.count >= 2 && labels.allSatisfy { label in
            !label.isEmpty && label.utf8.count <= 63 && label.utf8.allSatisfy { (97...122).contains($0) || (48...57).contains($0) || $0 == 45 }
        }
    }
}

/// Keeps to so many requests in a while, for a website whose source does.
public struct RequestPace: Sendable {
    private let permits: Int
    private let period: TimeInterval
    private var starts: [TimeInterval] = []
    public init(permits: Int, period: TimeInterval = 1) { self.permits = max(1, permits); self.period = period }
    /// Nil when a request may start now, which counts it. Otherwise how long until one may.
    public mutating func wait(now: TimeInterval) -> TimeInterval? {
        starts.removeAll { now - $0 >= period || $0 > now }
        guard starts.count >= permits else { starts.append(now); return nil }
        return max(0.01, period - (now - starts[0]))
    }
}

/// Lets a source load the first pages of a chapter itself, which shows whether
/// they come whole. The others wait for that instead of standing in line for the
/// source, which loads one after another.
public struct PageTrials: Sendable {
    private struct Trial { var urgent = 0, quiet = 0, done = 0 }
    private var trials: [String: Trial] = [:]
    public init() {}
    /// Whether the source should load this page now. `end` has to follow a yes.
    public mutating func begin(_ chapter: String, seen: Int, urgent: Bool) -> Bool {
        if trials.count > 60 { trials = trials.filter { $0.value.urgent + $0.value.quiet > 0 } }
        var trial = trials[chapter] ?? Trial()
        // Nothing to learn here: a source that never shows what it does.
        let unclear = trial.done >= 3
        // Someone looking at a page doesn't wait for one further down.
        let ahead = seen + trial.urgent + (urgent ? 0 : trial.quiet)
        guard unclear || ahead < SourcePictureRequests.pagesToTrust else { return false }
        if urgent { trial.urgent += 1 } else { trial.quiet += 1 }
        trials[chapter] = trial
        return true
    }
    public mutating func end(_ chapter: String, urgent: Bool) {
        guard var trial = trials[chapter] else { return }
        if urgent { trial.urgent = max(0, trial.urgent - 1) } else { trial.quiet = max(0, trial.quiet - 1) }
        trial.done += 1
        trials[chapter] = trial
    }
}

/// How a source asks its website for things, noted from its own requests, so
/// the app can load covers itself, many at once, the way the source would.
/// Loading them through the source means one after another.
public final class SourcePictureRequests: @unchecked Sendable {
    public struct Header: Codable, Equatable, Sendable {
        public let name: String
        public let value: String
        public init(_ name: String, _ value: String) { self.name = name; self.value = value }
    }
    /// Headers that say nothing about the person. Only these are kept on the
    /// device, and only these go to a host other than the one they were for.
    private static let plain: Set<String> = ["user-agent", "referer", "origin", "accept-language"]
    private static let never: Set<String> = ["cookie", "host", "content-length", "content-type", "connection", "accept-encoding", "range",
                                             "if-none-match", "if-modified-since", "x-requested-with"]
    private struct Entry: Codable {
        /// From a request for something to read.
        var website: [Header]?
        var cover: [Header]?
        var used = Date()
    }
    private let lock = NSLock()
    private let file: URL?
    private var entries: [String: Entry]?
    /// Every header of a source's own cover request, for that host alone. In memory only.
    private var exact: [String: [Header]] = [:]
    /// By a chapter's folder: how many pages the source handed over exactly as
    /// the website sent them, and how it asked for the last. In memory only.
    private var folders: [String: (count: Int, headers: [Header])] = [:]
    /// Hosts whose covers, and folders whose pages, only the source itself can load, this run.
    private var closed = Set<String>()
    private var saves = 0
    private static let limit = 300

    /// `file` keeps the plain headers between launches.
    public init(file: URL? = nil) { self.file = file }

    public enum Kind: Sendable { case website, cover, page }
    /// A request the source made itself that its website answered. For a
    /// picture: one the source handed over just as it came.
    public func note(source: String, url: URL, headers: [Header], kind: Kind) {
        guard let host = url.host?.lowercased() else { return }
        let useful = headers.filter { !Self.never.contains($0.name.lowercased()) && !$0.value.isEmpty && $0.value.utf8.count <= 4096 }
        let plain = useful.filter { Self.plain.contains($0.name.lowercased()) }
        lock.lock()
        if kind == .page {
            if folders.count > 200 { folders = [:] }
            let place = Self.place(source, Self.folder(url))
            folders[place] = (folders[place, default: (0, [])].count + 1, useful)
            lock.unlock()
            return
        }
        if kind == .cover { exact[Self.place(source, host)] = useful }
        var all = loaded()
        var entry = all[source] ?? Entry()
        let before = entry
        if kind == .cover { entry.cover = plain } else { entry.website = plain }
        let changed = before.website != entry.website || before.cover != entry.cover
        if changed {
            entry.used = Date()
            all[source] = entry
            if all.count > Self.limit, let oldest = all.min(by: { $0.value.used < $1.value.used })?.key { all[oldest] = nil }
            entries = all
        }
        lock.unlock()
        if changed { save() }
    }
    /// What to ask for a cover with, or nil when the source has to do it: also
    /// for an address with a note for the source in it (after a #).
    public func headers(source: String, url: URL) -> [Header]? {
        guard url.fragment == nil, let host = url.host?.lowercased() else { return nil }
        lock.lock(); defer { lock.unlock() }
        let place = Self.place(source, host)
        guard !closed.contains(place) else { return nil }
        if let known = exact[place] { return known }
        guard let entry = loaded()[source] else { return nil }
        return entry.cover ?? entry.website
    }
    /// The same for a chapter's page. Some sources put the pieces of a page back
    /// in order themselves, so the chapter's folder has to have shown twice that
    /// its pages come whole.
    public func pageHeaders(source: String, url: URL) -> [Header]? {
        if case .direct(let headers) = pagePlan(source: source, url: url) { return headers }
        return nil
    }
    /// How many of a chapter's pages have to come whole first.
    public static let pagesToTrust = 2
    public enum PagePlan: Equatable, Sendable {
        case direct([Header])
        case source
        /// The source hasn't shown enough of this chapter's pages yet, only this many.
        case trial(chapter: String, seen: Int)
    }
    public func pagePlan(source: String, url: URL) -> PagePlan {
        guard url.fragment == nil, url.host != nil else { return .source }
        lock.lock(); defer { lock.unlock() }
        let place = Self.place(source, Self.folder(url))
        guard !closed.contains(place) else { return .source }
        guard let known = folders[place], known.count >= Self.pagesToTrust else { return .trial(chapter: place, seen: folders[place]?.count ?? 0) }
        return .direct(known.headers)
    }
    /// The source changes these pictures, or could load one the app couldn't.
    public func onlySource(_ source: String, url: URL, kind: Kind) {
        guard let host = url.host?.lowercased() else { return }
        lock.lock()
        if closed.count > 400 { closed = [] }
        closed.insert(Self.place(source, kind == .page ? Self.folder(url) : host))
        lock.unlock()
    }
    private static func folder(_ url: URL) -> String { (url.host?.lowercased() ?? "") + url.deletingLastPathComponent().path }
    public func forget(source: String) {
        lock.lock()
        var all = loaded()
        let had = all.removeValue(forKey: source) != nil
        entries = all
        exact = exact.filter { !$0.key.hasPrefix(source + "\u{1f}") }
        folders = folders.filter { !$0.key.hasPrefix(source + "\u{1f}") }
        closed = closed.filter { !$0.hasPrefix(source + "\u{1f}") }
        lock.unlock()
        if had { save() }
    }
    /// For a reset, which erases the file itself.
    public func forgetAll() {
        lock.lock(); defer { lock.unlock() }
        entries = [:]; exact = [:]; folders = [:]; closed = []; saves += 1
    }
    private static func place(_ source: String, _ host: String) -> String { source + "\u{1f}" + host }
    /// Only with the lock held.
    private func loaded() -> [String: Entry] {
        if let entries { return entries }
        let value = file.flatMap { try? Data(contentsOf: $0) }.flatMap { try? JSONDecoder().decode([String: Entry].self, from: $0) } ?? [:]
        entries = value
        return value
    }
    private func save() {
        guard file != nil else { return }
        lock.lock(); saves += 1; let turn = saves; lock.unlock()
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 2) { [weak self] in self?.write(turn) }
    }
    private func write(_ turn: Int) {
        lock.lock()
        guard turn == saves, let file, let data = try? JSONEncoder().encode(loaded()) else { lock.unlock(); return }
        lock.unlock()
        try? data.write(to: file, options: .atomic)
    }
    /// Writes what is waiting, for tests.
    func flush() { lock.lock(); let turn = saves; lock.unlock(); write(turn) }
}

public enum PictureBytes {
    /// Whether an answer is a picture at all, from how it begins: a website
    /// can send a page where a picture was asked for.
    public static func isPicture(_ data: Data) -> Bool {
        guard data.count >= 12 else { return false }
        let start = [UInt8](data.prefix(12))
        if start.starts(with: [0xFF, 0xD8, 0xFF]) { return true }
        if start.starts(with: [0x89, 0x50, 0x4E, 0x47]) { return true }
        if start.starts(with: Array("GIF8".utf8)) || start.starts(with: Array("BM".utf8)) { return true }
        if start.starts(with: Array("RIFF".utf8)) && Array(start[8..<12]) == Array("WEBP".utf8) { return true }
        // AVIF and HEIC: a box named ftyp, then what kind.
        if Array(start[4..<8]) == Array("ftyp".utf8) { return ["avif", "avis", "heic", "heix", "mif1", "msf1"].contains(String(decoding: start[8..<12], as: UTF8.self)) }
        // JPEG XL
        return start.starts(with: [0xFF, 0x0A]) || start.starts(with: [0, 0, 0, 0x0C, 0x4A, 0x58, 0x4C, 0x20])
    }
}

/// Which failures of a source are worth asking again for by itself, and when.
public enum SourceRetry {
    /// Seconds before a cover is asked for again, or nil when it's no use now.
    public static func cover(after tries: Int, _ error: Error) -> Double? {
        guard !MangaExtensionError.needsWebsiteVerification(error) else { return nil }
        let waits: [Double] = [1, 4, 12]
        guard waits.indices.contains(tries) else { return nil }
        // Gone is gone: once more, for a website that was only slow to have it.
        if let status = (error as? MangaRuntimeIssue)?.status, [404, 410].contains(status), tries > 0 { return nil }
        return waits[tries]
    }
    /// A page that failed for a reason that usually passes in a moment: the
    /// connection dropped, or the website's server stumbled.
    public static func passes(_ error: Error) -> Bool {
        if let error = error as? URLError { return [.networkConnectionLost, .cannotConnectToHost, .secureConnectionFailed, .badServerResponse].contains(error.code) }
        if let status = (error as? MangaRuntimeIssue)?.status { return [500, 502, 503, 504, 520, 521, 522, 523, 524].contains(status) }
        return false
    }
}
