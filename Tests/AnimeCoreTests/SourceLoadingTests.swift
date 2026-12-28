import XCTest
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import AnimeCore

/// Runs a queue's work by hand, one job at a time, so the order is certain.
private final class Hands: @unchecked Sendable {
    private let lock = NSLock()
    private var started: [@Sendable () -> Void] = []
    private(set) var log: [String] = []
    func take(_ work: @escaping @Sendable () -> Void) { lock.lock(); started.append(work); lock.unlock() }
    func note(_ text: String) { lock.lock(); log.append(text); lock.unlock() }
    var running: Int { lock.lock(); defer { lock.unlock() }; return started.count }
    /// Finishes the job that started first.
    func finish(_ index: Int = 0) { lock.lock(); let work = started.remove(at: index); lock.unlock(); work() }
}

final class SourceWorkQueueTests: XCTestCase {
    private func queue(quiet: Int = 4, waiting: Int = 3) -> (SourceWorkQueue, Hands) {
        let hands = Hands()
        return (SourceWorkQueue(quietAtOnce: quiet, waitingAtOnce: waiting) { hands.take($0) }, hands)
    }

    func testOneSourceDoesOneThingAtATimeAndOthersRunBeside() {
        let (queue, hands) = queue()
        for name in ["a1", "a2", "b1"] { queue.add(source: String(name.prefix(1)), urgency: .quiet) { hands.note(name) } }
        XCTAssertEqual(hands.running, 2)
        hands.finish(1)
        XCTAssertEqual(hands.log, ["b1"])
        XCTAssertEqual(hands.running, 1, "a2 still waits for a1")
        hands.finish(); hands.finish()
        XCTAssertEqual(hands.log, ["b1", "a1", "a2"])
    }

    func testWhatSomeoneWaitsForNeverWaitsForOtherSources() {
        let (queue, hands) = queue(quiet: 2)
        for name in ["a", "b", "c", "d"] { queue.add(source: name, urgency: .quiet) { hands.note(name) } }
        XCTAssertEqual(hands.running, 2)
        queue.add(source: "x", urgency: .waiting) { hands.note("x") }
        XCTAssertEqual(hands.running, 3, "It has a place of its own")
        hands.finish(2)
        XCTAssertEqual(hands.log, ["x"])
    }

    func testItGoesAheadOfTheSameSourcesCovers() {
        let (queue, hands) = queue()
        for index in 1...3 { queue.add(source: "a", urgency: .quiet) { hands.note("cover \(index)") } }
        queue.add(source: "a", urgency: .waiting) { hands.note("page") }
        for _ in 0..<4 { hands.finish() }
        XCTAssertEqual(hands.log, ["cover 1", "page", "cover 2", "cover 3"])
    }

    func testReadingGoesBeforeSearchesAndSearchesBeforeCovers() {
        let (queue, hands) = queue(quiet: 1)
        queue.add(source: "z", urgency: .quiet) { hands.note("first") }
        queue.add(source: "a", urgency: .quiet) { hands.note("cover") }
        queue.add(source: "b", urgency: .search) { hands.note("search") }
        queue.add(source: "c", urgency: .reading) { hands.note("chapter") }
        for _ in 0..<4 { XCTAssertEqual(hands.running, 1); hands.finish() }
        XCTAssertEqual(hands.log, ["first", "chapter", "search", "cover"])
    }

    func testACancelledJobDoesNotWaitForItsTurnOrHoldUpOthers() {
        let (queue, hands) = queue()
        queue.add(source: "a", urgency: .quiet) { hands.note("running") }
        let dropped = queue.add(source: "a", urgency: .quiet) { hands.note("dropped") }
        queue.add(source: "a", urgency: .quiet) { hands.note("next") }
        queue.cancel(dropped)
        XCTAssertEqual(queue.pending, 1)
        hands.finish(1)
        XCTAssertEqual(hands.log, ["dropped"], "Its caller hears at once")
        hands.finish(); hands.finish()
        XCTAssertEqual(hands.log, ["dropped", "running", "next"])
        queue.cancel(dropped)
        XCTAssertEqual(hands.running, 0, "Cancelling twice does nothing")
    }

    func testWorkWithoutASourceNeverWaitsForAnother() {
        let (queue, hands) = queue()
        queue.add(source: nil, urgency: .waiting) {}
        queue.add(source: nil, urgency: .waiting) {}
        XCTAssertEqual(hands.running, 2)
    }

    func testManyJobsFromManyThreadsAllRunOneAtATimePerSource() {
        final class Counts: @unchecked Sendable { let lock = NSLock(); var now: [String: Int] = [:]; var most = 0; var done = 0 }
        let queue = SourceWorkQueue(), counts = Counts(), all = expectation(description: "All ran")
        all.expectedFulfillmentCount = 300
        DispatchQueue.concurrentPerform(iterations: 300) { index in
            let source = "s\(index % 7)"
            queue.add(source: source, urgency: index % 3 == 0 ? .waiting : .quiet) {
                counts.lock.lock(); counts.now[source, default: 0] += 1; counts.most = max(counts.most, counts.now[source]!); counts.lock.unlock()
                usleep(200)
                counts.lock.lock(); counts.now[source]! -= 1; counts.done += 1; counts.lock.unlock()
                all.fulfill()
            }
        }
        wait(for: [all], timeout: 60)
        XCTAssertEqual(counts.most, 1)
        XCTAssertEqual(counts.done, 300)
    }
}

final class SourcePictureRequestsTests: XCTestCase {
    private typealias Header = SourcePictureRequests.Header
    private func url(_ text: String) -> URL { URL(string: text)! }
    private let site = [Header("Referer", "https://owned.example/"), Header("User-Agent", "Owned/1"), Header("Cookie", "private=1"),
                        Header("Authorization", "Bearer private")]

    func testCoversUseWhatTheWebsiteWasAskedWithAndNothingPrivate() {
        let requests = SourcePictureRequests(), cover = url("https://img.owned.example/covers/1.jpg")
        XCTAssertNil(requests.headers(source: "a", url: cover), "Nothing is known yet")
        requests.note(source: "a", url: url("https://owned.example/list?page=1"), headers: site, kind: .website)
        XCTAssertEqual(requests.headers(source: "a", url: cover), [Header("Referer", "https://owned.example/"), Header("User-Agent", "Owned/1")])
        XCTAssertNil(requests.headers(source: "b", url: cover), "Each source has its own")
        XCTAssertNil(requests.headers(source: "a", url: url("https://img.owned.example/covers/1.jpg#scrambled")), "A note for the source")
    }

    func testACoversOwnHeadersStayWithItsHost() {
        let requests = SourcePictureRequests()
        requests.note(source: "a", url: url("https://img.owned.example/covers/1.jpg"), headers: site + [Header("X-Key", "1")], kind: .cover)
        XCTAssertEqual(requests.headers(source: "a", url: url("https://img.owned.example/covers/2.jpg"))?.map(\.name), ["Referer", "User-Agent", "Authorization", "X-Key"])
        XCTAssertEqual(requests.headers(source: "a", url: url("https://other.example/covers/2.jpg"))?.map(\.name), ["Referer", "User-Agent"])
    }

    func testAHostTheAppCannotAskStaysWithTheSource() {
        let requests = SourcePictureRequests(), cover = url("https://img.owned.example/covers/1.jpg")
        requests.note(source: "a", url: url("https://owned.example/"), headers: site, kind: .website)
        requests.onlySource("a", url: cover, kind: .cover)
        XCTAssertNil(requests.headers(source: "a", url: cover))
        XCTAssertNotNil(requests.headers(source: "a", url: url("https://owned.example/1.jpg")))
    }

    func testAChaptersPagesHaveToComeWholeTwiceInTheSameFolder() {
        let requests = SourcePictureRequests()
        let third = url("https://img.owned.example/ch1/3.jpg")
        requests.note(source: "a", url: url("https://owned.example/"), headers: site, kind: .website)
        XCTAssertNil(requests.pageHeaders(source: "a", url: third))
        requests.note(source: "a", url: url("https://img.owned.example/ch1/1.jpg"), headers: site, kind: .page)
        XCTAssertNil(requests.pageHeaders(source: "a", url: third))
        requests.note(source: "a", url: url("https://img.owned.example/ch1/2.jpg"), headers: site, kind: .page)
        XCTAssertEqual(requests.pageHeaders(source: "a", url: third)?.map(\.name), ["Referer", "User-Agent", "Authorization"])
        XCTAssertNil(requests.pageHeaders(source: "a", url: url("https://img.owned.example/ch2/1.jpg")), "The next chapter shows it again")
        XCTAssertNil(requests.pageHeaders(source: "a", url: url("https://img.owned.example/ch1/3.jpg#scrambled_7")))
        // A page the source puts back in order itself.
        requests.onlySource("a", url: third, kind: .page)
        XCTAssertNil(requests.pageHeaders(source: "a", url: third))
        XCTAssertNotNil(requests.headers(source: "a", url: url("https://img.owned.example/cover.jpg")), "Covers there aren't pages")
    }

    func testAPagesOtherHostsAreReadFromItsAddressAndAnyOtherNoteIsTheSources() throws {
        let page = try XCTUnwrap(SourcePictureAddress("https://a1.owned.example/x/1.webp#alt=a1.second.example,b2.owned.example"))
        XCTAssertEqual(page.url.absoluteString, "https://a1.owned.example/x/1.webp")
        XCTAssertEqual(page.others.map(\.absoluteString), ["https://a1.second.example/x/1.webp?r=1", "https://b2.owned.example/x/1.webp?r=2"])
        XCTAssertEqual(page.candidates(avoiding: ["a1.owned.example"]).map { $0.host ?? "" }, ["a1.second.example", "b2.owned.example", "a1.owned.example"])
        XCTAssertEqual(SourcePictureAddress("https://owned.example/1.webp?t=5#alt=second.example")?.others.first?.absoluteString, "https://second.example/1.webp?t=5&r=1")
        XCTAssertEqual(SourcePictureAddress("https://owned.example/1.webp")?.others, [])
        for note in ["scrambled_7", "alt=", "alt=owned", "alt=a.example/x", "alt=a..example", "alt=a.example,5"] {
            XCTAssertNil(SourcePictureAddress("https://owned.example/1.webp#" + note), note)
        }
    }

    func testAPaceKeepsToSoManyInAWhile() {
        var pace = RequestPace(permits: 2)
        XCTAssertNil(pace.wait(now: 10)); XCTAssertNil(pace.wait(now: 10.2))
        XCTAssertEqual(pace.wait(now: 10.5) ?? 0, 0.5, accuracy: 0.001)
        XCTAssertNil(pace.wait(now: 11), "The first is a second ago")
        XCTAssertEqual(pace.wait(now: 11.1) ?? 0, 0.1, accuracy: 0.001)
    }

    func testOnlyAChaptersFirstPagesWaitForTheSource() {
        var trials = PageTrials()
        XCTAssertTrue(trials.begin("ch", seen: 0, urgent: true)); XCTAssertTrue(trials.begin("ch", seen: 0, urgent: true))
        XCTAssertFalse(trials.begin("ch", seen: 0, urgent: true), "Two show enough")
        XCTAssertTrue(trials.begin("other", seen: 0, urgent: true))
        trials.end("ch", urgent: true)
        XCTAssertFalse(trials.begin("ch", seen: 1, urgent: true), "The second is still loading")
        trials.end("ch", urgent: true)
        XCTAssertTrue(trials.begin("ch", seen: 1, urgent: true), "One failed, so another shows it")
        trials.end("ch", urgent: true)
        for _ in 0..<5 { XCTAssertTrue(trials.begin("ch", seen: 0, urgent: true), "It never shows: nobody waits for that") }
        // What someone looks at isn't held up by pages further down.
        XCTAssertTrue(trials.begin("far", seen: 0, urgent: false)); XCTAssertTrue(trials.begin("far", seen: 0, urgent: false))
        XCTAssertFalse(trials.begin("far", seen: 0, urgent: false)); XCTAssertTrue(trials.begin("far", seen: 0, urgent: true))
    }

    func testAChaptersPlanGoesFromTrialToDirect() {
        let requests = SourcePictureRequests(), third = url("https://img.owned.example/ch1/3.jpg")
        guard case .trial(let chapter, 0) = requests.pagePlan(source: "a", url: third) else { return XCTFail("Nothing is known yet") }
        requests.note(source: "a", url: url("https://img.owned.example/ch1/1.jpg"), headers: site, kind: .page)
        XCTAssertEqual(requests.pagePlan(source: "a", url: third), .trial(chapter: chapter, seen: 1))
        requests.note(source: "a", url: url("https://img.owned.example/ch1/2.jpg"), headers: site, kind: .page)
        guard case .direct = requests.pagePlan(source: "a", url: third) else { return XCTFail("Two came whole") }
        requests.onlySource("a", url: third, kind: .page)
        XCTAssertEqual(requests.pagePlan(source: "a", url: third), .source)
    }

    func testPlainHeadersAreKeptBetweenLaunches() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("requests-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        let first = SourcePictureRequests(file: file)
        first.note(source: "a", url: url("https://img.owned.example/1.jpg"), headers: site + [Header("X-Key", "secret-key")], kind: .cover)
        first.flush()
        XCTAssertFalse(try String(contentsOf: file, encoding: .utf8).contains("private"))
        XCTAssertFalse(try String(contentsOf: file, encoding: .utf8).contains("secret-key"))
        let second = SourcePictureRequests(file: file)
        XCTAssertEqual(second.headers(source: "a", url: url("https://img.owned.example/2.jpg"))?.map(\.name), ["Referer", "User-Agent"])
        second.forget(source: "a"); second.flush()
        XCTAssertNil(SourcePictureRequests(file: file).headers(source: "a", url: url("https://img.owned.example/2.jpg")))
    }

    func testPicturesAreToldFromPagesByHowTheyBegin() {
        func data(_ bytes: [UInt8]) -> Data { Data(bytes + Array(repeating: 0, count: 16)) }
        XCTAssertTrue(PictureBytes.isPicture(data([0xFF, 0xD8, 0xFF, 0xE0])))
        XCTAssertTrue(PictureBytes.isPicture(data([0x89, 0x50, 0x4E, 0x47])))
        XCTAssertTrue(PictureBytes.isPicture(Data("RIFF\0\0\0\0WEBPVP8 ".utf8)))
        XCTAssertTrue(PictureBytes.isPicture(Data([0, 0, 0, 0x1C]) + Data("ftypavif0000".utf8)))
        XCTAssertFalse(PictureBytes.isPicture(Data("<!doctype html><title>Owned</title>".utf8)))
        XCTAssertFalse(PictureBytes.isPicture(Data("RIFF\0\0\0\0WAVEfmt ".utf8)))
        XCTAssertFalse(PictureBytes.isPicture(Data()))
    }
}

final class SourceRetryTests: XCTestCase {
    func testACoverIsAskedForAgainAFewTimes() {
        let dropped = URLError(.networkConnectionLost)
        XCTAssertEqual((0..<4).map { SourceRetry.cover(after: $0, dropped) }, [1, 4, 12, nil])
        XCTAssertEqual(SourceRetry.cover(after: 0, CancellationError()), 1, "Someone else's cancelled download")
        XCTAssertNil(SourceRetry.cover(after: 0, MangaExtensionError.websiteVerification), "The check comes first")
        let gone = MangaRuntimeIssue(kind: "httpStatus", status: 404)
        XCTAssertEqual((0..<2).map { SourceRetry.cover(after: $0, gone) }, [1, nil])
    }
    func testOnlyFailuresThatPassAreAskedAgainForAPage() {
        XCTAssertTrue(SourceRetry.passes(URLError(.networkConnectionLost)))
        XCTAssertTrue(SourceRetry.passes(MangaRuntimeIssue(kind: "httpStatus", status: 502)))
        XCTAssertFalse(SourceRetry.passes(URLError(.notConnectedToInternet)), "Nothing changes in a second")
        XCTAssertFalse(SourceRetry.passes(URLError(.timedOut)), "It already waited long enough")
        XCTAssertFalse(SourceRetry.passes(MangaRuntimeIssue(kind: "httpStatus", status: 404)))
        XCTAssertFalse(SourceRetry.passes(MangaExtensionError.websiteVerification))
    }
}

final class SourcePageShelfTests: XCTestCase {
    private func directory() -> URL { FileManager.default.temporaryDirectory.appendingPathComponent("shelf-\(UUID().uuidString)", isDirectory: true) }

    func testTheFirstPageAndTheChaptersOpenTheNextTime() async {
        let folder = directory(); defer { try? FileManager.default.removeItem(at: folder) }
        let shelf = SourcePageShelf(directory: folder)
        let page = SourceMangaPage(mangas: [SourceManga(url: "/one", title: "Owned One")], hasNext: true)
        await shelf.keep(page, source: "a", mode: "popular")
        await shelf.keep(SourceMangaPage(mangas: [], hasNext: false), source: "a", mode: "popular")
        await shelf.keep(MangaBook(manga: page.mangas[0], chapters: [SourceMangaChapter(url: "/one/1", name: "Chapter 1")]), title: "one")
        let next = SourcePageShelf(directory: folder)
        let popular = await next.page(source: "a", mode: "popular"), latest = await next.page(source: "a", mode: "latest")
        XCTAssertEqual(popular?.mangas.map(\.url), ["/one"], "An empty answer doesn't replace what was kept")
        XCTAssertNil(latest)
        let book = await next.book(title: "one"), other = await next.book(title: "two")
        XCTAssertEqual(book?.chapters.map(\.url), ["/one/1"])
        XCTAssertNil(other)
        await next.removeAll()
        let gone = await next.book(title: "one")
        XCTAssertNil(gone)
    }
    func testItKeepsOnlySoMany() async {
        let folder = directory(); defer { try? FileManager.default.removeItem(at: folder) }
        let shelf = SourcePageShelf(directory: folder, limit: 5)
        for index in 0..<45 { await shelf.keep(SourceMangaPage(mangas: [SourceManga(url: "/\(index)", title: "Owned")], hasNext: false), source: "\(index)", mode: "popular") }
        let files = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        XCTAssertLessThanOrEqual(files.count, 24)
        XCTAssertGreaterThanOrEqual(files.count, 5)
    }
}

final class MangaKeptSessionTests: XCTestCase {
    private final class Box: MangaSessionKeeping, @unchecked Sendable {
        var kept: [String: [MangaKeptCookie]] = [:]
        var reads = 0
        func cookies(source: String) -> [HTTPCookie] { reads += 1; return (kept[source] ?? []).compactMap(\.cookie) }
        func changed(source: String, cookies: [HTTPCookie]) { kept[source] = MangaKeptCookie.kept(cookies) }
        func clearAll() { kept = [:] }
    }
    private func cookie(_ name: String, expires: TimeInterval?) -> HTTPCookie {
        var properties: [HTTPCookiePropertyKey: Any] = [.name: name, .value: "owned", .domain: ".owned.example", .path: "/", .secure: "TRUE"]
        if let expires { properties[.expires] = Date().addingTimeInterval(expires) }
        return HTTPCookie(properties: properties)!
    }
    private let page = URL(string: "https://www.owned.example/list")!

    func testAPassedCheckIsStillThereAfterARestart() {
        let box = Box()
        MangaSourceCookieJar(keeper: box).replace(source: "a", cookies: [cookie("cf_clearance", expires: 3600), cookie("visit", expires: nil),
                                                                         cookie("__cf_bm", expires: 1800), cookie("soon", expires: 60)])
        let later = MangaSourceCookieJar(keeper: box)
        XCTAssertEqual(later.header(source: "a", url: page), "cf_clearance=owned", "Only what the website gave an end date")
        XCTAssertNil(later.header(source: "b", url: page))
        _ = later.cookies(source: "a"); _ = later.cookies(source: "b")
        XCTAssertEqual(box.reads, 2, "Each source is read once")
    }
    func testClearingASessionAlsoForgetsWhatWasKept() {
        let box = Box(), jar = MangaSourceCookieJar(keeper: box)
        jar.replace(source: "a", cookies: [cookie("cf_clearance", expires: 3600)])
        jar.clear(source: "a")
        XCTAssertNil(jar.header(source: "a", url: page))
        XCTAssertNil(MangaSourceCookieJar(keeper: box).header(source: "a", url: page))
    }
    func testAnUpdatedSourceGoesOnWithItsSession() {
        let box = Box(), jar = MangaSourceCookieJar(keeper: box)
        jar.replace(source: "old", cookies: [cookie("cf_clearance", expires: 3600)])
        jar.move(from: "old", to: "new")
        XCTAssertEqual(jar.header(source: "new", url: page), "cf_clearance=owned")
        XCTAssertNil(jar.header(source: "old", url: page))
        XCTAssertEqual(MangaSourceCookieJar(keeper: box).header(source: "new", url: page), "cf_clearance=owned")
        XCTAssertNil(MangaSourceCookieJar(keeper: box).header(source: "old", url: page))
    }
    func testAnswersAddToTheKeptSession() {
        let box = Box()
        MangaSourceCookieJar(keeper: box).replace(source: "a", cookies: [cookie("cf_clearance", expires: 3600)])
        let jar = MangaSourceCookieJar(keeper: box)
        jar.receive(source: "a", url: page, headers: ["Set-Cookie": "seen=1; Path=/; Secure; Max-Age=86400"])
        XCTAssertEqual(Set(jar.cookies(source: "a").map(\.name)), ["cf_clearance", "seen"])
        XCTAssertEqual(Set(MangaSourceCookieJar(keeper: box).cookies(source: "a").map(\.name)), ["cf_clearance", "seen"])
    }
}
