import XCTest
import AnimeCore
@testable import AnimeCompanion

/// Covers loaded beside each other, straight from an owned website that only
/// exists in the test.
final class SourcePictureLoaderTests: XCTestCase {
    private static let picture = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]) + Data(repeating: 7, count: 64)
    private let cover = "https://img.owned-pictures.example/covers/1.png"
    private var requests = SourcePictureRequests()
    private var jar = MangaSourceCookieJar()

    override func tearDown() { OwnedWebsite.answer = nil; super.tearDown() }

    private func loader() -> SourcePictureLoader {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [OwnedWebsite.self]
        return SourcePictureLoader(requests: requests, jar: jar, configuration: configuration)
    }
    private func know(_ source: String) {
        requests.note(source: source, url: URL(string: "https://owned-pictures.example/list")!,
                      headers: [.init("Referer", "https://owned-pictures.example/")], kind: .website)
    }

    func testACoverComesStraightFromTheWebsiteWithTheSourcesHeadersAndSession() async throws {
        know("direct")
        let cookie = try XCTUnwrap(HTTPCookie(properties: [.name: "cf_clearance", .value: "owned", .domain: ".owned-pictures.example", .path: "/", .secure: "TRUE"]))
        jar.replace(source: "direct", cookies: [cookie])
        let seen = Seen()
        OwnedWebsite.answer = { request in seen.add(request); return (200, ["Content-Type": "image/png"], Self.picture) }
        let data = try await loader().data(source: "direct", address: cover, kind: .cover) { XCTFail("The source wasn't needed"); return Data() }
        XCTAssertEqual(data, Self.picture)
        let request = try XCTUnwrap(seen.all.first)
        XCTAssertEqual(request.value(forHTTPHeaderField: "Referer"), "https://owned-pictures.example/")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Cookie"), "cf_clearance=owned")
        XCTAssertEqual(request.value(forHTTPHeaderField: "User-Agent"), MangaSourceCookieJar.browserUserAgent)
    }
    func testCoversOfOneSourceLoadBesideEachOther() async throws {
        know("many")
        let together = Together(4)
        OwnedWebsite.answer = { _ in XCTAssertTrue(together.arrive(), "Four were never under way at once"); return (200, [:], Self.picture) }
        let loader = loader()
        try await withThrowingTaskGroup(of: Data.self) { group in
            for index in 0..<4 {
                group.addTask { try await loader.data(source: "many", address: "https://img.owned-pictures.example/covers/\(index).png", kind: .cover) { Data() } }
            }
            for try await data in group { XCTAssertEqual(data, Self.picture) }
        }
    }
    func testAWebsiteThatWantsTheSourcesOwnWayGetsItAndIsRemembered() async throws {
        know("own-way")
        let seen = Seen(), used = Seen()
        OwnedWebsite.answer = { request in seen.add(request); return (200, ["Content-Type": "text/html"], Data("<!doctype html><title>Owned</title>".utf8)) }
        let loader = loader()
        for _ in 0..<2 {
            let data = try await loader.data(source: "own-way", address: cover, kind: .cover) { used.add(URLRequest(url: URL(string: "https://owned.example")!)); return Self.picture }
            XCTAssertEqual(data, Self.picture)
        }
        XCTAssertEqual(seen.all.count, 1, "It isn't asked directly again")
        XCTAssertEqual(used.all.count, 2)
    }
    func testAWebsiteCheckIsReportedAndNotAskedAgainThroughTheSource() async {
        know("checked")
        OwnedWebsite.answer = { _ in (403, ["Content-Type": "text/html", "cf-mitigated": "challenge"], Data("<title>Just a moment...</title>".utf8)) }
        do {
            _ = try await loader().data(source: "checked", address: cover, kind: .cover) { XCTFail("The source would be stopped too"); return Data() }
            XCTFail("It has to say so")
        } catch { XCTAssertTrue(MangaExtensionError.needsWebsiteVerification(error)) }
        XCTAssertEqual(MangaRuntime.challengedPage(source: "checked")?.absoluteString, cover)
        MangaRuntime.clearChallengedPage(source: "checked")
    }
    /// What the runtime notes when a source hands a page over as it came.
    private func whole(_ source: String, _ page: Int) -> Data {
        requests.note(source: source, url: URL(string: "https://a1.owned-pictures.example/ch1/\(page).png")!, headers: [], kind: .page)
        return Self.picture
    }
    func testOnlyAChaptersFirstPagesWaitInLineForTheSource() async throws {
        let direct = Seen(), through = Seen()
        OwnedWebsite.answer = { request in direct.add(request); return (200, ["Content-Type": "image/png"], Self.picture) }
        let loader = loader()
        try await withThrowingTaskGroup(of: Data.self) { group in
            for page in 1...6 {
                let address = "https://a1.owned-pictures.example/ch1/\(page).png"
                group.addTask {
                    try await loader.data(source: "opened", address: address, kind: .page) {
                        through.add(URLRequest(url: URL(string: address)!))
                        try await Task.sleep(for: .milliseconds(200))
                        return await self.whole("opened", page)
                    }
                }
            }
            for try await data in group { XCTAssertEqual(data, Self.picture) }
        }
        XCTAssertEqual(through.all.count, 2, "Two show that the chapter's pages come whole")
        XCTAssertEqual(direct.all.count, 4)
    }
    func testAPageItsHostDoesNotHaveComesFromAnotherItsSourceNamed() async throws {
        _ = whole("hosts", 1); _ = whole("hosts", 2)
        let seen = Seen()
        OwnedWebsite.answer = { request in
            seen.add(request)
            return request.url?.host == "a1.owned-pictures.example" ? (503, [:], Data("Busy".utf8)) : (200, ["Content-Type": "image/png"], Self.picture)
        }
        let loader = loader()
        for page in 3...4 {
            let data = try await loader.data(source: "hosts", address: "https://a1.owned-pictures.example/ch1/\(page).png#alt=b2.owned-pictures.example", kind: .page) {
                XCTFail("The source would load them one after another"); return Data()
            }
            XCTAssertEqual(data, Self.picture)
        }
        XCTAssertEqual(seen.all.compactMap { $0.url?.absoluteString }, [
            "https://a1.owned-pictures.example/ch1/3.png", "https://b2.owned-pictures.example/ch1/3.png?r=1",
            "https://b2.owned-pictures.example/ch1/4.png?r=1"
        ], "The host that failed isn't asked first again")
    }
    func testAnUnknownSourceAndANoteForTheSourceGoThroughIt() async throws {
        OwnedWebsite.answer = { _ in XCTFail("Not asked directly"); return (500, [:], Data()) }
        let loader = loader()
        let first = try await loader.data(source: "new", address: cover, kind: .cover) { Self.picture }
        know("noted")
        let second = try await loader.data(source: "noted", address: cover + "#scrambled_4", kind: .cover) { Self.picture }
        let page = try await loader.data(source: "noted", address: "https://img.owned-pictures.example/ch1/1.png", kind: .page) { Self.picture }
        XCTAssertEqual([first, second, page], [Self.picture, Self.picture, Self.picture])
    }
}

final class MangaSessionKeeperTests: XCTestCase {
    private func cookie(_ value: String) -> HTTPCookie {
        HTTPCookie(properties: [.name: "cf_clearance", .value: value, .domain: ".owned.example", .path: "/", .secure: "TRUE", .expires: Date().addingTimeInterval(3600)])!
    }
    func testASessionAndItsCheckAreKeptUntilTheyAreCleared() async {
        let service = "com.animecompanion.source-sessions-test-\(UUID().uuidString)", page = URL(string: "https://owned.example/search")!
        let first = MangaSessionKeeper(service: service)
        first.changed(source: "a", cookies: [cookie("one")])
        first.passed(source: "a", page: page)
        first.flush()
        let kept = await eventually { MangaSessionKeeper(service: service).cookies(source: "a").first?.value == "one" }
        XCTAssertTrue(kept)
        XCTAssertEqual(MangaSessionKeeper(service: service).check(source: "a"), page)
        XCTAssertTrue(MangaSessionKeeper(service: service).cookies(source: "b").isEmpty)
        let second = MangaSessionKeeper(service: service)
        second.move(from: "a", to: "b"); second.forget(source: "a"); second.flush()
        let moved = await eventually { MangaSessionKeeper(service: service).check(source: "b") == page && MangaSessionKeeper(service: service).check(source: "a") == nil }
        XCTAssertTrue(moved)
        try? AppResetKeychain.clear(servicePrefix: service)
        XCTAssertNil(MangaSessionKeeper(service: service).check(source: "b"), "A reset removes it")
    }
    private func eventually(_ test: () -> Bool) async -> Bool {
        for _ in 0..<100 { if test() { return true }; try? await Task.sleep(for: .milliseconds(100)) }
        return false
    }
}

private final class Seen: @unchecked Sendable {
    private let lock = NSLock()
    private var requests: [URLRequest] = []
    func add(_ request: URLRequest) { lock.lock(); requests.append(request); lock.unlock() }
    var all: [URLRequest] { lock.lock(); defer { lock.unlock() }; return requests }
}
/// Lets nobody through until this many are waiting.
private final class Together: @unchecked Sendable {
    private let condition = NSCondition()
    private let wanted: Int
    private var here = 0
    init(_ wanted: Int) { self.wanted = wanted }
    func arrive() -> Bool {
        condition.lock(); defer { condition.unlock() }
        here += 1
        condition.broadcast()
        let end = Date().addingTimeInterval(20)
        while here < wanted { if !condition.wait(until: end) { return false } }
        return true
    }
}
private final class OwnedWebsite: URLProtocol {
    static var answer: ((URLRequest) -> (Int, [String: String], Data))?
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let request = request
        // Off the loader's own thread, so that answers can wait for each other.
        DispatchQueue.global().async { [self] in
            guard let answer = Self.answer, let url = request.url else { client?.urlProtocol(self, didFailWithError: URLError(.badURL)); return }
            let (status, headers, data) = answer(request)
            client?.urlProtocol(self, didReceive: HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers)!, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        }
    }
    override func stopLoading() {}
}
