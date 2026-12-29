import XCTest
@testable import AnimeCore

final class MangaWebsiteChecksTests: XCTestCase {
    private func verdict(_ states: [MangaWebsiteCheckState]) -> (MangaWebsiteCheckWatch.Verdict, Int) {
        var watch = MangaWebsiteCheckWatch()
        for (index, state) in states.enumerated() {
            let verdict = watch.read(state)
            if verdict != .waiting { return (verdict, index + 1) }
        }
        return (.waiting, states.count)
    }

    func testACheckThatClearsItselfPassesOnceTheWebsiteStays() {
        let (result, glances) = verdict([.loading, .challenge, .challenge] + Array(repeating: .clear, count: 10))
        XCTAssertEqual(result, .passed)
        XCTAssertEqual(Double(glances - 3) * MangaWebsiteCheckWatch.interval, 1, "A second of the website itself")
        // A clear moment between two checks is the page reloading.
        XCTAssertEqual(verdict([.challenge, .clear, .clear, .challenge, .clear, .clear, .clear]).0, .waiting)
    }

    func testAWebsiteThatOpensWithoutACheckPassesAfterAWhile() {
        let (result, glances) = verdict(Array(repeating: .clear, count: 10))
        XCTAssertEqual(result, .passed)
        XCTAssertEqual(glances, 7, "Long enough for a check to show up first")
    }

    func testACheckThatWaitsForATapGoesToThePerson() {
        let (result, glances) = verdict(Array(repeating: .challenge, count: 200))
        XCTAssertEqual(result, .needsPerson)
        XCTAssertEqual(Double(glances) * MangaWebsiteCheckWatch.interval, 15, accuracy: 0.01)
    }

    func testABlockedOrSilentWebsiteGoesToThePerson() {
        XCTAssertEqual(verdict([.loading] + Array(repeating: .blocked, count: 8)).0, .needsPerson)
        let (result, glances) = verdict(Array(repeating: .loading, count: 200))
        XCTAssertEqual(result, .needsPerson)
        XCTAssertEqual(Double(glances) * MangaWebsiteCheckWatch.interval, 30, accuracy: 0.01)
    }

    func testANewPassFromTheWebsiteCountsEvenWhereAWidgetStays() {
        var watch = MangaWebsiteCheckWatch()
        XCTAssertEqual(watch.read(.challenge), .waiting)
        XCTAssertEqual(watch.read(.challenge, cleared: true), .passed)
        var blocked = MangaWebsiteCheckWatch()
        XCTAssertEqual(blocked.read(.blocked, cleared: true), .waiting)
    }

    /// Temple Scan's page stayed on its website's check, and the source asked it
    /// for titles for two minutes.
    func testAPageThatGoesNowhereIsGivenUp() {
        func seconds(until verdict: SourcePageWatch.Verdict, onCheck: Bool, step: Double = 1, moves: (Int) -> Bool = { _ in false }) -> Int? {
            var watch = SourcePageWatch()
            return (1...300).first { watch.look(after: step, onCheck: onCheck, moved: moves($0)) == verdict }
        }
        XCTAssertEqual(seconds(until: .check, onCheck: true), 12)
        XCTAssertEqual(seconds(until: .check, onCheck: true, moves: { _ in true }), 12, "A check keeps loading things")
        XCTAssertEqual(seconds(until: .stalled, onCheck: false), 45)
        XCTAssertNil(seconds(until: .stalled, onCheck: false, moves: { $0 % 40 == 0 }), "A slow page that does something is waited for")
        // Away for an hour: that look counts for two seconds.
        XCTAssertEqual(seconds(until: .stalled, onCheck: false, step: 3_600), 23)
        // The check let the browser through by itself.
        var passed = SourcePageWatch()
        for _ in 0..<11 { XCTAssertEqual(passed.look(after: 1, onCheck: true, moved: false), .waiting) }
        XCTAssertEqual(passed.look(after: 1, onCheck: false, moved: true), .waiting)
        for _ in 0..<11 { XCTAssertEqual(passed.look(after: 1, onCheck: true, moved: false), .waiting) }
    }

    func testSourcesOnOneWebsiteShareAVisit() {
        func source(_ id: String, _ page: String) -> MangaWebsiteVisit.Source {
            .init(id: id, key: "key-" + id, page: URL(string: page)!)
        }
        let visits = MangaWebsiteVisit.plan([
            source("a-en", "https://www.owned.example/search?q=1"), source("b", "https://other.example/"),
            source("a-fr", "https://owned.example/"), source("a-en", "https://owned.example/")
        ])
        XCTAssertEqual(visits.map(\.host), ["owned.example", "other.example"])
        XCTAssertEqual(visits[0].sources.map(\.id), ["a-en", "a-fr"])
        XCTAssertEqual(visits[0].page.absoluteString, "https://www.owned.example/search?q=1", "The page that was challenged")
    }

    func testAWebsiteIsTriedOnceInTenMinutes() {
        let start = Date(timeIntervalSince1970: 1_000_000)
        var attempts = MangaWebsiteAttempts()
        XCTAssertTrue(attempts.mayTry("owned.example", now: start))
        attempts.began("owned.example", now: start)
        XCTAssertFalse(attempts.mayTry("owned.example", now: start.addingTimeInterval(599)))
        XCTAssertTrue(attempts.mayTry("owned.example", now: start.addingTimeInterval(600)))
        XCTAssertTrue(attempts.mayTry("other.example", now: start))
        XCTAssertFalse(attempts.justPassed("owned.example", now: start))
        attempts.passed("owned.example", now: start)
        XCTAssertTrue(attempts.justPassed("owned.example", now: start.addingTimeInterval(60)))
        XCTAssertFalse(attempts.justPassed("owned.example", within: 20, now: start.addingTimeInterval(60)))
        attempts.began("owned.example", now: start.addingTimeInterval(700))
        XCTAssertFalse(attempts.justPassed("owned.example", now: start.addingTimeInterval(701)), "A new visit starts over")
        attempts.forgot("owned.example")
        XCTAssertTrue(attempts.mayTry("owned.example", now: start.addingTimeInterval(702)), "It wasn't needed after all")
    }
}
