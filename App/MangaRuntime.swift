import Foundation
import AnimeCore
import AnimeMangaRuntime
import CryptoKit
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// A bounded interpreter per call, always off the UI thread. The C boundary
/// exchanges owned JSON; VM object pointers never escape the runtime. Screens
/// someone is using keep their source loaded between calls, as Mihon does:
/// extensions remember a passed site check or a key in memory, and a fresh
/// interpreter per screen made them redo it every time.
enum MangaRuntime {
    /// Whether someone is watching these calls. Check runs over many sources
    /// clear it, so a source's own site check never interrupts them.
    @TaskLocal static var attended = true
    @TaskLocal static var quietSourceLoad = false
    @TaskLocal static var bulkSearch = false
    /// The next chapter is part of the active reading session. Give it the
    /// next available slot ahead of distant images and unrelated source work.
    @TaskLocal static var readerContinuation = false
    /// Where a check notes each website request, for its report's debug part.
    @TaskLocal static var trail: MangaRequestTrail?
    static func sessionKey(apkSHA256: String, sourceID: String) -> String { apkSHA256 + ":" + sourceID }
    static func challengedPage(source key: String) -> URL? { MangaWebsiteCheck.challengedURL(source: key) }
    static func clearChallengedPage(source key: String) { MangaWebsiteCheck.clearChallenge(source: key) }
    /// A source's own cache folder in Library/Caches. The runtime grants file
    /// access only inside it (64 MB cap), so sources can keep tokens or keys
    /// between calls; the folder outlives extension updates, not removal.
    static func cacheDirectory(sourceID: String) -> URL? {
        guard let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else { return nil }
        let name = SHA256.hash(data: Data(sourceID.utf8)).prefix(16).map { String(format: "%02x", $0) }.joined()
        return caches.appendingPathComponent("MangaSourceCache", isDirectory: true).appendingPathComponent(name, isDirectory: true)
    }
    static func removeCache(sourceID: String) {
        guard let folder = cacheDirectory(sourceID: sourceID) else { return }
        try? FileManager.default.removeItem(at: folder)
    }
    /// One source does one thing at a time; what someone waits for goes first
    /// and never waits for another source's covers, searches or refreshes.
    private static let queue = SourceWorkQueue(quietAtOnce: MangaBulkSearch.maximumConcurrentSources)
    /// Check runs take turns with each other, whichever source they are at.
    private static let checks = "\u{1f}checks"
    @discardableResult
    static func schedule(source: String?, urgency: SourceWorkQueue.Urgency, work: @escaping @Sendable () -> Void) -> Int {
        queue.add(source: source, urgency: urgency, work: work)
    }
    static func giveUp(_ turn: Int) { queue.cancel(turn) }
    /// Only secure addresses of public websites, without a name or password.
    static func publicAddress(_ text: String) -> URL? {
        guard var parts = URLComponents(string: text) else { return nil }
        if parts.scheme?.lowercased() == "http", parts.port == nil || parts.port == 80 {
            parts.scheme = "https"; parts.port = nil
        }
        guard parts.scheme?.lowercased() == "https",
              parts.user == nil, parts.password == nil, parts.fragment == nil,
              parts.port == nil || parts.port == 443, let host = parts.host,
              SeanimeNetworkPolicy.publicHost(host) != nil else { return nil }
        return parts.url
    }
    /// How each source asks its website for things, for loading its pictures directly.
    static let pictureRequests = SourcePictureRequests(file: FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
        .appendingPathComponent("SourceRequests.json"))
    /// Drops every loaded source; the next call for each starts it again.
    /// Returns at once. For memory warnings and resets.
    static func releaseKeptSources() { ac_manga_release_sessions(); MangaSourceConnection.closeAll() }
    static func releaseKeptSource(_ id: String) { id.withCString { ac_manga_release_source($0) } }
    static func inspect(_ apk: Data, modern: Bool) async throws -> MangaExtensionInspection {
        try await run(apk, command: ["op": "inspect", "modern": modern], networking: false)
    }
    static func browse(_ apk: Data, source: MangaRuntimeSource, modern: Bool, mode: String, query: String, page: Int,
                       filters: [MangaSourceFilter] = [], settings: MangaSourceSettings = .init()) async throws -> SourceMangaPage {
        var command: [String: Any] = ["op": mode, "source": source.index, "modern": modern, "query": query, "page": page]
        // Only searches carry choices; none means the source's own defaults.
        if mode == "search", !filters.isEmpty {
            command["filters"] = try JSONSerialization.jsonObject(with: JSONEncoder().encode(filters))
        }
        return try await run(apk, command: command, networking: true, sourceID: source.id, settings: settings)
    }
    /// The source's own search filters. Some sources load a genre list from
    /// their website here (as they do in Mihon), so this may send a request.
    static func filters(_ apk: Data, source: MangaRuntimeSource, modern: Bool, settings: MangaSourceSettings) async throws -> [MangaSourceFilter] {
        let sheet: MangaSourceFilterSheet = try await run(apk, command: ["op": "filters", "source": source.index, "modern": modern],
            networking: true, sourceID: source.id, settings: settings)
        return sheet.filters
    }
    static func details(_ apk: Data, source: MangaRuntimeSource, modern: Bool, manga: SourceManga, settings: MangaSourceSettings = .init()) async throws -> SourceManga {
        try await run(apk, command: ["op": "details", "source": source.index, "modern": modern, "manga": mangaInput(manga)], networking: true, sourceID: source.id, settings: settings)
    }
    static func chapters(_ apk: Data, source: MangaRuntimeSource, modern: Bool, manga: SourceManga, settings: MangaSourceSettings = .init()) async throws -> [SourceMangaChapter] {
        try await run(apk, command: ["op": "chapters", "source": source.index, "modern": modern, "manga": mangaInput(manga)], networking: true, sourceID: source.id, settings: settings)
    }
    static func pages(_ apk: Data, source: MangaRuntimeSource, modern: Bool, chapter: SourceMangaChapter, settings: MangaSourceSettings = .init()) async throws -> [SourceMangaImage] {
        try await run(apk, command: ["op": "pages", "source": source.index, "modern": modern, "chapter": chapterInput(chapter)], networking: true, sourceID: source.id, settings: settings)
    }
    static func chapterInput(_ chapter: SourceMangaChapter) -> [String: Any] {
        var input: [String: Any] = ["url": chapter.url, "name": chapter.name, "uploadedAt": chapter.uploadedAt, "scanlator": chapter.scanlator]
        if let number = chapter.chapterNumber { input["chapterNumber"] = number }
        if let memo = chapter.memo { input["memo"] = memo }
        return input
    }
    static func mangaInput(_ manga: SourceManga) -> [String: Any] {
        var input: [String: Any] = ["url": manga.url, "title": manga.title, "author": manga.author,
            "artist": manga.artist, "description": manga.description, "genre": manga.genre,
            "status": manga.status, "thumbnailURL": manga.thumbnailURL]
        if let memo = manga.memo { input["memo"] = memo }
        return input
    }
    static func book(_ apk: Data, source: MangaRuntimeSource, modern: Bool, manga: SourceManga, settings: MangaSourceSettings = .init()) async throws -> MangaBook {
        try await run(apk, command: ["op": "book", "source": source.index, "modern": modern,
                                    "manga": mangaInput(manga)], networking: true, sourceID: source.id, settings: settings)
    }
    static func image(_ apk: Data, source: MangaRuntimeSource, modern: Bool, image: SourceMangaImage, settings: MangaSourceSettings = .init(),
                      kind: SourcePictureRequests.Kind = .page) async throws -> Data {
        let witness = MangaPictureWitness()
        let response: MangaImageEnvelope = try await run(apk, command: ["op": "image", "source": source.index, "modern": modern,
            "image": ["index": image.index, "url": image.url, "imageURL": image.imageURL, "cover": kind == .cover]], networking: true, sourceID: source.id, settings: settings,
            witness: witness)
        guard let data = Data(base64Encoded: response.bodyBase64), !data.isEmpty, data.count <= 16_000_000 else { throw ArtworkError.invalidData }
        witness.settle(handedOver: data, asked: image.imageURL, kind: kind)
        return data
    }
    static func sourceSettings(_ apk: Data, source: MangaRuntimeSource, modern: Bool, settings: MangaSourceSettings) async throws -> MangaSourceSettingsSchema {
        try await run(apk, command: ["op": "settings", "source": source.index, "modern": modern], networking: false, sourceID: source.id, settings: settings)
    }
    private static func run<T: Decodable>(_ apk: Data, command inputCommand: [String: Any], networking: Bool,
                                         sourceID: String? = nil, settings: MangaSourceSettings = .init(),
                                         witness: MangaPictureWitness? = nil) async throws -> T {
        var command = inputCommand
        command["timeZoneID"] = TimeZone.current.identifier
        // Locale.getDefault() in extensions: the device's language and region.
        command["localeID"] = Locale.current.identifier
        command["httpUserAgent"] = MangaSourceCookieJar.browserUserAgent
        if let sourceID {
            let encoded = try settings.encoded()
            guard let object = try JSONSerialization.jsonObject(with: encoded) as? [String: Any] else { throw MangaExtensionError.invalidSourceSettings }
            command["settingsSourceID"] = sourceID
            command["settings"] = object["values"]
            if let folder = cacheDirectory(sourceID: sourceID) { command["cacheDirectory"] = folder.path }
            // Check runs over many sources start each one fresh and keep none.
            if quietSourceLoad { command["bulkSearch"] = true }
            else if networking && attended { command["keepSession"] = true }
        }
        let input = try JSONSerialization.data(withJSONObject: command)
        guard let json = String(data: input, encoding: .utf8) else { throw MangaExtensionError.runtimeFailure }
        let digest = SHA256.hash(data: apk).map { String(format: "%02x", $0) }.joined()
        let defersChecks = quietSourceLoad
        let searchingSources = bulkSearch
        let urgency: SourceWorkQueue.Urgency = !defersChecks ? .waiting : readerContinuation ? .reading : searchingSources ? .search : .quiet
        let host = MangaRuntimeHTTP(networking: networking, sourceKey: sessionKey(apkSHA256: digest, sourceID: sourceID ?? "inspection"),
                                    showsChecks: attended && !defersChecks, bulkSearch: searchingSources, trail: trail, witness: witness)
        // Settings ask the website nothing: they don't wait for a list that does.
        let place = !defersChecks && !attended ? checks : networking ? sourceID : sourceID.map { $0 + "\u{1f}settings" }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let turn = schedule(source: place, urgency: urgency) {
                    host.begin()
                    defer { host.finish() }
                    do {
                        try host.checkCancellation()
                        let response: Data = try apk.withUnsafeBytes { bytes in
                            try json.withCString { command in
                                let pointer = ac_manga_execute(bytes.bindMemory(to: UInt8.self).baseAddress, apk.count, command,
                                    mangaHTTPCallback, mangaHTTPRelease, Unmanaged.passUnretained(host).toOpaque())
                                guard let pointer else { throw MangaExtensionError.runtimeFailure }
                                defer { ac_manga_free_string(pointer) }
                                return Data(bytes: pointer, count: strlen(pointer))
                            }
                        }
                        try host.checkCancellation()
                        if defersChecks && host.deferredSiteCheck { throw MangaExtensionError.websiteVerification }
                        let envelope = try JSONDecoder().decode(MangaRuntimeEnvelope<T>.self, from: response)
                        guard envelope.ok, let value = envelope.data else {
                            // Raw VM errors can contain credentials. The diagnostic
                            // contains only a bounded host API identifier and kind.
                            // A recorded bot-check answer explains any later parse failure.
                            if let failure = host.failure, MangaExtensionError.needsWebsiteVerification(failure) { throw failure }
                            // A runtime gap is AniNext's whatever the website said; otherwise
                            // an HTTP error or network failure the host saw explains why the
                            // extension then could not read the response.
                            if let diagnostic = envelope.diagnostic, MangaFailureOrigin.of(diagnostic) == .aniNext { throw diagnostic }
                            if let failure = host.failure { throw failure }
                            if let diagnostic = envelope.diagnostic { throw diagnostic }
                            throw MangaExtensionError.runtimeFailure
                        }
                        continuation.resume(returning: value)
                    } catch { continuation.resume(throwing: error) }
                }
                host.takesTurn(turn)
            }
        } onCancel: { if let turn = host.cancel() { giveUp(turn) } }
    }
}

private struct MangaImageEnvelope: Decodable { let bodyBase64: String }
/// Sees the picture a source's website sent, to tell whether the source hands
/// it over as it came. Where it does, the app can load the next ones itself.
final class MangaPictureWitness: @unchecked Sendable {
    private let lock = NSLock()
    fileprivate(set) var source = ""
    private var last: (url: URL, headers: [SourcePictureRequests.Header], data: Data)?
    fileprivate func saw(_ url: URL, headers: [SourcePictureRequests.Header], data: Data) {
        lock.lock(); last = (url, headers, data); lock.unlock()
    }
    func settle(handedOver data: Data, asked: String, kind: SourcePictureRequests.Kind, in requests: SourcePictureRequests = MangaRuntime.pictureRequests) {
        lock.lock(); let last = last; lock.unlock()
        guard let last else { return }
        let picture = SourcePictureAddress(asked), host = last.url.host?.lowercased()
        // One of the picture's other hosts sent it: what that shows is about the picture's own address.
        let moved = picture.map { $0.url.host?.lowercased() != host && $0.others.contains { $0.host?.lowercased() == host } } == true
        let url = moved ? picture?.url ?? last.url : last.url
        if last.data != data { requests.onlySource(source, url: url, kind: kind) }
        // A source that asks another address than it was given knows something the app doesn't.
        else if moved || URL(string: asked)?.host?.lowercased() == host {
            requests.note(source: source, url: url, headers: last.headers, kind: kind)
        }
    }
}
/// The part of a browser command a request trail names.
private struct MangaTrailBrowserStep: Decodable { let op: String; let url: String? }
private struct MangaRuntimeEnvelope<T: Decodable>: Decodable { let ok: Bool; let data: T?; let diagnostic: MangaRuntimeIssue? }
private let mangaHTTPCallback: @convention(c) (UnsafeMutableRawPointer?, UnsafePointer<CChar>?) -> UnsafeMutablePointer<CChar>? = { context, input in
    guard let context, let input else { return nil }
    return Unmanaged<MangaRuntimeHTTP>.fromOpaque(context).takeUnretainedValue().request(input)
}
private let mangaHTTPRelease: @convention(c) (UnsafeMutablePointer<CChar>?) -> Void = { free($0) }

/// Passes site-check visibility to the call it belongs to, which is made
/// after the browser that reports it.
private final class MangaCheckTimer: @unchecked Sendable {
    weak var owner: MangaRuntimeHTTP?
    func changed(_ visible: Bool) { owner?.checkVisible(visible) }
}

/// Keeps a source's connections to its website open between its calls. Each call
/// used to open new ones, which takes a few round trips before anything loads.
private final class MangaSourceConnection: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private final class Pool: @unchecked Sendable {
        let lock = NSLock()
        var kept: [String: (connection: MangaSourceConnection, used: Date)] = [:]
    }
    private static let pool = Pool()
    static func of(_ source: String) -> MangaSourceConnection {
        pool.lock.lock(); defer { pool.lock.unlock() }
        if let known = pool.kept[source]?.connection { pool.kept[source]?.used = Date(); return known }
        let connection = MangaSourceConnection()
        pool.kept[source] = (connection, Date())
        if pool.kept.count > 8, let oldest = pool.kept.min(by: { $0.value.used < $1.value.used })?.key {
            pool.kept.removeValue(forKey: oldest)?.connection.close()
        }
        return connection
    }
    static func closeAll() {
        pool.lock.lock(); let all = pool.kept.values.map(\.connection); pool.kept = [:]; pool.lock.unlock()
        all.forEach { $0.close() }
    }

    private let lock = NSLock()
    private var calls: [Int: MangaRuntimeHTTP] = [:]
    private var owned: URLSession?
    private var closed = false
    private func session() -> URLSession? {
        if closed { return nil }
        if let owned { return owned }
        let config = URLSessionConfiguration.ephemeral
        config.urlCredentialStorage = nil; config.urlCache = nil
        config.httpShouldSetCookies = false; config.httpCookieStorage = nil
        // As Mihon's client: 30 s without data, two minutes for one request
        // (a 32 MB creator list needs more than 25 s on a slow connection).
        config.timeoutIntervalForRequest = 30; config.timeoutIntervalForResource = 120
        config.httpMaximumConnectionsPerHost = 2
        let value = URLSession(configuration: config, delegate: self, delegateQueue: nil)
        AppNetworkSessions.shared.register(value)
        owned = value; return value
    }
    /// Nil once it was closed: the caller takes a new one.
    func task(_ request: URLRequest, for call: MangaRuntimeHTTP) -> URLSessionDataTask? {
        lock.lock(); defer { lock.unlock() }
        guard let task = session()?.dataTask(with: request) else { return nil }
        calls[task.taskIdentifier] = call
        return task
    }
    /// What is under way still ends.
    private func close() {
        lock.lock(); closed = true; let value = owned; owned = nil; lock.unlock()
        value?.finishTasksAndInvalidate()
    }
    private func call(_ task: URLSessionTask) -> MangaRuntimeHTTP? { lock.lock(); defer { lock.unlock() }; return calls[task.taskIdentifier] }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        guard let call = call(task) else { completionHandler(nil); return }
        call.urlSession(session, task: task, willPerformHTTPRedirection: response, newRequest: request, completionHandler: completionHandler)
    }
    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        guard let call = call(dataTask) else { completionHandler(.cancel); return }
        call.urlSession(session, dataTask: dataTask, didReceive: response, completionHandler: completionHandler)
    }
    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        call(dataTask)?.urlSession(session, dataTask: dataTask, didReceive: data)
    }
    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        lock.lock(); let call = calls.removeValue(forKey: task.taskIdentifier); lock.unlock()
        call?.urlSession(session, task: task, didCompleteWithError: error)
    }
}

/// One call of a source, and the requests it makes.
private final class MangaRuntimeHTTP: @unchecked Sendable {
    private let lifetime = AppDataSession()
    private struct Request: Decodable { let url: String; let method: String; let headers: [[String]]; let body: String?; let bodyBase64: String?
        /// Answer with the website's redirect instead of following it.
        let stay: Bool?
    }
    private let networking: Bool
    private let sourceKey: String
    private let browser: MangaRuntimeBrowser
    private let trail: MangaRequestTrail?
    private let witness: MangaPictureWitness?
    /// Its place in the queue, so that a cancelled call gives it up.
    private var turn: Int?
    private var started = Date()
    /// Raised once a search opens the website itself: it draws the page.
    private var stepSeconds: TimeInterval
    private static let bulkPageSeconds: TimeInterval = 40
    private let bulkSearch: Bool
    private let lock = NSLock()
    /// Time the person has spent on a site check, which the limit leaves
    /// out (up to three minutes), and when the open one appeared.
    private var checkTime: TimeInterval = 0
    private var checkSince: Date?
    private var deadline: Date {
        lock.lock(); defer { lock.unlock() }
        let open = checkSince.map { Date().timeIntervalSince($0) } ?? 0
        return started.addingTimeInterval(stepSeconds + min(180, checkTime + open))
    }
    private var stopped = false
    private var storedFailure: Error?
    private var storedFailureDecides = false
    private var siteCheckRequested = false
    var deferredSiteCheck: Bool { lock.lock(); defer { lock.unlock() }; return siteCheckRequested }
    private var requestCount = 0
    private var transferred = 0
    /// One response's size. Kemono-style sources (Coomer, Pawchive) load a
    /// site's whole creator list in one response; 16 MB stopped them, and
    /// the runtime now decodes and sorts a 31 MB list in about 1 GB.
    static let responseLimit = 32_000_000
    private var requests: [Int: MangaNetworkRequest] = [:]
    init(networking: Bool, sourceKey: String, showsChecks: Bool = false, bulkSearch: Bool = false, trail: MangaRequestTrail? = nil,
         witness: MangaPictureWitness? = nil) {
        self.witness = witness; witness?.source = sourceKey
        self.bulkSearch = bulkSearch
        stepSeconds = bulkSearch ? 12 : MangaExtensionError.stepSeconds
        self.networking = networking; self.sourceKey = sourceKey; self.trail = trail
        let timer = MangaCheckTimer()
        self.browser = MangaRuntimeBrowser(sourceKey: sourceKey, showsChecks: showsChecks, onCheck: { timer.changed($0) },
                                           onGivenUp: { trail?.add($0) })
        timer.owner = self
    }
    /// Time in the queue isn't the source's.
    func begin() {
        lock.lock()
        started = Date()
        lock.unlock()
    }
    func takesTurn(_ id: Int) {
        lock.lock(); turn = id; let late = stopped; lock.unlock()
        // Cancelled while it was being queued.
        if late { MangaRuntime.giveUp(id) }
    }
    fileprivate func checkVisible(_ visible: Bool) {
        lock.lock(); defer { lock.unlock() }
        if visible {
            if checkSince == nil { checkSince = Date() }
        } else if let since = checkSince {
            checkTime += Date().timeIntervalSince(since); checkSince = nil
        }
    }
    var failure: Error? { lock.lock(); defer { lock.unlock() }; return storedFailure }
    private func endRequests() {
        lock.lock(); let tasks = requests.values.compactMap(\.task); lock.unlock()
        tasks.forEach { $0.cancel() }
    }
    func finish() { endRequests(); browser.finish() }
    /// Returns its place in the queue, to be given up.
    @discardableResult
    func cancel() -> Int? {
        lock.lock(); stopped = true; let place = turn; lock.unlock()
        endRequests(); browser.finish()
        return place
    }
    func checkCancellation() throws {
        try lifetime.check()
        lock.lock(); let cancelled = stopped; lock.unlock()
        if cancelled { throw CancellationError() }
        if Date() >= deadline { throw deadlineError }
    }
    private var deadlineError: Error {
        if bulkSearch { return ServiceError.message(L("This source is taking too long. Open it to finish searching.")) }
        return MangaExtensionError.timeLimit
    }
    /// The first failure explains the rest, except that a page which was given
    /// up says more than a picture or script on it that was missing.
    private func record(_ error: Error) {
        let decides = MangaExtensionError.needsWebsiteVerification(error) || (error as? MangaExtensionError) == .websiteStalled
        lock.lock(); if storedFailure == nil || decides && !storedFailureDecides { storedFailure = error; storedFailureDecides = decides }; lock.unlock()
    }
    /// Public websites only, over https. Android lets extensions use plain
    /// http links (some image hosts still do); iOS blocks cleartext loads, so
    /// those go to the same address over https instead.
    private func validURL(_ text: String) -> URL? { MangaRuntime.publicAddress(text) }
    /// Why a request was refused: self-hosted sources (Komga, LANraragi,
    /// Stash) start out pointing at a local or private address.
    private func refusal(_ text: String) -> MangaExtensionError {
        guard let host = URLComponents(string: text)?.host, !host.isEmpty else { return .sourceUnavailable }
        return SeanimeNetworkPolicy.publicHost(host) == nil ? .privateAddress : .sourceUnavailable
    }
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        guard let url = request.url, let safe = validURL(url.absoluteString) else { completionHandler(nil); return }
        var redirected = request
        redirected.url = safe
        saveCookies(response)
        lock.lock(); let stays = requests[task.taskIdentifier]?.stays == true; lock.unlock()
        if stays { completionHandler(nil); return }
        redirected.setValue(nil, forHTTPHeaderField: "Cookie")
        if request.url?.host?.lowercased() != response.url?.host?.lowercased() {
            // Never forward extension credentials across a redirect to another host.
            redirected.allHTTPHeaderFields = redirected.allHTTPHeaderFields?.filter { key, _ in
                !["authorization", "proxy-authorization", "cookie", "x-api-key"].contains(key.lowercased())
            }
        }
        applyCookies(to: &redirected)
        completionHandler(redirected)
    }
    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        lock.lock()
        let request = requests[dataTask.taskIdentifier]
        request?.response = response as? HTTPURLResponse
        let oversized = response.expectedContentLength > MangaRuntimeHTTP.responseLimit
        if oversized { request?.error = MangaExtensionError.oversized }
        lock.unlock()
        if let response = response as? HTTPURLResponse { saveCookies(response) }
        completionHandler(oversized ? .cancel : .allow)
    }
    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        lock.lock()
        let request = requests[dataTask.taskIdentifier]
        transferred += data.count
        let oversized = (request?.data.count ?? 0) + data.count > MangaRuntimeHTTP.responseLimit || transferred > 64_000_000
        if oversized { request?.error = MangaExtensionError.oversized }
        else { request?.data.append(data) }
        lock.unlock()
        if oversized { dataTask.cancel() }
    }
    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        lock.lock(); let request = requests.removeValue(forKey: task.taskIdentifier); lock.unlock()
        guard let request else { return }
        request.result.set(data: request.data, response: request.response, error: request.error ?? error)
        request.semaphore.signal()
    }
    func request(_ input: UnsafePointer<CChar>) -> UnsafeMutablePointer<CChar>? {
        // What the trail calls this request once it is known, and when it began.
        var asked: String?
        let began = Date()
        do {
            if bulkSearch && deferredSiteCheck { throw MangaExtensionError.websiteVerification }
            try checkCancellation()
            guard networking else { throw MangaExtensionError.runtimeFailure }
            let request = try JSONDecoder().decode(Request.self, from: Data(bytes: input, count: strlen(input)))
            let forBrowser = request.method == "AC_BROWSER" && request.url == "ac-manga-browser://command"
            let body = try MangaRuntimeRequestBody.decode(text: request.body, base64: request.bodyBase64,
                                                          limit: forBrowser ? MangaBrowserLimit.command : MangaRuntimeRequestBody.limit)
            if forBrowser, let body {
                if trail != nil || bulkSearch && stepSeconds < Self.bulkPageSeconds,
                   let step = try? JSONDecoder().decode(MangaTrailBrowserStep.self, from: body) {
                    asked = "Web view \(step.op)" + (step.url.map { " " + MangaRequestTrail.address($0) } ?? "")
                    if step.op == "load" {
                        trail?.add(asked ?? "")
                        if bulkSearch { lock.lock(); stepSeconds = Self.bulkPageSeconds; lock.unlock() }
                    }
                }
                let data: Data
                do { data = try browser.request(body, remaining: deadline.timeIntervalSinceNow) }
                catch MangaExtensionError.websiteVerification {
                    lock.lock(); siteCheckRequested = true; lock.unlock()
                    throw MangaExtensionError.websiteVerification
                }
                let result = try JSONSerialization.data(withJSONObject: ["code": 200, "headers": [], "bodyBase64": data.base64EncodedString()])
                return String(decoding: result, as: UTF8.self).withCString { strdup($0) }
            }
            guard ["GET", "POST", "HEAD", "PUT", "PATCH", "DELETE", "OPTIONS"].contains(request.method) else { throw MangaExtensionError.sourceUnavailable }
            guard let url = validURL(request.url) else {
                asked = "\(request.method) \(MangaRequestTrail.address(request.url))"
                throw refusal(request.url)
            }
            asked = "\(request.method) \(MangaRequestTrail.address(url.absoluteString))"
            trail?.asked(asked ?? "")
            lock.lock(); requestCount += 1; let count = requestCount; lock.unlock()
            guard count <= MangaExtensionError.maxRequestsPerStep else { throw MangaExtensionError.requestLimit }
            var outbound = URLRequest(url: url); outbound.httpMethod = request.method
            outbound.httpBody = body
            outbound.timeoutInterval = max(1, min(30, deadline.timeIntervalSinceNow))
            outbound.setValue(MangaSourceCookieJar.browserUserAgent, forHTTPHeaderField: "User-Agent")
            for pair in request.headers where pair.count == 2 {
                guard !["host", "content-length", "connection", "accept-encoding"].contains(pair[0].lowercased()) else { continue }
                outbound.setValue(pair[1], forHTTPHeaderField: pair[0])
            }
            applyCookies(to: &outbound)
            let readable = request.method == "GET" && request.stay != true && MangaWebsiteReader.mayTry(source: sourceKey, url: url)
            var (data, response) = (Data(), HTTPURLResponse())
            var throughPage = false
            if !readable || !MangaWebsiteReader.isNeeded(source: sourceKey, url: url) {
                (data, response) = try answer(outbound, stays: request.stay == true)
                if readable, MangaWebsiteCheck.isBlock(response, body: data) {
                    trail?.add("\(asked ?? "") → blocked; asking through a web page behind the app")
                    MangaWebsiteReader.wasBlocked(source: sourceKey, url: url)
                    throughPage = true
                }
            } else { throughPage = true }
            if throughPage { (data, response) = try readThroughPage(url, headers: request.headers) }
            let headers = response.allHeaderFields.compactMap { key, value -> [String]? in
                guard let key = key as? String else { return nil }; return [key, String(describing: value)]
            }.filter { !["content-encoding", "content-length"].contains($0[0].lowercased()) }
            if response.statusCode >= 400 {
                let blocked = MangaWebsiteCheck.isBlock(response, body: data)
                let challenge = !blocked && MangaWebsiteCheck.isChallenge(response, body: data)
                if challenge {
                    if bulkSearch {
                        lock.lock(); siteCheckRequested = true; lock.unlock()
                    }
                    MangaWebsiteCheck.noteChallenge(source: sourceKey, url: MangaWebsiteCheck.verificationPage(for: url, response: response, body: data))
                }
                if blocked {
                    if throughPage { MangaWebsiteReader.pageWasBlocked(source: sourceKey, url: url) }
                    record(MangaExtensionError.websiteBlocked)
                }
                else if challenge { record(MangaExtensionError.websiteVerification) }
                else { record(MangaRuntimeIssue(kind: "httpStatus", status: response.statusCode)) }
            }
            // The app can't load pictures by itself where its own requests are blocked.
            if !throughPage, (200..<300).contains(response.statusCode) {
                let headers = request.headers.filter { $0.count == 2 }.map { SourcePictureRequests.Header($0[0], $0[1]) }
                if let witness { witness.saw(url, headers: headers, data: data) }
                else if request.method == "GET" { MangaRuntime.pictureRequests.note(source: sourceKey, url: url, headers: headers, kind: .website) }
            }
            if let trail, let asked {
                let type = response.value(forHTTPHeaderField: "Content-Type")?.split(separator: ";").first
                    .map { $0.trimmingCharacters(in: .whitespaces) } ?? "no type"
                var line = "\(asked) → \(response.statusCode) \(type), \(MangaRequestTrail.size(data.count)), \(MangaRequestTrail.milliseconds(since: began)) ms"
                if let final = response.url?.absoluteString, final != url.absoluteString { line += ", ended at " + MangaRequestTrail.address(final) }
                if throughPage { line += ", through a web page behind the app" }
                if let title = MangaRequestTrail.title(data, type: type) { line += " “\(title)”" }
                trail.add(line, answering: asked)
            }
            var payload: [String: Any] = ["code": response.statusCode, "headers": headers, "bodyBase64": data.base64EncodedString()]
            // Where any redirects ended: extensions read response.request.url
            // (MangaKatana's single-result search lands on the series page).
            if let final = response.url?.absoluteString, final != request.url { payload["url"] = final }
            let result = try JSONSerialization.data(withJSONObject: payload)
            return String(data: result, encoding: .utf8).flatMap { strdup($0) }
        } catch {
            let failure = bulkSearch && (error as? URLError)?.code == .timedOut ? deadlineError : error
            record(failure)
            if let trail, let asked {
                trail.add("\(asked) → failed after \(MangaRequestTrail.milliseconds(since: began)) ms: \(MangaRequestTrail.reason(error))", answering: asked)
            }
            return strdup("{\"code\":599,\"headers\":[],\"bodyBase64\":\"\"}")
        }
    }
    /// Where the website blocks the app's own request (`MangaWebsiteReader`).
    private func readThroughPage(_ url: URL, headers: [[String]]) throws -> (Data, HTTPURLResponse) {
        if bulkSearch { lock.lock(); stepSeconds = Self.bulkPageSeconds; lock.unlock() }
        let result = MangaPageResult(), source = sourceKey
        let seconds = max(1, min(45, deadline.timeIntervalSinceNow))
        let task = Task { @MainActor in
            do { result.set(.success(try await MangaWebsiteReader.read(source: source, url: url, headers: headers, seconds: seconds))) }
            catch { result.set(.failure(error)) }
        }
        let until = Date().addingTimeInterval(seconds + 5)
        while result.semaphore.wait(timeout: .now() + 0.25) == .timedOut {
            do { try checkCancellation() } catch { task.cancel(); throw error }
            guard Date() < until else { task.cancel(); throw URLError(.timedOut) }
        }
        switch try result.get() {
        case .page(let data, let response):
            lock.lock(); transferred += data.count; let oversized = transferred > 64_000_000; lock.unlock()
            if oversized { throw MangaExtensionError.oversized }
            return (data, response)
        case .blocked:
            MangaWebsiteReader.pageWasBlocked(source: sourceKey, url: url)
            throw MangaExtensionError.websiteBlocked
        case .check:
            if bulkSearch { lock.lock(); siteCheckRequested = true; lock.unlock() }
            MangaWebsiteCheck.noteChallenge(source: sourceKey, url: url)
            throw MangaExtensionError.websiteVerification
        }
    }
    private func answer(_ outbound: URLRequest, stays: Bool) throws -> (Data, HTTPURLResponse) {
        do { return try send(outbound, stays: stays) }
        // The website had closed a connection that was kept.
        catch let error as URLError where error.code == .networkConnectionLost && ["GET", "HEAD"].contains(outbound.httpMethod ?? "GET") {
            try checkCancellation()
            return try send(outbound, stays: stays)
        }
    }
    private func send(_ outbound: URLRequest, stays: Bool) throws -> (Data, HTTPURLResponse) {
        let pending = MangaNetworkRequest()
        pending.stays = stays
        var made: URLSessionDataTask?
        // One that was closed in between is replaced by the pool.
        for _ in 0..<3 where made == nil { made = MangaSourceConnection.of(sourceKey).task(outbound, for: self) }
        guard let task = made else { throw URLError(.cannotConnectToHost) }
        lock.lock(); pending.task = task; requests[task.taskIdentifier] = pending; let late = stopped; lock.unlock()
        // Cancelled while it was being made.
        if late { task.cancel() }
        task.resume()
        let wait = deadline.timeIntervalSinceNow
        guard pending.semaphore.wait(timeout: .now() + max(1, min(122, wait))) == .success else {
            // Waiting stopped at the step's limit, not the website's.
            task.cancel(); throw wait <= 122 ? deadlineError : URLError(.timedOut)
        }
        try checkCancellation()
        return try pending.result.get()
    }
    private func applyCookies(to request: inout URLRequest) {
        guard let url = request.url,
              let header = MangaSourceCookieJar.shared.header(source: sourceKey, url: url) else { return }
        // Explicit source cookies retain precedence. Session cookies otherwise
        // follow the same domain/path rules on initial requests and redirects.
        request.setValue(MangaSourceCookieJar.merging(explicit: request.value(forHTTPHeaderField: "Cookie"), session: header), forHTTPHeaderField: "Cookie")
        if header.split(separator: ";").contains(where: { $0.trimmingCharacters(in: .whitespaces).hasPrefix("cf_clearance=") }) {
            request.setValue(MangaSourceCookieJar.browserUserAgent, forHTTPHeaderField: "User-Agent")
        }
    }
    private func saveCookies(_ response: HTTPURLResponse) {
        guard let url = response.url else { return }
        let headers = response.allHeaderFields.reduce(into: [String: String]()) { result, pair in
            if let key = pair.key as? String { result[key] = String(describing: pair.value) }
        }
        try? lifetime.perform { MangaSourceCookieJar.shared.receive(source: sourceKey, url: url, headers: headers) }
    }
}

/// Mutable buffers are touched only under the owning delegate's lock.
private final class MangaNetworkRequest {
    var task: URLSessionTask?
    var data = Data()
    var response: HTTPURLResponse?
    var error: Error?
    /// The source wants a redirect itself, not the page it leads to.
    var stays = false
    let result = MangaHTTPResult()
    let semaphore = DispatchSemaphore(value: 0)
}

private final class MangaPageResult: @unchecked Sendable {
    let semaphore = DispatchSemaphore(value: 0)
    private let lock = NSLock()
    private var value: Result<MangaWebsiteReader.Answer, Error>?
    func set(_ result: Result<MangaWebsiteReader.Answer, Error>) { lock.lock(); value = result; lock.unlock(); semaphore.signal() }
    func get() throws -> MangaWebsiteReader.Answer {
        lock.lock(); let value = value; lock.unlock()
        guard let value else { throw URLError(.timedOut) }
        return try value.get()
    }
}

private final class MangaHTTPResult: @unchecked Sendable {
    private let lock = NSLock()
    private var value: (Data?, URLResponse?, Error?) = (nil, nil, nil)
    func set(data: Data?, response: URLResponse?, error: Error?) { lock.lock(); value = (data, response, error); lock.unlock() }
    func get() throws -> (Data, HTTPURLResponse) {
        lock.lock(); let (data, response, error) = value; lock.unlock()
        if let error { throw error }
        guard let data, let response = response as? HTTPURLResponse else { throw ServiceError.invalidResponse }
        return (data, response)
    }
}

// Shared by normal HTTPS and internal browser messages. Raw bytes take
// precedence, and invalid raw payloads must never fall back to altered text.
enum MangaRuntimeRequestBody {
    static let limit = 1_000_000

    static func decode(text: String?, base64: String?, limit: Int = limit) throws -> Data? {
        if let base64 {
            guard base64.utf8.count <= ((limit + 2) / 3) * 4,
                  let bytes = Data(base64Encoded: base64), bytes.count <= limit else {
                throw MangaExtensionError.oversized
            }
            return bytes
        }
        guard let text else { return nil }
        guard text.utf8.count <= limit else { throw MangaExtensionError.oversized }
        return Data(text.utf8)
    }
}

/// Recognises bot-check pages (Cloudflare and similar) so the reader can ask
/// for website verification instead of reporting a generic HTTP error.
enum MangaWebsiteCheck {
    private final class Pages: @unchecked Sendable {
        let lock = NSLock()
        var urls: [String: URL] = [:]
    }
    private static let pages = Pages()
    /// The page a source's request was challenged on, so verification opens
    /// there: some sites only guard search or chapter pages, not the home page.
    static func noteChallenge(source: String, url: URL) {
        pages.lock.lock(); pages.urls[source] = url; pages.lock.unlock()
    }
    static func challengedURL(source: String) -> URL? {
        pages.lock.lock(); defer { pages.lock.unlock() }
        return pages.urls[source]
    }
    static func clearChallenge(source: String) {
        pages.lock.lock(); pages.urls[source] = nil; pages.lock.unlock()
    }
    /// The page to open for verification. An API that answers with a JSON
    /// captcha error is no page a person can complete: open the check page
    /// it names (Comix: `"challenge":"/@waf/challenge"`), else the site's
    /// front page. HTML challenges open where they happened.
    static func verificationPage(for url: URL, response: HTTPURLResponse, body: Data) -> URL {
        let type = response.value(forHTTPHeaderField: "Content-Type")?.lowercased() ?? ""
        let first = body.prefix(256).first { ![9, 10, 13, 32].contains($0) }
        guard type.contains("json") || first == UInt8(ascii: "{") || first == UInt8(ascii: "[") else { return url }
        if let object = try? JSONSerialization.jsonObject(with: body) as? [String: Any] {
            for key in ["challenge", "challenge_url", "challengeUrl", "challenge_path", "challengePath"] {
                guard let value = object[key] as? String,
                      let page = URL(string: value, relativeTo: url)?.absoluteURL,
                      ["http", "https"].contains(page.scheme?.lowercased() ?? ""),
                      page.host?.lowercased() == url.host?.lowercased() else { continue }
                return page
            }
        }
        var front = URLComponents()
        front.scheme = url.scheme; front.host = url.host; front.port = url.port; front.path = "/"
        return front.url ?? url
    }
    /// Cloudflare's "Sorry, you have been blocked" page. Its title, "Attention
    /// Required!", was also that of an older captcha page, so the words decide.
    static func isBlock(_ response: HTTPURLResponse, body: Data) -> Bool {
        guard [403, 429, 503].contains(response.statusCode),
              response.value(forHTTPHeaderField: "cf-mitigated")?.lowercased() != "challenge" else { return false }
        let text = String(decoding: body.prefix(32_768), as: UTF8.self).lowercased()
        guard text.contains("you have been blocked") || text.contains("data-translate=\"block_headline\"") else { return false }
        return !["_cf_chl_opt", "cf-chl-", "challenge-form", "cf-turnstile", "cf-captcha"].contains { text.contains($0) }
    }
    static func isChallenge(_ response: HTTPURLResponse, body: Data = Data()) -> Bool {
        guard [403, 429, 503].contains(response.statusCode) else { return false }
        if response.value(forHTTPHeaderField: "cf-mitigated")?.lowercased() == "challenge" { return true }
        let server = response.value(forHTTPHeaderField: "Server")?.lowercased() ?? ""
        if server.contains("cloudflare") || server.contains("ddos-guard") { return true }
        return isChallengeBody(body)
    }

    /// Only the start of the page is inspected: challenge pages and API
    /// captcha answers (MangaFire's `captcha_required`) announce themselves early.
    static func isChallengeBody(_ body: Data) -> Bool {
        let text = String(decoding: body.prefix(4_096), as: UTF8.self).lowercased()
        return ["\"captcha_required\"", "<title>just a moment", "challenge-platform", "cf-chl-", "ddos-guard"]
            .contains { text.contains($0) }
    }
}
