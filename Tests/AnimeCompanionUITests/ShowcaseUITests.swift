import XCTest

/// Films the app for people who don't have it yet: real titles, a made-up
/// account. It checks nothing by itself and only runs when it's named
/// (docs/ci.md); `check-simulator.sh` collects the titles first.
final class ShowcaseUITests: XCTestCase {
    @MainActor private func launch(_ extra: [String] = []) throws -> XCUIApplication {
        guard FileManager.default.fileExists(atPath: "/Users/Shared/aninext-showcase/showcase.json") else { throw XCTSkip("Only filmed when it's asked for by name") }
        continueAfterFailure = true
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["--ui-reset-content-preferences", "--ui-phase2-preview", "--ui-customization-preview", "--ui-unified-preview", "--ui-redesign-preview",
                               "--ui-news-preview", "--ui-community-preview", "--ui-webtoon-preview", "--ui-tracking-preview", "--ui-tour-preview", "--ui-redesign-dark", "--ui-showcase"] + extra
        app.launch()
        XCTAssertTrue(app.buttons["home-customize"].waitForExistence(timeout: 60), app.debugDescription)
        return app
    }
    @MainActor private func capture(_ title: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = (XCUIApplication.isPhone ? "Phone-" : "Pad-") + title; attachment.lifetime = .keepAlways; add(attachment)
    }
    @MainActor private func wait(_ seconds: TimeInterval) {
        _ = XCTWaiter.wait(for: [XCTestExpectation(description: "Settle")], timeout: seconds)
    }
    /// Pictures that overlap by half, so they can be joined into one long page.
    @MainActor private func scroll(_ app: XCUIApplication, _ title: String, steps: Int, settle: TimeInterval = 8) {
        wait(settle); capture("\(title)-1")
        guard steps > 1 else { return }
        for index in 2...steps {
            let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.97, dy: 0.74)), to = app.coordinate(withNormalizedOffset: CGVector(dx: 0.97, dy: 0.36))
            from.press(forDuration: 0.05, thenDragTo: to, withVelocity: 400, thenHoldForDuration: 0.6)
            wait(3); capture("\(title)-\(index)")
        }
    }
    @MainActor private func openLibrary(_ app: XCUIApplication, _ section: String) {
        if XCUIApplication.isPhone { app.openLibrarySection(section); return }
        app.librarySection.tap(); wait(1)
        let choice = app.buttons["library-section-" + (["All": "all", "Anime": "anime", "Local": "saved"][section] ?? "written")]
        if choice.waitForExistence(timeout: 5) { choice.tap() }
    }

    @MainActor func testHome() throws {
        let app = try launch()
        scroll(app, "Home", steps: 6, settle: 15)
    }
    @MainActor func testEditHome() throws {
        let app = try launch()
        wait(8); app.buttons["home-customize"].tap()
        XCTAssertTrue(app.buttons["home-finish-editing"].waitForExistence(timeout: 10)); wait(2); capture("Edit-Home")
    }
    @MainActor func testExploreAnime() throws {
        let app = try launch()
        app.appTab("Explore").tap()
        XCTAssertTrue(app.buttons["explore-media-anime"].waitForExistence(timeout: 30), app.debugDescription)
        scroll(app, "Explore-Anime", steps: 6, settle: 15)
    }
    @MainActor func testAnimePage() throws {
        let app = try launch()
        // It comes first, while a slow Mac is still busy: a tap needs a page that has settled.
        wait(20)
        app.appTab("Explore").tap()
        let title = app.anyPictureTitle
        XCTAssertTrue(title.waitForExistence(timeout: 40), app.debugDescription); wait(6); title.tap()
        scroll(app, "Anime-Page", steps: 5, settle: 15)
    }
    @MainActor func testExploreManga() throws {
        let app = try launch()
        app.appTab("Explore").tap(); app.openMangaExplore()
        scroll(app, "Explore-Manga", steps: 7, settle: 15)
    }
    @MainActor func testSearch() throws {
        let app = try launch()
        app.appTab("Explore").tap(); app.openMangaExplore(); app.openExploreSearch()
        let field = app.storySearchField
        XCTAssertTrue(field.waitForExistence(timeout: 15)); field.tap(); wait(2)
        // A new simulator's keyboard introduces itself over the keys.
        let tip = app.buttons["Continue"]
        if tip.waitForExistence(timeout: 5) { tip.tap(); wait(1) }
        for (index, part) in ["fri", "eren"].enumerated() { field.typeText(part); wait(8); capture("Search-Typing-\(index + 1)") }
        field.typeText("\n"); wait(12); capture("Search")
    }
    @MainActor func testLibrary() throws {
        let app = try launch()
        app.appTab("My Library").tap()
        XCTAssertTrue(app.librarySection.waitForExistence(timeout: 30), app.debugDescription)
        openLibrary(app, "All"); scroll(app, "Library-All", steps: 4, settle: 12)
    }
    @MainActor func testLibrarySections() throws {
        let app = try launch()
        app.appTab("My Library").tap()
        XCTAssertTrue(app.librarySection.waitForExistence(timeout: 30), app.debugDescription)
        openLibrary(app, "Anime"); scroll(app, "Library-Anime", steps: 3)
        for _ in 0..<3 { app.swipeDown() }
        openLibrary(app, "Manga & Novels"); scroll(app, "Library-Manga", steps: 1)
        openLibrary(app, "Local"); scroll(app, "Library-Local", steps: 2)
    }
    @MainActor func testReader() throws {
        let app = try launch()
        app.appTab("My Library").tap()
        XCTAssertTrue(app.librarySection.waitForExistence(timeout: 30), app.debugDescription)
        openLibrary(app, "Local"); wait(5)
        if XCUIApplication.isPhone { app.openLibraryList("saved-category-all"); wait(3) }
        capture("Local-All")
        let linked = app.buttons["manga-saved-title-0"], comic = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'manga-saved-title-' AND label BEGINSWITH 'Pepper'")).firstMatch
        XCTAssertTrue(linked.waitForExistence(timeout: 15), app.debugDescription)
        app.revealInContent(comic); comic.tap()
        XCTAssertTrue(app.buttons["manga-read"].waitForExistence(timeout: 20), app.debugDescription)
        scroll(app, "Series", steps: 2)
        app.buttons["manga-read"].tap()
        scroll(app, "Reader", steps: 6)
    }
    @MainActor func testMangaPage() throws {
        let app = try launch()
        app.appTab("My Library").tap()
        XCTAssertTrue(app.librarySection.waitForExistence(timeout: 30), app.debugDescription)
        openLibrary(app, "Local"); wait(3)
        if XCUIApplication.isPhone { app.openLibraryList("saved-category-all"); wait(3) }
        let linked = app.buttons["manga-saved-title-0"]
        XCTAssertTrue(linked.waitForExistence(timeout: 15), app.debugDescription); app.revealInContent(linked); linked.tap()
        scroll(app, "Manga-Page", steps: 4, settle: 12)
    }
    /// What the Mac collected about a title saved from a source.
    @MainActor private func local(_ index: Int, _ key: String = "title") -> String {
        guard let data = FileManager.default.contents(atPath: "/Users/Shared/aninext-showcase/showcase.json"),
              let value = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let all = value["local"] as? [[String: Any]], index < all.count else { return "" }
        return all[index][key] as? String ?? ""
    }
    @MainActor private func openLocal(_ app: XCUIApplication) {
        app.appTab("My Library").tap()
        XCTAssertTrue(app.librarySection.waitForExistence(timeout: 30), app.debugDescription)
        openLibrary(app, "Local"); wait(4)
        if XCUIApplication.isPhone { app.openLibraryList("saved-category-all"); wait(4) }
    }
    @MainActor private func openCopy(_ app: XCUIApplication, _ index: Int) {
        app.openMangaCollection("sources")
        let source = app.buttons["manga-source-preview-harbor"]
        XCTAssertTrue(source.waitForExistence(timeout: 20), app.debugDescription); app.revealInContent(source); source.tap()
        let card = app.buttons["manga-title-\(index)"]
        XCTAssertTrue(card.waitForExistence(timeout: 20), app.debugDescription); app.revealInContent(card); wait(3)
        capture("Harbor-Source"); card.tap()
        XCTAssertTrue(app.buttons["manga-read"].waitForExistence(timeout: 20), app.debugDescription); wait(4)
    }
    /// Three sources joined in one series.
    @MainActor func testLinkedSources() throws {
        let app = try launch(["--ui-showcase-copies"])
        openLocal(app); capture("Local-Linked")
        let title = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'manga-saved-title-' AND label CONTAINS %@", local(0))).firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 15), app.debugDescription); app.revealInContent(title); title.tap()
        scroll(app, "Linked-Series", steps: 1, settle: 12)
        app.openSourcesSheet(); wait(8); capture("Linked-Sources-Half")
        let bar = app.navigationBars["Sources"].coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        bar.press(forDuration: 0.05, thenDragTo: bar.withOffset(CGVector(dx: 0, dy: -420))); wait(3); capture("Linked-Sources")
    }
    /// Series that were saved twice, and the question when a third one is about to be.
    @MainActor func testDuplicates() throws {
        let app = try launch(["--ui-showcase-copies", "-savedSeries.filter", "Possible duplicates"])
        openLocal(app); scroll(app, "Duplicates", steps: 2, settle: 12)
    }
    @MainActor func testDuplicateWhileSaving() throws {
        let app = try launch(["--ui-showcase-copies"])
        openCopy(app, 6); app.buttons["manga-save-title"].tap()
        XCTAssertTrue(app.buttons["duplicate-link"].waitForExistence(timeout: 15), app.debugDescription); wait(4); capture("Duplicate-Question")
    }
    /// A title in another language finds its MangaBaka entry.
    @MainActor func testLikelyMatch() throws {
        let app = try launch(["--ui-showcase-copies"])
        openCopy(app, 7); capture("Match-Series")
        app.buttons["manga-link-to-library"].tap()
        let best = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'manga-link-catalog-'")).firstMatch
        XCTAssertTrue(best.waitForExistence(timeout: 60), app.debugDescription); wait(15); capture("Match-Results")
        best.tap(); wait(6); capture("Match-Compare")
    }
    @MainActor func testNewsAndCommunity() throws {
        let app = try launch()
        let open = app.buttons["home-community-open"]
        app.revealInContent(open); open.tap()
        XCTAssertTrue(app.scrollViews["community-feed"].waitForExistence(timeout: 15), app.debugDescription)
        app.segmentedControls["community-filter"].buttons["My Shows"].tap()
        scroll(app, "Community", steps: 2)
        let talk = app.buttons["community-thread-7101"]
        if talk.waitForExistence(timeout: 10) { app.revealInContent(talk, upward: false); talk.tap(); wait(4); capture("Conversation") }
    }
    @MainActor func testNews() throws {
        let app = try launch()
        let news = app.appTab("News")
        guard news.waitForExistence(timeout: 20) else { return }
        news.tap(); scroll(app, "News", steps: 3, settle: 15)
    }
    @MainActor func testScheduleAndDownloads() throws {
        let app = try launch()
        let schedule = app.appTab("Schedule")
        if schedule.waitForExistence(timeout: 10) { schedule.tap(); scroll(app, "Schedule", steps: 3, settle: 12) }
        app.appTab("Downloads").tap(); scroll(app, "Downloads", steps: 1)
    }
    @MainActor func testThemes() throws {
        for (accent, background) in [("ocean", "midnight"), ("rose", "plum"), ("emerald", "forest"), ("amber", "warm")] {
            let app = try launch(["--ui-showcase-theme=\(accent),\(background)"])
            wait(8); capture("Theme-" + accent)
            app.appTab("My Library").tap()
            XCTAssertTrue(app.librarySection.waitForExistence(timeout: 30), app.debugDescription)
            wait(6); capture("Theme-Library-" + accent)
        }
    }
}
