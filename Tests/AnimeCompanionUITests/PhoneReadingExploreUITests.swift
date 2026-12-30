import XCTest

/// iPhone's Explore: the tiles on top of both pages, the rows of Manga &
/// Novels, feeds inside For you, and the short end of the page.
final class PhoneReadingExploreUITests: XCTestCase {
    @MainActor private func launch(_ extra: [String] = []) throws -> XCUIApplication {
        guard XCUIApplication.isPhone else { throw XCTSkip("iPad keeps its own page") }
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["--ui-reset-content-preferences", "--ui-phase2-preview", "--ui-customization-preview", "--ui-unified-preview", "--ui-classic-explore",
                               "--ui-redesign-preview", "--ui-news-preview", "--ui-webtoon-preview", "--ui-tracking-preview", "--ui-tour-preview", "--ui-redesign-dark",
                               "--ui-fresh-feeds-and-chapters"] + extra
        app.launch()
        return app
    }
    @MainActor func testKindsRowsGenresSettingsAndCreditsOpen() throws {
        let app = try launch()
        app.openExploreMedia(written: false)
        let movies = app.buttons["explore-kind-movie"], shows = app.buttons["explore-kind-tv"]
        XCTAssertTrue(movies.waitForExistence(timeout: 30), app.debugDescription)
        XCTAssertEqual(movies.frame.minY, shows.frame.minY, accuracy: 1, "Two tiles stand side by side")
        XCTAssertFalse(app.buttons["explore-media-all"].exists)
        capture("Anime", app)
        movies.tap()
        XCTAssertTrue(app.navigationBars["Movies"].waitForExistence(timeout: 15), app.debugDescription)
        app.returnToBrowsing()

        app.openMangaExplore()
        let manga = app.buttons["explore-format-manga"]
        XCTAssertTrue(manga.waitForExistence(timeout: 30), app.debugDescription)
        for format in ["novel", "manhwa", "manhua", "oel", "other"] { XCTAssertTrue(app.buttons["explore-format-" + format].exists, format) }
        capture("Reading", app)
        manga.tap()
        XCTAssertTrue(manga.waitForNonExistence(timeout: 15), app.debugDescription)
        app.returnToBrowsing()
        app.openMangaExplore()

        app.revealInContent(app.buttons["explore-reading-sources"])
        capture("Sources", app)
        // MangaBaka's lists are tabs over one set of covers.
        let trending = app.buttons["explore-list-trending"], popular = app.buttons["explore-list-popular"]
        app.revealInContent(trending)
        XCTAssertTrue(trending.isSelected)
        popular.tap()
        let chosen = XCTNSPredicateExpectation(predicate: NSPredicate(format: "selected == true"), object: popular)
        XCTAssertEqual(XCTWaiter.wait(for: [chosen], timeout: 10), .completed, app.debugDescription)
        let link = app.buttons["explore-list-link"]
        app.revealInContent(link)
        XCTAssertEqual(link.label, "See all popular titles")
        capture("Lists", app)
        let all = app.buttons["explore-all-tags"]
        app.revealInContent(all)
        let genre = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'explore-reading-genre-'")).firstMatch
        app.revealInContent(genre); genre.tap()
        XCTAssertTrue(all.waitForNonExistence(timeout: 15), app.debugDescription)
        app.returnToBrowsing()
        app.openMangaExplore()

        let credits = app.buttons["explore-credits"]
        app.revealInContent(credits)
        XCTAssertTrue(app.buttons["explore-customize-page"].exists, app.debugDescription)
        XCTAssertTrue(app.buttons["mangabaka-content-settings"].exists, app.debugDescription)
        credits.tap()
        let done = app.buttons["explore-credits-done"]
        XCTAssertTrue(done.waitForExistence(timeout: 15), app.debugDescription)
        done.tap()
        XCTAssertTrue(done.waitForNonExistence(timeout: 15), app.debugDescription)
    }
    /// A feed made with + is chosen in For you, and holding it removes it again.
    @MainActor func testAFeedIsMadeChosenAndDeletedInsideForYou() throws {
        let app = try launch()
        app.openMangaExplore()
        let new = app.buttons["explore-new-feed"]
        app.revealInContent(new); new.tap()
        let create = app.buttons["discovery-feed-save"]
        XCTAssertTrue(create.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertEqual(create.label, "Create")
        let genre = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'discovery-feed-genre-'")).firstMatch
        XCTAssertTrue(genre.waitForExistence(timeout: 20), app.debugDescription)
        let name = genre.label
        genre.tap()
        let picked = XCTNSPredicateExpectation(predicate: NSPredicate(format: "selected == true"), object: genre)
        XCTAssertEqual(XCTWaiter.wait(for: [picked], timeout: 10), .completed)
        let preview = app.descendants(matching: .any).matching(identifier: "discovery-feed-preview").firstMatch
        XCTAssertTrue(preview.label.contains(name), "The feed is named after what is picked: \(preview.label)")
        // A second one follows too, and taking it out leaves the first.
        let second = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'discovery-feed-genre-'")).element(boundBy: 1)
        let other = second.label
        second.tap()
        let both = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label CONTAINS %@", name + " & " + other), object: preview)
        XCTAssertEqual(XCTWaiter.wait(for: [both], timeout: 15), .completed, preview.label)
        second.tap()
        // The pages behind it open with a tap and come back to the same choices.
        app.buttons["discovery-feed-all-genres"].tap()
        let all = app.navigationBars["Choose genres & tags"]
        XCTAssertTrue(all.waitForExistence(timeout: 15), app.debugDescription)
        all.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(create.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertTrue(genre.isSelected); XCTAssertFalse(second.isSelected)
        capture("Form", app)
        create.tap()
        XCTAssertTrue(create.waitForNonExistence(timeout: 15), app.debugDescription)

        let feed = app.buttons["explore-feed-" + name]
        XCTAssertTrue(feed.waitForExistence(timeout: 15), app.debugDescription)
        let chosen = XCTNSPredicateExpectation(predicate: NSPredicate(format: "selected == true"), object: feed)
        XCTAssertEqual(XCTWaiter.wait(for: [chosen], timeout: 10), .completed, "A new feed is the one shown")
        capture("Chosen", app)
        let picks = app.buttons["explore-feed-for-you"]
        picks.tap()
        let back = XCTNSPredicateExpectation(predicate: NSPredicate(format: "selected == true"), object: picks)
        XCTAssertEqual(XCTWaiter.wait(for: [back], timeout: 10), .completed)
        feed.press(forDuration: 1.2)
        app.tapMenuItem("Delete")
        let delete = app.buttons["Delete feed"]
        XCTAssertTrue(delete.waitForExistence(timeout: 10), app.debugDescription); delete.tap()
        XCTAssertTrue(feed.waitForNonExistence(timeout: 10), app.debugDescription)
    }
    /// Four quick taps on Home hide everything 18+, four more bring it back, and three do nothing.
    @MainActor func testFourTapsOnHomeHideAndShowAdultContent() throws {
        let app = try launch(["--ui-adult-content"])
        let home = app.tabBars.buttons["Home"], note = app.descendants(matching: .any)["adult-content-note"].firstMatch
        XCTAssertTrue(home.waitForExistence(timeout: 30), app.debugDescription)
        home.tap(withNumberOfTaps: 3, numberOfTouches: 1)
        XCTAssertFalse(note.waitForExistence(timeout: 4), "Three taps do nothing")
        home.tap(withNumberOfTaps: 4, numberOfTouches: 1)
        XCTAssertTrue(note.waitForExistence(timeout: 7), app.debugDescription); XCTAssertEqual(note.label, "Hidden")
        capture("Adult-Hidden", app)
        XCTAssertTrue(note.waitForNonExistence(timeout: 20))
        home.tap(withNumberOfTaps: 4, numberOfTouches: 1)
        XCTAssertTrue(note.waitForExistence(timeout: 7), app.debugDescription); XCTAssertEqual(note.label, "Shown")
    }
    /// A feed's page slides in finished: nothing on it moves or changes size
    /// afterwards. The pictures show it in slow motion, for a person to look at.
    @MainActor func testAFeedOpensInOnePiece() throws { try filmFeed("Two") }
    @MainActor func testAFeedOpensInOnePieceWithThreeAcross() throws { try filmFeed("Three", ["-collections.feeds.columns.compact", "3"]) }
    @MainActor private func filmFeed(_ name: String, _ extra: [String] = []) throws {
        let app = try launch(["--ui-seed-feeds", "--ui-large-feeds", "--ui-slow-motion"] + extra)
        let all = openFeedRow(app)
        capture("Feed-Row-" + name, app)
        all.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        for index in 10..<30 {
            let picture = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            picture.name = "Phone-Feed-\(name)-\(index)"; picture.lifetime = .keepAlways; add(picture)
        }
        XCTAssertTrue(app.descendants(matching: .any)["discovery-feed-title"].firstMatch.waitForExistence(timeout: 20), app.debugDescription)
        sleep(3); capture("Feed-Opened-" + name, app)
    }
    /// The same at normal speed: what kept the app from drawing, if anything did.
    @MainActor func testAFeedOpensWithoutStalling() throws {
        let app = try launch(["--ui-seed-feeds", "--ui-large-feeds", "--ui-large-reading-library", "--ui-swipe-recorder", "--ui-main-thread-sampler"])
        openFeedRow(app).tap()
        XCTAssertTrue(app.descendants(matching: .any)["discovery-feed-title"].firstMatch.waitForExistence(timeout: 20), app.debugDescription)
        sleep(2)
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.buttons["explore-feed-see-all"].waitForExistence(timeout: 20)); app.buttons["explore-feed-see-all"].tap()
        sleep(3)
        print("FEED-STALLS", app.staticTexts["main-thread-sampler"].firstMatch.label)
    }
    /// The first time: opened before its series, their covers and their details
    /// are there. They fill in places that are already on the page.
    @MainActor func testAFeedFillsInWithoutMovingTheFirstTime() throws {
        let app = try launch(["--ui-seed-feeds", "--ui-slow-catalog"])
        let all = openFeedRow(app), other = app.buttons["explore-feed-Quiet Evenings"]
        XCTAssertTrue(other.exists, app.debugDescription); other.tap(); all.tap()
        let count = app.staticTexts["discovery-feed-count"].firstMatch
        XCTAssertTrue(count.waitForExistence(timeout: 20), app.debugDescription)
        for index in 10..<26 {
            let picture = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            picture.name = "Phone-Feed-First-\(index)"; picture.lifetime = .keepAlways; add(picture)
            usleep(300_000)
        }
        let loading = NSPredicate(format: "label ENDSWITH ' series'")
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: loading, object: count)], timeout: 30), .completed, count.label)
        sleep(6); capture("Feed-First", app)
    }
    /// A feed goes on for as long as MangaBaka has series for it.
    @MainActor func testAFeedScrollsOnToItsLastSeries() throws {
        let app = try launch(["--ui-seed-feeds"])
        openFeedRow(app).tap()
        let count = app.staticTexts["discovery-feed-count"].firstMatch
        XCTAssertTrue(count.waitForExistence(timeout: 20), app.debugDescription)
        scrollToTheEnd(of: app, "Long")
        XCTAssertGreaterThan(Int(count.label.prefix { $0.isNumber }) ?? 0, 24, "Three pages of 24, less what is hidden: \(count.label)")
    }
    /// MangaBaka's two short selections have no second page: the feed goes on with a list like it.
    @MainActor func testAShortSelectionGoesOnWithAListLikeIt() throws {
        let app = try launch(["--ui-seed-feeds"])
        app.openMangaExplore()
        let first = app.buttons["explore-feed-Harbor Picks"], rising = app.buttons["explore-feed-Rising Tides"]
        app.revealInContent(first)
        let row = first.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        for _ in 0..<8 where !(rising.exists && rising.isHittable && rising.frame.maxX < app.frame.maxX - 60) {
            row.withOffset(CGVector(dx: 160, dy: 0)).press(forDuration: 0.05, thenDragTo: row.withOffset(CGVector(dx: 0, dy: 0)))
        }
        rising.tap()
        let all = app.buttons["explore-feed-see-all"]
        XCTAssertTrue(all.waitForExistence(timeout: 15), app.debugDescription); all.tap()
        let count = app.staticTexts["discovery-feed-count"].firstMatch, following = app.staticTexts["discovery-feed-onward-title"].firstMatch
        XCTAssertTrue(count.waitForExistence(timeout: 20), app.debugDescription)
        for _ in 0..<12 {
            if following.exists, following.frame.minY < app.frame.height * 0.7 { break }
            app.swipeUp()
        }
        XCTAssertEqual(following.label, "Trending this week"); XCTAssertLessThanOrEqual(Int(count.label.prefix { $0.isNumber }) ?? 99, 20, count.label)
        capture("Feed-Onward", app)
        scrollToTheEnd(of: app, "Short")
    }
    @MainActor private func scrollToTheEnd(of app: XCUIApplication, _ name: String) {
        let end = app.staticTexts["discovery-feed-end"].firstMatch
        for _ in 0..<40 {
            if end.exists, end.frame.maxY < app.frame.height { break }
            app.swipeUp(velocity: .fast)
        }
        XCTAssertTrue(end.exists, app.debugDescription)
        capture("Feed-End-" + name, app)
    }
    @MainActor private func openFeedRow(_ app: XCUIApplication) -> XCUIElement {
        app.openMangaExplore()
        let feed = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'explore-feed-' AND NOT identifier IN {'explore-feed-for-you', 'explore-feed-see-all'}")).firstMatch
        app.revealInContent(feed); feed.tap()
        let all = app.buttons["explore-feed-see-all"]
        XCTAssertTrue(all.waitForExistence(timeout: 15), app.debugDescription)
        app.revealInContent(all); sleep(2)
        return all
    }
    @MainActor private func capture(_ name: String, _ app: XCUIApplication) {
        let attachment = XCTAttachment(screenshot: app.screenshot()); attachment.name = "Phone-Explore-\(name)"; attachment.lifetime = .keepAlways; add(attachment)
    }
}
