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
        // The status bar says 9:41, so the app should say good morning: a zone where it is about that time now.
        let hours = (9 - Calendar(identifier: .gregorian).dateComponents(in: .gmt, from: .now).hour! + 36) % 24 - 12
        app.launchEnvironment["TZ"] = "Etc/GMT" + (hours > 0 ? "-\(hours)" : "+\(-hours)")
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
        let choice = app.buttons["library-section-" + (["Anime": "anime", "Local": "saved"][section] ?? "written")].firstMatch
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
    /// The third layout: big covers with what is left in the corner.
    @MainActor func testLibraryGrid() throws {
        let app = try launch(["-library.look.v1", "grid"])
        app.appTab("My Library").tap()
        let part = app.buttons["library-section"]
        XCTAssertTrue(part.waitForExistence(timeout: 30), app.debugDescription)
        for (id, name) in [("anime", "Anime"), ("written", "Manga"), ("saved", "Local")] {
            part.tap(); wait(1)
            let choice = app.buttons["library-section-" + id].firstMatch
            if choice.waitForExistence(timeout: 5) { choice.tap() }
            scroll(app, "Grid-" + name, steps: id == "anime" ? 3 : 1, settle: 12)
        }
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
    @MainActor private func openComic(_ app: XCUIApplication) {
        app.appTab("My Library").tap()
        XCTAssertTrue(app.librarySection.waitForExistence(timeout: 30), app.debugDescription)
        openLibrary(app, "Local"); wait(5)
        // It is in none of the made-up categories.
        app.openLibraryList("saved-category-none"); wait(3)
        let comic = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'manga-saved-title-' AND label BEGINSWITH 'Pepper'")).firstMatch
        XCTAssertTrue(comic.waitForExistence(timeout: 15), app.debugDescription)
        app.revealInContent(comic); comic.tap()
        XCTAssertTrue(app.buttons["manga-read"].waitForExistence(timeout: 20), app.debugDescription)
    }
    @MainActor func testReader() throws {
        let app = try launch()
        openComic(app)
        scroll(app, "Series", steps: 2)
        app.buttons["manga-read"].tap()
        scroll(app, "Reader", steps: 6)
    }
    /// The comic's Korean pages, translated by the app itself: each place before and after.
    @MainActor func testTranslation() throws {
        let app = try launch(["--ui-showcase-korean"])
        openComic(app); app.buttons["manga-read"].tap()
        let translate = app.buttons["webtoon-translate"], canvas = app.scrollViews["webtoon-canvas"]
        func bar(_ shown: Bool) {
            for _ in 0..<3 where translate.exists != shown { canvas.tap(); wait(3) }
        }
        func next(_ part: Double) {
            let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.97, dy: 0.82)), to = app.coordinate(withNormalizedOffset: CGVector(dx: 0.97, dy: 0.82 - part))
            from.press(forDuration: 0.05, thenDragTo: to, withVelocity: 400, thenHoldForDuration: 0.6); wait(3)
        }
        XCTAssertTrue(app.images["webtoon-page-image-0"].waitForExistence(timeout: 30), app.debugDescription); wait(4)
        // The comic opens on its last page; the next chapter starts from the first one.
        next(0.6); next(0.45); wait(4); bar(true); translate.tap()
        let sheet = app.navigationBars["Translate pages"]
        if !sheet.waitForExistence(timeout: 30), translate.exists { translate.tap() }
        XCTAssertTrue(sheet.waitForExistence(timeout: 30), app.debugDescription)
        let language = app.descendants(matching: .any).matching(identifier: "translate-from").firstMatch
        XCTAssertTrue(language.waitForExistence(timeout: 10), app.debugDescription)
        app.pickChoice(language, "Korean"); wait(2)
        app.buttons["translate-start"].tap()
        let busy = app.staticTexts["webtoon-translating"], again = app.buttons["webtoon-translate-retry"]
        // A test Mac reads a page slowly, and a service can ask it to come back later.
        func settle(_ tries: Int) {
            var refused = 0, calm = 0
            for _ in 0..<80 where calm < 3 && refused < tries {
                wait(5)
                if again.exists { refused += 1; calm = 0; wait(60); if again.exists { again.tap() } } else { calm = busy.exists ? 0 : calm + 1 }
            }
        }
        for place in 1...4 {
            settle(3); bar(false); capture("Translated-\(place)"); bar(true); capture("Translated-\(place)-Bar")
            translate.tap(); wait(3); capture("Korean-\(place)-Bar"); bar(false); capture("Korean-\(place)")
            bar(true); translate.tap(); wait(2); next(0.4)
        }
    }
    /// The ways in from other apps, and the file for them.
    @MainActor func testImportAndExport() throws {
        let app = try launch(["--ui-numbered-source"])
        openLocal(app)
        app.revealLibraryControl("saved-series-import-tool").tap()
        XCTAssertTrue(app.buttons["library-import-mihon"].waitForExistence(timeout: 20), app.debugDescription); wait(3); capture("Import")
        app.swipeUp(); wait(2); capture("Import-End")
        for name in ["Done", "Cancel", "Close"] where app.buttons[name].firstMatch.exists { app.buttons[name].firstMatch.tap(); break }
        wait(3)
        app.revealLibraryControl("saved-series-export-tool").tap()
        XCTAssertTrue(app.descendants(matching: .any)["library-export-count"].firstMatch.waitForExistence(timeout: 20), app.debugDescription)
        wait(4); capture("Export")
        app.swipeUp(); wait(2); capture("Export-End")
    }
    /// A made-up TV that is never contacted.
    @MainActor func testTV() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--ui-library-preview", "--ui-playback-preview", "--ui-reset-content-preferences", "--ui-tv-preview", "-appearance.scheme.v1", "dark"]
        app.launch()
        XCTAssertTrue(app.appTab("My Library").waitForExistence(timeout: 40)); wait(5)
        app.appTab("My Library").tap(); app.watchLibraryEntry(1)
        let choice = app.buttons["playback-destination"]
        XCTAssertTrue(choice.waitForExistence(timeout: 20)); wait(3); choice.tap()
        let tv = app.buttons["Living Room"]
        XCTAssertTrue(tv.waitForExistence(timeout: 5)); wait(2); capture("TV-Choice"); tv.tap()
        let source = app.buttons["playback-source-0"]
        XCTAssertTrue(source.waitForExistence(timeout: 15))
        for _ in 0..<8 where !source.isHittable { app.contentSurface.swipeUp() }
        source.tap()
        XCTAssertTrue(app.staticTexts["tv-remote-title"].waitForExistence(timeout: 10))
        app.buttons["tv-remote-pause"].tap(); wait(2); capture("TV-Remote")
        app.swipeUp(); wait(2); capture("TV-Remote-Chapters")
    }
    @MainActor func testSpanish() throws {
        let app = try launch(["-AppleLanguages", "(es)"])
        scroll(app, "ES-Home", steps: 3, settle: 15)
        app.appTab("Explorar").tap()
        scroll(app, "ES-Explore", steps: 2, settle: 15)
    }
    @MainActor func testMangaPage() throws {
        let app = try launch()
        openLocal(app)
        openSaved(app, 0)
        scroll(app, "Manga-Page", steps: 4, settle: 12)
        for (tab, name) in [("More Info", "Manga-Info"), ("Similar", "Manga-Similar")] {
            let button = app.buttons["mangabaka-tab-" + tab]
            app.revealInContent(button, upward: false); button.tap()
            scroll(app, name, steps: 3, settle: 10)
        }
    }
    /// A series without a source asks every installed one.
    @MainActor func testLookInAll() throws {
        let app = try launch(["--ui-showcase-copies"])
        openLocal(app); openSaved(app, 1); wait(6)
        app.openSourcesSheet()
        app.revealSourcesRow("manga-remove-source-link").tap()
        let confirm = app.buttons["Remove link"].firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 10), app.debugDescription); confirm.tap()
        let everywhere = app.buttons["manga-find-source-link"]
        XCTAssertTrue(everywhere.waitForExistence(timeout: 20), app.debugDescription)
        app.revealInContent(everywhere); wait(3); capture("Read-Sources")
        everywhere.tap(); wait(2); capture("Read-Looking"); wait(12); capture("Read-All")
        // Small steps, to pick one where nothing stands behind the bar.
        for step in 1...6 {
            let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.97, dy: 0.6)), to = app.coordinate(withNormalizedOffset: CGVector(dx: 0.97, dy: 0.53))
            from.press(forDuration: 0.05, thenDragTo: to, withVelocity: 250, thenHoldForDuration: 0.6); wait(2); capture("Read-All-Further-\(step)")
        }
    }
    /// My sources and its three tabs.
    @MainActor func testSources() throws {
        guard XCUIApplication.isPhone else { throw XCTSkip("iPad keeps its page") }
        let app = try launch(["--ui-showcase-copies", "--ui-more-sources"])
        app.openMangaCollection("sources")
        XCTAssertTrue(app.buttons["my-sources-tab-add"].waitForExistence(timeout: 20), app.debugDescription)
        wait(5); capture("Sources")
        app.buttons["my-sources-tab-add"].tap(); wait(4); capture("Sources-Add")
        app.buttons["my-sources-tab-health"].tap(); wait(4); capture("Sources-Health")
    }
    /// One Piece: slim rows, then every episode as a number.
    @MainActor func testEpisodes() throws {
        let app = try launch()
        // The most popular show right now leads the page.
        wait(20); app.appTab("Explore").tap()
        let title = app.anyPictureTitle
        XCTAssertTrue(title.waitForExistence(timeout: 40), app.debugDescription); wait(6); title.tap()
        let numbers = app.buttons["episode-layout-switch"]
        XCTAssertTrue(numbers.waitForExistence(timeout: 60), app.debugDescription); wait(12)
        app.revealInContent(numbers); wait(4); capture("Episodes-Rows")
        numbers.tap(); wait(8)
        // Small steps down to the numbers themselves.
        for step in 1...8 {
            capture("Numbers-\(step)")
            let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.97, dy: 0.7)), to = app.coordinate(withNormalizedOffset: CGVector(dx: 0.97, dy: 0.58))
            from.press(forDuration: 0.05, thenDragTo: to, withVelocity: 300, thenHoldForDuration: 0.6); wait(2)
        }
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
    }
    @MainActor private func openSaved(_ app: XCUIApplication, _ index: Int) {
        let title = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'manga-saved-title-' AND label CONTAINS %@", local(index))).firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 15), app.debugDescription); app.revealInContent(title); title.tap()
    }
    @MainActor private func openCopy(_ app: XCUIApplication, _ index: Int) {
        app.openMangaCollection("sources")
        let source = app.buttons.matching(NSPredicate(format: "identifier IN %@", ["manga-source-preview-harbor", "my-source-list-preview-harbor"])).firstMatch
        let row = app.buttons["manga-installed-eu.kanade.tachiyomi.extension.en.webtoonpreview.harbor"]
        if XCUIApplication.isPhone {
            XCTAssertTrue(row.waitForExistence(timeout: 20), app.debugDescription); wait(2); row.tap()
        }
        XCTAssertTrue(source.waitForExistence(timeout: 20), app.debugDescription); app.revealInContent(source); source.tap()
        let card = app.buttons["manga-title-\(index)"]
        wait(6); app.revealInContent(card); wait(3)
        capture("Harbor-Source"); card.tap()
        XCTAssertTrue(app.buttons["manga-read"].waitForExistence(timeout: 20), app.debugDescription); wait(4)
    }
    /// Three sources joined in one series.
    @MainActor func testLinkedSources() throws {
        let app = try launch(["--ui-showcase-copies"])
        openLocal(app); capture("Local-Linked")
        openSaved(app, 0)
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
