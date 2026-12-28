import XCTest

/// Scrolls the pages with many covers while `check-simulator.sh` records what
/// the app is busy with. It checks nothing by itself: read "Scroll profile" in
/// the job's log. Only runs when it's named (docs/ci.md).
final class ScrollProfileUITests: XCTestCase {
    @MainActor private func launch(_ extra: [String] = []) -> XCUIApplication {
        continueAfterFailure = true
        let app = XCUIApplication()
        app.launchArguments = ["--ui-reset-content-preferences", "--ui-phase2-preview", "--ui-customization-preview", "--ui-unified-preview", "--ui-classic-explore",
                               "--ui-redesign-preview", "--ui-news-preview", "--ui-webtoon-preview", "--ui-tracking-preview", "--ui-tour-preview", "--ui-redesign-dark", "--ui-many-dubs", "--ui-log-store-changes"] + extra
        app.launch()
        XCTAssertTrue(app.buttons["home-customize"].waitForExistence(timeout: 60), app.debugDescription)
        return app
    }
    @MainActor private func wait(_ seconds: TimeInterval) {
        _ = XCTWaiter.wait(for: [XCTestExpectation(description: "Settle")], timeout: seconds)
    }
    /// Down and back up, for about as long as the recording takes.
    @MainActor private func profile(_ app: XCUIApplication, _ name: String) {
        // Home and Explore add their rows one after another, which takes a slow Mac a few seconds.
        wait(15)
        let low = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.78)), high = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.25))
        XCTContext.runActivity(named: "Scroll profile begins: \(name)") { _ in
            signal(name + ".on", 130)
            let end = Date().addingTimeInterval(14)
            var down = true, turns = 0
            while Date() < end {
                (down ? low : high).press(forDuration: 0.02, thenDragTo: down ? high : low, withVelocity: 2200, thenHoldForDuration: 0)
                turns += 1; if turns % 3 == 0 { down.toggle() }
            }
        }
        // The recorder works through its report before the next page, and needs the app for it.
        signal(name + ".done", 180)
    }
    /// The recorder's files are on the Mac, which a simulator can read.
    @MainActor private func signal(_ file: String, _ seconds: TimeInterval) {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end, !FileManager.default.fileExists(atPath: "/tmp/aninext-scroll/" + file) { wait(0.5) }
    }

    /// `check-simulator.sh` measured before the tests; this only says whether it worked.
    func testFrames() throws {
        for way in ["long-1", "usual-1", "long-2", "usual-2"] {
            let report = try String(contentsOfFile: "/tmp/aninext-frames/\(way).txt", encoding: .utf8)
            XCTAssertTrue(report.contains(way.hasPrefix("long") ? "Source, " : "Home, "), way + "\n" + report)
        }
    }
    @MainActor func testHomeAndExplore() {
        let app = launch()
        profile(app, "Home")
        app.appTab("Explore").tap()
        XCTAssertTrue(app.buttons["explore-media-anime"].waitForExistence(timeout: 30), app.debugDescription)
        profile(app, "Explore-Anime")
        app.openMangaExplore()
        profile(app, "Explore-Manga")
        // Once more, to see how much two recordings of the same page differ.
        app.appTab("Home").tap(); profile(app, "Home-Again")
    }
    @MainActor func testLibraryShelves() {
        let app = launch(["-library.look.v1", "shelves"])
        app.appTab("My Library").tap()
        XCTAssertTrue(app.librarySection.waitForExistence(timeout: 30), app.debugDescription)
        profile(app, "Library-All")
        app.openLibrarySection("Anime"); profile(app, "Library-Anime")
        // The page behind "See all" is the iPhone's.
        guard XCUIApplication.isPhone else { return }
        app.openLibraryList("library-status-all"); profile(app, "Library-Anime-Everything")
    }
    @MainActor func testLibraryWall() {
        let app = launch(["-library.look.v1", "wall"])
        app.appTab("My Library").tap()
        XCTAssertTrue(app.buttons["library-controls"].waitForExistence(timeout: 30), app.debugDescription)
        profile(app, "Wall-All")
        app.buttons["library-section"].firstMatch.tap()
        let local = app.buttons["library-section-saved"].firstMatch
        XCTAssertTrue(local.waitForExistence(timeout: 15), app.debugDescription); local.tap()
        profile(app, "Wall-Local")
    }
}
