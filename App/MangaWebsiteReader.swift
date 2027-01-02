import Foundation
import UIKit
import WebKit
import AnimeCore

/// Reads a website through a web view behind the app, where the website
/// refuses AniNext's own requests with a block page.
///
/// The owner asked for this on 2 January 2027, for every source that is blocked
/// like this. Temple Scan is one: its extension asks through Chrome's network
/// code on Android, which iOS doesn't have. The page is WebKit as it is, under
/// its own name. Nothing taps or answers a check: one that stays goes to the
/// Verify button, and a page that is blocked here too stays blocked.
@MainActor
final class MangaWebsiteReader {
    // MARK: Which sources need it

    private final class Refused: @unchecked Sendable { let lock = NSLock(); var places: Set<String> = [], pages: [String: Date] = [:] }
    private nonisolated static let refused = Refused()
    private nonisolated static func place(_ source: String, _ url: URL) -> String { source + "\u{1f}" + (url.host?.lowercased() ?? "") }
    /// Asked directly once a launch; after a block, the page is used right away.
    nonisolated static func isNeeded(source: String, url: URL) -> Bool {
        refused.lock.lock(); defer { refused.lock.unlock() }
        return refused.places.contains(place(source, url))
    }
    nonisolated static func wasBlocked(source: String, url: URL) {
        refused.lock.lock(); refused.places.insert(place(source, url)); refused.lock.unlock()
    }
    /// A website that blocks its page too is left alone for ten minutes.
    nonisolated static func mayTry(source: String, url: URL) -> Bool {
        refused.lock.lock(); defer { refused.lock.unlock() }
        return refused.pages[place(source, url)].map { Date().timeIntervalSince($0) > 600 } ?? true
    }
    nonisolated static func pageWasBlocked(source: String, url: URL) {
        refused.lock.lock(); refused.pages[place(source, url)] = Date(); refused.places.remove(place(source, url)); refused.lock.unlock()
    }

    // MARK: Asking

    enum Answer {
        case page(Data, HTTPURLResponse)
        /// The website blocks its page too, or there is no window to open it in.
        case blocked
        /// A check that didn't pass by itself.
        case check
    }
    private static var readers: [String: MangaWebsiteReader] = [:]
    /// Each page is a whole browser; a search through many sources takes turns.
    private static let atOnce = 2

    static func read(source: String, url: URL, headers: [[String]], seconds: TimeInterval) async throws -> Answer {
        let key = place(source, url)
        let until = Date().addingTimeInterval(seconds)
        while readers[key] == nil, readers.count >= atOnce {
            if let unused = readers.values.first(where: { $0.inUse == 0 }) { unused.close(); continue }
            guard Date() < until else { throw URLError(.timedOut) }
            try await Task.sleep(for: .milliseconds(200))
        }
        let reader = readers[key] ?? MangaWebsiteReader(source: source, key: key)
        readers[key] = reader
        reader.inUse += 1
        defer { reader.inUse -= 1; reader.closeLater() }
        switch await reader.ready(for: url, until: until) {
        case .clear: break
        case .challenge: reader.close(); return .check
        case .blocked: reader.close(); return .blocked
        case .loading: reader.close(); throw URLError(.timedOut)
        }
        guard let web = reader.page?.web else { return .blocked }
        let (data, response) = try await fetch(url, headers: headers, in: web, seconds: max(1, until.timeIntervalSinceNow))
        return .page(data, response)
    }

    private let source: String
    private let key: String
    private var page: MangaBackgroundPage?
    private var opening: Task<MangaWebsiteCheckState, Never>?
    private var inUse = 0
    private var idle: Task<Void, Never>?
    private init(source: String, key: String) { self.source = source; self.key = key }

    /// Opens the website, unless it is open already. Several pictures at once
    /// wait for the same page.
    private func ready(for url: URL, until: Date) async -> MangaWebsiteCheckState {
        if let opening { return await opening.value }
        if let web = page?.web, await Self.standing(web, host: url.host) == .clear { return .clear }
        // Another call may have begun while this one looked.
        if let opening { return await opening.value }
        let task = Task { await open(url, until: until) }
        opening = task
        let state = await task.value
        opening = nil
        return state
    }
    private func open(_ url: URL, until: Date) async -> MangaWebsiteCheckState {
        page?.close(); page = nil
        guard let host = MangaWebsiteVisit.site(url), let opened = MangaBackgroundPage(key: source, url: Self.entrance(url), host: host) else { return .blocked }
        page = opened
        var state = MangaWebsiteCheckState.loading, checkSince: Date?, blockedInARow = 0
        while Date() < until, !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(200))
            state = await Self.standing(opened.web, host: url.host)
            switch state {
            case .clear: return .clear
            case .blocked:
                blockedInARow += 1
                if blockedInARow >= 3 { return .blocked }
            case .challenge:
                blockedInARow = 0
                let since = checkSince ?? Date(); checkSince = since
                if Date().timeIntervalSince(since) > 15 { return .challenge }
            case .loading: blockedInARow = 0
            }
        }
        return state == .challenge ? .challenge : .loading
    }
    /// Data and pictures are no pages to open: the front page is.
    nonisolated static func entrance(_ url: URL) -> URL {
        let path = url.path.lowercased()
        guard path.hasPrefix("/api/") || path.hasPrefix("/_next/") || !(path as NSString).pathExtension.isEmpty else { return url }
        var front = URLComponents()
        front.scheme = "https"; front.host = url.host; front.path = "/"
        return front.url ?? url
    }
    private func closeLater() {
        idle?.cancel()
        idle = Task { [weak self] in
            try? await Task.sleep(for: .seconds(90))
            guard let self, !Task.isCancelled, self.inUse == 0 else { return }
            self.close()
        }
    }
    private func close() {
        page?.close(); page = nil
        if Self.readers[key] === self { Self.readers[key] = nil }
    }
    static func closeAll() { for reader in Array(readers.values) { reader.close() } }
    /// Its website session is being cleared.
    static func close(source: String) { for reader in Array(readers.values) where reader.source == source { reader.close() } }

    // MARK: The page

    /// Where the page stands. It can be read before its pictures are there.
    static func standing(_ web: WKWebView, host: String?) async -> MangaWebsiteCheckState {
        let code = "return location.hostname !== host ? 'elsewhere' : [" + MangaWebsiteBrowser.glance.trimmingCharacters(in: .whitespacesAndNewlines)
            + ", document.readyState].join(' ')"
        let value = try? await web.callAsyncJavaScript(code, arguments: ["host": host?.lowercased() ?? ""], in: nil, contentWorld: .defaultClient) as? String
        let parts = (value ?? "").split(separator: " ").map(String.init)
        guard parts.count == 2 else { return .loading }
        if parts[0] == "loading" && parts[1] == "interactive" { return .clear }
        return MangaWebsiteCheckState(rawValue: parts[0]) ?? .loading
    }
    /// What the browser sends by itself is left to it, above all who it is.
    nonisolated static func passedOn(_ headers: [[String]]) -> [String: String] {
        let own: Set<String> = ["user-agent", "referer", "origin", "cookie", "host", "connection", "content-length", "accept-encoding", "accept-language", "cache-control"]
        var result: [String: String] = [:]
        for pair in headers where pair.count == 2 {
            let name = pair[0].lowercased()
            if !own.contains(name) && !name.hasPrefix("sec-") { result[name] = pair[1] }
        }
        return result
    }
    /// The website's answer as it was sent, not the page its scripts made of it.
    static func fetch(_ url: URL, headers: [[String]], in web: WKWebView, seconds: TimeInterval) async throws -> (Data, HTTPURLResponse) {
        let code = """
        const stop = new AbortController(), timer = setTimeout(() => stop.abort(), wait);
        try {
          const answer = await fetch(address, {credentials: 'same-origin', mode: 'same-origin', headers, signal: stop.signal});
          const bytes = new Uint8Array(await answer.arrayBuffer());
          if (bytes.length > limit) return {large: true};
          let text = '';
          for (let i = 0; i < bytes.length; i += 32768) text += String.fromCharCode.apply(null, bytes.subarray(i, i + 32768));
          return {status: answer.status, url: answer.url, headers: Object.fromEntries(answer.headers), body: btoa(text)};
        } catch (error) { return {late: stop.signal.aborted}; } finally { clearTimeout(timer); }
        """
        let value = try await web.callAsyncJavaScript(code, arguments: ["address": url.absoluteString, "headers": passedOn(headers), "wait": seconds * 1000,
                                                                       "limit": responseLimit], in: nil, contentWorld: .defaultClient)
        guard let answer = value as? [String: Any] else { throw URLError(.badServerResponse) }
        if answer["large"] as? Bool == true { throw MangaExtensionError.oversized }
        guard let status = (answer["status"] as? NSNumber)?.intValue, let body = (answer["body"] as? String).flatMap({ Data(base64Encoded: $0) }) else {
            throw URLError(answer["late"] as? Bool == true ? .timedOut : .networkConnectionLost)
        }
        let final = (answer["url"] as? String).flatMap(URL.init(string:)) ?? url
        guard let response = HTTPURLResponse(url: final, statusCode: status, httpVersion: nil, headerFields: answer["headers"] as? [String: String]) else {
            throw URLError(.badServerResponse)
        }
        return (body, response)
    }
    /// It crosses into the app as text, so less than a request of AniNext's own.
    private static let responseLimit = 16_000_000
}
