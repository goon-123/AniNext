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
        guard let url = MangaRuntime.publicAddress(address),
              let headers = kind == .page ? requests.pageHeaders(source: source, url: url) : requests.headers(source: source, url: url) else {
            return try await load()
        }
        do { return try await direct(source: source, url: url, headers: headers) }
        catch is CancellationError { throw CancellationError() }
        catch let error where MangaExtensionError.needsWebsiteVerification(error) { throw error }
        catch let error as URLError where error.code == .cancelled { throw CancellationError() }
        // The connection, not the way it was asked.
        catch let error as URLError where [.notConnectedToInternet, .networkConnectionLost, .timedOut, .dataNotAllowed].contains(error.code) { throw error }
        catch {
            try Task.checkCancellation()
            // The website wants to be asked in the source's own way.
            let data = try await load()
            // One missing picture says nothing about the others.
            if PictureBytes.isPicture(data) { requests.onlySource(source, url: url, kind: kind) }
            return data
        }
    }

    private func direct(source: String, url: URL, headers: [SourcePictureRequests.Header]) async throws -> Data {
        let lifetime = AppDataSession()
        try lifetime.check()
        var request = URLRequest(url: url)
        request.setValue(MangaSourceCookieJar.browserUserAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("image/avif,image/webp,image/*;q=0.9,*/*;q=0.5", forHTTPHeaderField: "Accept")
        for header in headers { request.setValue(header.value, forHTTPHeaderField: header.name) }
        addCookies(to: &request, source: source)
        var waits = [2.0, 5.0]
        while true {
            let (data, response) = try await answer(request, source: source, lifetime: lifetime)
            if (200..<300).contains(response.statusCode) {
                guard data.count <= 16_000_000, PictureBytes.isPicture(data) else { throw ArtworkError.invalidData }
                return data
            }
            // Only a check that says so: a plain refusal can mean the source asks differently.
            if response.value(forHTTPHeaderField: "cf-mitigated")?.lowercased() == "challenge" || MangaWebsiteCheck.isChallengeBody(data) {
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
