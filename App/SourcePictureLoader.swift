import Foundation
import AnimeCore

/// Loads a source's pictures straight from its website, several at once, with
/// the headers and the session the source itself uses. The source loads one
/// after another, so a page of covers used to fill in slowly, one by one.
/// Whatever can't be loaded this way still goes through the source.
final class SourcePictureLoader: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    static let shared = SourcePictureLoader()
    private let requests: SourcePictureRequests
    private let jar: MangaSourceCookieJar
    private let lock = NSLock()
    private var owned: URLSession?
    private var trials = PageTrials()
    private var paces: [String: RequestPace] = [:]
    /// Hosts that failed a moment ago, by when.
    private var failing: [String: Date] = [:]
    /// Sources by task, for the cookies of a redirect.
    private var sources: [Int: String] = [:]
    private let configuration: URLSessionConfiguration
    init(requests: SourcePictureRequests = MangaRuntime.pictureRequests, jar: MangaSourceCookieJar = .shared, configuration: URLSessionConfiguration? = nil) {
        self.requests = requests; self.jar = jar
        let value = configuration ?? .ephemeral
        value.urlCredentialStorage = nil; value.urlCache = nil
        value.httpShouldSetCookies = false; value.httpCookieStorage = nil
        value.timeoutIntervalForRequest = 25; value.timeoutIntervalForResource = 90
        value.httpMaximumConnectionsPerHost = 6
        self.configuration = value
    }
    private var session: URLSession {
        lock.lock(); defer { lock.unlock() }
        if let owned { return owned }
        let value = URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
        AppNetworkSessions.shared.register(value)
        owned = value
        return value
    }

    func data(source: String, address: String, kind: SourcePictureRequests.Kind, through load: @Sendable () async throws -> Data) async throws -> Data {
        guard let picture = SourcePictureAddress(address), let url = MangaRuntime.publicAddress(picture.url.absoluteString) else { return try await load() }
        guard kind == .page else {
            guard let headers = requests.headers(source: source, url: url) else { return try await load() }
            return try await data(source: source, picture: picture, url: url, headers: headers, kind: kind, through: load)
        }
        let urgent = !MangaRuntime.quietSourceLoad
        while true {
            switch requests.pagePlan(source: source, url: url) {
            case .source: return try await load()
            case .direct(let headers): return try await data(source: source, picture: picture, url: url, headers: headers, kind: kind, through: load)
            case .trial(let chapter, let seen):
                if begin(chapter, seen: seen, urgent: urgent) {
                    defer { end(chapter, urgent: urgent) }
                    return try await load()
                }
                // The first pages show in a moment whether this one can come beside them.
                try await Task.sleep(for: .milliseconds(50))
            }
        }
    }
    private func begin(_ chapter: String, seen: Int, urgent: Bool) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return trials.begin(chapter, seen: seen, urgent: urgent)
    }
    private func end(_ chapter: String, urgent: Bool) {
        lock.lock(); defer { lock.unlock() }
        trials.end(chapter, urgent: urgent)
    }

    private func data(source: String, picture: SourcePictureAddress, url: URL, headers: [SourcePictureRequests.Header],
                      kind: SourcePictureRequests.Kind, through load: @Sendable () async throws -> Data) async throws -> Data {
        do {
            if !picture.others.isEmpty { try await waitForTurn(source) }
            return try await anyHost(source: source, picture: picture, headers: headers)
        }
        catch is CancellationError { throw CancellationError() }
        catch let error where MangaExtensionError.needsWebsiteVerification(error) { throw error }
        catch let error as URLError where error.code == .cancelled { throw CancellationError() }
        // The connection, not the way it was asked.
        catch let error as URLError where [.notConnectedToInternet, .networkConnectionLost, .timedOut, .dataNotAllowed].contains(error.code) { throw error }
        // The source would ask the same hosts again, one after another.
        catch let error where !picture.others.isEmpty && (error is URLError || SourceRetry.passes(error)) { throw error }
        catch {
            try Task.checkCancellation()
            // The website wants to be asked in the source's own way.
            let data = try await load()
            // One missing picture says nothing about the others, and neither
            // does a server that stumbled.
            if PictureBytes.isPicture(data), !SourceRetry.passes(error) { requests.onlySource(source, url: url, kind: kind) }
            return data
        }
    }
    /// The sources that name other hosts ask for two pages a second at most, and
    /// so does the app. What someone is looking at goes first.
    private func waitForTurn(_ source: String) async throws {
        let quiet = MangaRuntime.quietSourceLoad
        while let wait = nextTurn(source) { try await Task.sleep(for: .seconds(wait + (quiet ? 0.05 : 0))) }
    }
    private func nextTurn(_ source: String) -> TimeInterval? {
        lock.lock(); defer { lock.unlock() }
        if paces.count > 40 { paces = [:] }
        return paces[source, default: RequestPace(permits: 2)].wait(now: ProcessInfo.processInfo.systemUptime)
    }
    private func anyHost(source: String, picture: SourcePictureAddress, headers: [SourcePictureRequests.Header]) async throws -> Data {
        let candidates = picture.candidates(avoiding: failingHosts()).compactMap { MangaRuntime.publicAddress($0.absoluteString) }
        var tries = 0
        while true {
            // The same address once more, when it is the only one.
            let url = candidates[min(tries, candidates.count - 1)]
            tries += 1
            do { return try await direct(source: source, url: url, headers: headers, patience: candidates.count > tries ? 10 : nil) }
            catch {
                try Task.checkCancellation()
                let hosts = candidates.count
                if hosts > 1 { avoid(url.host) }
                guard hosts > 1 ? tries < hosts : tries < 2 && SourceRetry.passes(error) else { throw error }
                if hosts == 1 { try await Task.sleep(for: .seconds(1)) }
            }
        }
    }
    private func failingHosts() -> Set<String> {
        lock.lock(); defer { lock.unlock() }
        failing = failing.filter { Date().timeIntervalSince($0.value) < 120 }
        return Set(failing.keys)
    }
    private func avoid(_ host: String?) {
        guard let host = host?.lowercased() else { return }
        lock.lock(); failing[host] = Date(); lock.unlock()
    }

    /// `patience` is how long to wait for a host that isn't the only one.
    private func direct(source: String, url: URL, headers: [SourcePictureRequests.Header], patience: TimeInterval? = nil) async throws -> Data {
        let lifetime = AppDataSession()
        try lifetime.check()
        var request = URLRequest(url: url)
        if let patience { request.timeoutInterval = patience }
        request.setValue(MangaSourceCookieJar.browserUserAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("image/avif,image/webp,image/*;q=0.9,*/*;q=0.5", forHTTPHeaderField: "Accept")
        for header in headers { request.setValue(header.value, forHTTPHeaderField: header.name) }
        addCookies(to: &request, source: source)
        // Another host is worth more than waiting for this one.
        var waits = patience == nil ? [2.0, 5.0] : []
        while true {
            let (data, response) = try await answer(request, source: source, lifetime: lifetime)
            if (200..<300).contains(response.statusCode) {
                guard data.count <= 16_000_000, PictureBytes.isPicture(data) else { throw ArtworkError.invalidData }
                return data
            }
            // Only a check that says so: a plain refusal can mean the source asks differently.
            if !MangaWebsiteCheck.isBlock(response, body: data), response.value(forHTTPHeaderField: "cf-mitigated")?.lowercased() == "challenge" || MangaWebsiteCheck.isChallengeBody(data) {
                MangaWebsiteCheck.noteChallenge(source: source, url: MangaWebsiteCheck.verificationPage(for: url, response: response, body: data))
                throw MangaExtensionError.websiteVerification
            }
            // Asked for too many at once: later, as it says.
            guard response.statusCode == 429, !waits.isEmpty else { throw MangaRuntimeIssue(kind: "httpStatus", status: response.statusCode) }
            let asked = response.value(forHTTPHeaderField: "Retry-After").flatMap(Double.init) ?? 0
            try await Task.sleep(for: .seconds(min(15, max(asked, waits.removeFirst())) + .random(in: 0...1)))
        }
    }
    private func answer(_ request: URLRequest, source: String, lifetime: AppDataSession) async throws -> (Data, HTTPURLResponse) {
        let session = session
        let running = MangaPictureTask()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let task = session.dataTask(with: request) { [weak self] data, response, error in
                    self?.forget(running)
                    if let error { continuation.resume(throwing: error); return }
                    guard let data, let response = response as? HTTPURLResponse else { continuation.resume(throwing: ServiceError.invalidResponse); return }
                    self?.saveCookies(response, source: source, lifetime: lifetime)
                    continuation.resume(returning: (data, response))
                }
                lock.lock(); sources[task.taskIdentifier] = source; lock.unlock()
                running.start(task)
            }
        } onCancel: { running.cancel() }
    }
    private func forget(_ running: MangaPictureTask) {
        guard let id = running.identifier else { return }
        lock.lock(); sources[id] = nil; lock.unlock()
    }
    private func addCookies(to request: inout URLRequest, source: String) {
        guard let url = request.url, let header = jar.header(source: source, url: url) else { return }
        request.setValue(MangaSourceCookieJar.merging(explicit: request.value(forHTTPHeaderField: "Cookie"), session: header), forHTTPHeaderField: "Cookie")
        // A passed check belongs to the browser that passed it.
        if header.contains("cf_clearance=") { request.setValue(MangaSourceCookieJar.browserUserAgent, forHTTPHeaderField: "User-Agent") }
    }
    private func saveCookies(_ response: HTTPURLResponse, source: String, lifetime: AppDataSession) {
        guard let url = response.url else { return }
        let headers = response.allHeaderFields.reduce(into: [String: String]()) { result, pair in
            if let key = pair.key as? String { result[key] = String(describing: pair.value) }
        }
        try? lifetime.perform { jar.receive(source: source, url: url, headers: headers) }
    }
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        guard let url = request.url, let safe = MangaRuntime.publicAddress(url.absoluteString) else { completionHandler(nil); return }
        lock.lock(); let source = sources[task.taskIdentifier]; lock.unlock()
        var next = request
        next.url = safe
        next.setValue(nil, forHTTPHeaderField: "Cookie")
        if safe.host?.lowercased() != response.url?.host?.lowercased() {
            // What was meant for one host never goes to another.
            let open = ["user-agent", "accept", "accept-language", "referer"]
            next.allHTTPHeaderFields = next.allHTTPHeaderFields?.filter { open.contains($0.key.lowercased()) }
        }
        if let source {
            saveCookies(response, source: source, lifetime: AppDataSession())
            addCookies(to: &next, source: source)
        }
        completionHandler(next)
    }
}

/// A download its caller can end from any thread, also before it began.
private final class MangaPictureTask: @unchecked Sendable {
    private let lock = NSLock()
    private var task: URLSessionTask?
    private var cancelled = false
    var identifier: Int? { lock.lock(); defer { lock.unlock() }; return task?.taskIdentifier }
    func start(_ value: URLSessionTask) {
        lock.lock(); task = value; let stop = cancelled; lock.unlock()
        value.resume()
        if stop { value.cancel() }
    }
    func cancel() { lock.lock(); cancelled = true; let value = task; lock.unlock(); value?.cancel() }
}
