import XCTest

final class MangaBrowsingUITests: XCTestCase {
    @MainActor
    func testDelayedPagesAppendAndRepeatedPagePausesInsteadOfSpinning() {
        let app = launch(["--ui-manga-pagination"])
        openSource(app)
        reveal(app.buttons["manga-title-11"], in: app)
        XCTAssertTrue(app.buttons["manga-title-11"].exists, "Page 2 must actually append new covers")
        let paused = app.staticTexts["manga-catalog-stalled"]
        reveal(paused, in: app)
        XCTAssertFalse(app.progressIndicators["manga-catalog-loading"].exists)
        capture("Pagination-Paused", app)
        // Under the message, so it can still be behind the tab bar.
        let next = app.buttons["manga-catalog-next-page"]
        reveal(next, in: app); next.tap()
        reveal(app.buttons["manga-title-17"], in: app)
        reveal(app.staticTexts["manga-catalog-end"], in: app)
        XCTAssertFalse(paused.exists)
        XCTAssertFalse(app.buttons["manga-catalog-load-more"].exists)
        capture("Pagination-End", app)
    }
    @MainActor
    func testFailedNextPageKeepsCoversAndCanRetry() {
        let app = launch(["--ui-manga-pagination", "--ui-manga-pagination-error"])
        openSource(app)
        reveal(app.buttons["manga-catalog-retry"], in: app)
        XCTAssertTrue(app.buttons["manga-title-5"].exists)
        app.buttons["manga-catalog-retry"].tap()
        reveal(app.buttons["manga-title-11"], in: app)
        reveal(app.staticTexts["manga-catalog-end"], in: app)
        XCTAssertFalse(app.buttons["manga-catalog-retry"].exists)
    }
    /// Covers used to stay empty until the page was scrolled: one that failed was
    /// never asked for again, and page 2 was loaded before the covers of page 1.
    @MainActor
    func testCoversAppearWithoutScrollingEvenAfterAFailure() throws {
        let app = launch(["--ui-manga-pagination", "--ui-slow-covers"])
        openSource(app)
        let opened = Date()
        // Only the covers on screen count: a small iPhone shows two of them, an iPad all.
        let bottom = app.tabBars.firstMatch.exists ? app.tabBars.firstMatch.frame.minY : app.frame.maxY
        let visible = (0..<4).map { app.buttons["manga-title-\($0)"] }.filter { $0.exists && $0.frame.minY + $0.frame.width * 1.2 < bottom }
        XCTAssertGreaterThanOrEqual(visible.count, 2, app.debugDescription)
        var drawn = 0
        while drawn < visible.count, Date().timeIntervalSince(opened) < 45 {
            let picture = app.screenshot().image
            drawn = visible.filter { isDrawn($0, in: picture) }.count
        }
        print("Covers without scrolling: \(drawn) of \(visible.count) after \(String(format: "%.1f", Date().timeIntervalSince(opened))) s")
        capture("Covers-Without-Scrolling", app)
        XCTAssertEqual(drawn, visible.count)
    }
    /// Some covers in the middle of a list used to stay empty: they got ready just
    /// after their place was drawn, and it wasn't drawn again.
    @MainActor
    func testACoverThatGetsReadyJustAfterItsPlaceWasDrawnStillShows() throws {
        let app = launch(["--ui-manga-pagination", "--ui-covers-ready-between"])
        openSource(app)
        let opened = Date()
        let bottom = app.tabBars.firstMatch.exists ? app.tabBars.firstMatch.frame.minY : app.frame.maxY
        let visible = (0..<4).map { app.buttons["manga-title-\($0)"] }.filter { $0.exists && $0.frame.minY + $0.frame.width * 1.2 < bottom }
        XCTAssertGreaterThanOrEqual(visible.count, 2, app.debugDescription)
        var drawn = 0
        while drawn < visible.count, Date().timeIntervalSince(opened) < 20 {
            let picture = app.screenshot().image
            drawn = visible.filter { isDrawn($0, in: picture) }.count
        }
        print("Covers ready in between: \(drawn) of \(visible.count) after \(String(format: "%.1f", Date().timeIntervalSince(opened))) s")
        capture("Covers-Ready-In-Between", app)
        XCTAssertEqual(drawn, visible.count)
    }
    /// A source opens with the titles of the last visit, also when its website can't be reached.
    @MainActor
    func testASourceOpensWithItsLastTitlesWhileItsWebsiteIsAsked() {
        let app = launch(["--ui-source-shelf"])
        openSource(app)
        XCTAssertFalse(app.otherElements["manga-catalog-outdated"].exists)
        app.terminate()
        app.launchArguments.append("--ui-catalog-offline")
        app.launch()
        XCTAssertTrue(app.waitForExplore(timeout: 15))
        app.openMangaCollection("sources")
        let source = app.mangaSource("preview-en")
        XCTAssertTrue(source.waitForExistence(timeout: 30)); source.tap()
        XCTAssertTrue(app.buttons["manga-title-0"].waitForExistence(timeout: 30), app.debugDescription)
        XCTAssertTrue(app.buttons["manga-catalog-retry"].waitForExistence(timeout: 30))
        capture("Last-Visit-Offline", app)
    }
    /// The drawn covers are colorful; the placeholder is a dark, dull blue.
    @MainActor private func isDrawn(_ element: XCUIElement, in screenshot: UIImage) -> Bool {
        guard element.exists, let whole = screenshot.cgImage else { return false }
        let frame = element.frame, scale = CGFloat(whole.width) / max(1, screenshot.size.width)
        guard let part = whole.cropping(to: CGRect(x: frame.minX * scale, y: frame.minY * scale, width: frame.width * scale, height: frame.width * 1.2 * scale)) else { return false }
        let side = 24
        var bytes = [UInt8](repeating: 0, count: side * side * 4)
        guard let context = CGContext(data: &bytes, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
        context.draw(part, in: CGRect(x: 0, y: 0, width: side, height: side))
        let colorful = stride(from: 0, to: bytes.count, by: 4).filter { index in
            let color = bytes[index..<index + 3]
            return Int(color.max()!) - Int(color.min()!) > 64
        }.count
        return colorful > side * side / 10
    }
    @MainActor
    func testAnimeDetailsFromLibraryAndExploreOpenFreshEditableMangaSearch() {
        let app = launch()
        app.appTab("My Library").tap()
        let entry = app.buttons["library-entry-1"]
        app.revealInContent(entry); entry.tap()
        openMangaShortcut(app, expected: "Phase 2 tracked title")
        let field = app.textFields["manga-search-title"]
        let clear = app.buttons["manga-search-clear"]
        XCTAssertTrue(clear.waitForExistence(timeout: 10)); clear.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 10))
        field.typeText("The Glass Harbor\n")
        // A slow simulator is still typing when the keys have been sent.
        let typed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == 'The Glass Harbor'"), object: field)
        XCTAssertEqual(XCTWaiter.wait(for: [typed], timeout: 15), .completed, "\(field.value ?? "")")
        let result = app.buttons["unified-source-title-preview-en-/series/0"]
        XCTAssertTrue(result.waitForExistence(timeout: 15)); result.tap()
        XCTAssertTrue(app.buttons["manga-read"].waitForExistence(timeout: 10))

        // The search opened over the library series: Back leads out through it,
        // and Explore is where it was left.
        app.returnToBrowsing()
        XCTAssertTrue(field.waitForExistence(timeout: 10)); app.returnToBrowsing()
        XCTAssertTrue(app.buttons["detail-options"].waitForExistence(timeout: 10)); app.returnToBrowsing()
        XCTAssertTrue(entry.waitForExistence(timeout: 10))
        app.openMangaExplore(); app.openExploreMedia(written: false)
        // Trending is the Top 10 row, which has its own buttons.
        let explore = app.buttons.matching(NSPredicate(format: "identifier IN %@", ["top-ten-2", "explore-shelf-entry-2"])).firstMatch
        app.revealInContent(explore); explore.tap()
        openMangaShortcut(app, expected: "Phase 2 title 2")
        XCTAssertFalse(app.buttons["manga-read"].exists)
        capture("Anime-To-Manga-Search", app)
    }
    @MainActor
    func testUnifiedSearchShowsSourceGroupsAndOpensTheNativeSeries() {
        let app = launch()
        app.openMangaExplore()
        app.openExploreSearch()
        let field = app.storySearchField
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        XCTAssertTrue(app.searchPart("All").isSelected, "Manga & Novels searches manga, novels and sources")
        XCTAssertFalse(app.searchPart("Anime").exists, "It never looks for anime")
        XCTAssertFalse(app.buttons["Browse anime"].exists)
        capture("Manga-Search-Before-Typing", app)
        field.tap(); field.typeText("Glass\n")
        let result = app.buttons["unified-source-title-preview-en-/series/0"]
        XCTAssertTrue(result.waitForExistence(timeout: 15), app.debugDescription)
        capture("Manga-Search-All", app)
        app.buttons["manga-search-see-all"].tap()
        XCTAssertTrue(app.searchPart("Sources").isSelected)
        XCTAssertTrue(app.buttons["manga-search-source-preview-en"].waitForExistence(timeout: 10))
        XCTAssertTrue(result.waitForExistence(timeout: 15))
        capture("Bulk-Source-Search", app)
        result.tap()
        XCTAssertTrue(app.buttons["manga-read"].waitForExistence(timeout: 10))
    }
    @MainActor
    func testRepositoryIconsAppearInSourcesAndExtensionInstallRows() {
        let app = launch()
        let iconID = "manga-icon-loaded-eu.kanade.tachiyomi.extension.en.webtoonpreview"
        XCTAssertTrue(app.images[iconID].firstMatch.waitForExistence(timeout: 15))
        capture("Source-Icon", app)
        if XCUIApplication.isPhone {
            app.buttons["manga-installed-eu.kanade.tachiyomi.extension.en.webtoonpreview"].tap()
            XCTAssertTrue(app.buttons["my-source-close"].waitForExistence(timeout: 10), app.debugDescription)
        } else {
            app.buttons["local-reading-options"].tap()
            app.buttons["Manage sources"].tap()
        }
        let icon = app.images[iconID].firstMatch
        for _ in 0..<5 where !icon.isHittable { app.swipeUp() }
        XCTAssertTrue(icon.waitForExistence(timeout: 10))
        capture("Extension-Install-Icon", app)
    }
    @MainActor
    func testSourceFiltersSortTheCatalogAndClearBackToPopular() {
        let app = launch()
        openSource(app)
        XCTAssertTrue(app.buttons["manga-title-0"].label.contains("The Glass Harbor"))
        app.buttons["manga-source-filters"].tap()
        let apply = app.buttons["source-filters-apply"]
        XCTAssertTrue(apply.waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["Filters apply to Glass House titles"].waitForExistence(timeout: 10))
        // Sort by title: the first pick is descending, the second flips it.
        app.buttons["source-filter-Sort"].tap()
        let byTitle = app.buttons["source-filter-Sort-Title"]
        XCTAssertTrue(byTitle.waitForExistence(timeout: 10))
        byTitle.tap(); byTitle.tap()
        XCTAssertEqual(byTitle.value as? String, "Ascending")
        // Genres cycle through included and excluded.
        app.buttons["source-filter-Genres"].tap()
        let fantasy = app.buttons["source-filter-Fantasy"]
        XCTAssertTrue(fantasy.waitForExistence(timeout: 10))
        fantasy.tap()
        XCTAssertEqual(fantasy.value as? String, "Included")
        fantasy.tap()
        XCTAssertEqual(fantasy.value as? String, "Excluded")
        capture("Filters-Sheet", app)
        apply.tap()
        XCTAssertTrue(app.buttons["manga-source-clear-filters"].waitForExistence(timeout: 10))
        let first = app.buttons["manga-title-0"]
        XCTAssertTrue(first.waitForExistence(timeout: 15))
        XCTAssertTrue(first.label.contains("A Map of Tomorrow"), first.label)
        capture("Filters-Applied", app)
        // Reopening keeps the choices; clearing returns to Popular.
        app.buttons["manga-source-filters"].tap()
        XCTAssertTrue(apply.waitForExistence(timeout: 10))
        app.buttons["source-filter-Genres"].tap()
        XCTAssertEqual(app.buttons["source-filter-Fantasy"].value as? String, "Excluded")
        app.buttons["source-filters-cancel"].tap()
        app.buttons["manga-source-clear-filters"].tap()
        XCTAssertFalse(app.buttons["manga-source-clear-filters"].waitForExistence(timeout: 2))
        XCTAssertTrue(app.buttons["manga-title-0"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.buttons["manga-title-0"].label.contains("The Glass Harbor"))
    }
    @MainActor
    func testSourceCheckReadsOneSeriesThroughEveryStep() {
        let app = launch()
        openSource(app)
        app.buttons["manga-source-settings"].tap()
        let open = app.buttons["source-check-open"]
        XCTAssertTrue(open.waitForExistence(timeout: 15)); open.tap()
        let run = app.buttons["source-check-run"]
        XCTAssertTrue(run.waitForExistence(timeout: 10)); run.tap()
        XCTAssertTrue(app.staticTexts["source-check-passed"].waitForExistence(timeout: 30))
        for stage in ["catalog", "series", "pages", "image", "search"] {
            let row = app.descendants(matching: .any)["source-check-\(stage)"].firstMatch
            XCTAssertEqual(row.value as? String, "Passed", stage)
        }
        XCTAssertTrue(app.buttons["Check again"].exists)
        capture("Source-Check", app)
    }
    @MainActor
    func testCheckSourcesReadsEachListedSourceAndOffersAShareableReport() {
        let app = launch()
        if XCUIApplication.isPhone { app.buttons["my-sources-tab-health"].tap() }
        else {
            let card = app.buttons["manga-check-sources"]
            XCTAssertTrue(card.waitForExistence(timeout: 10)); app.revealInContent(card); card.tap()
        }
        let run = app.buttons["source-check-all-run"]
        XCTAssertTrue(run.waitForExistence(timeout: 10)); run.tap()
        let row = app.descendants(matching: .any)["source-check-all-preview-en"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        let read = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "Read"), object: row)
        XCTAssertEqual(XCTWaiter.wait(for: [read], timeout: 30), .completed, String(describing: row.value))
        XCTAssertTrue(app.buttons["source-check-all-share"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["source-check-all-run"].exists, "The run button returns when the check ends")
        capture("Check-Sources", app)
    }
    /// iPhone's My sources: three tabs, and everything about one source on its card.
    @MainActor
    func testMySourcesTabsAndTheCardOfOneSource() throws {
        guard XCUIApplication.isPhone else { throw XCTSkip("iPad keeps the page with everything on it") }
        let app = launch(["--ui-more-sources"])
        func row(_ name: String) -> XCUIElement { app.buttons["manga-installed-eu.kanade.tachiyomi.extension." + name] }
        XCTAssertTrue(row("harbortales").waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(app.buttons["manga-update-all"].exists)
        XCTAssertTrue(app.buttons["my-sources-verify-eu.kanade.tachiyomi.extension.harbortales"].exists)
        XCTAssertTrue(app.buttons["my-sources-again-eu.kanade.tachiyomi.extension.paperkite"].exists)
        capture("My-Sources-Installed", app)
        XCTAssertTrue(app.navigationBars["My sources"].exists)
        XCTAssertLessThan(app.buttons["my-sources-tab-add"].frame.minY - app.navigationBars["My sources"].frame.maxY, 30, "No empty space over the tabs")

        row("paperkite").tap()
        XCTAssertTrue(app.buttons["my-source-check"].waitForExistence(timeout: 10), app.debugDescription)
        sleep(1); capture("My-Sources-Card", app)
        app.buttons["my-source-remove"].tap()
        XCTAssertTrue(app.buttons["my-source-keep"].waitForExistence(timeout: 5)); app.buttons["my-source-keep"].tap()
        XCTAssertTrue(app.buttons["my-source-remove"].waitForExistence(timeout: 5))
        // A page opened from the card comes once the card has closed.
        app.buttons["my-source-settings"].tap()
        XCTAssertTrue(app.navigationBars.buttons["My sources"].waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertFalse(app.buttons["my-source-close"].exists)
        app.navigationBars.buttons["My sources"].tap()

        XCTAssertTrue(app.buttons["my-sources-tab-add"].waitForExistence(timeout: 10)); app.buttons["my-sources-tab-add"].tap()
        XCTAssertTrue(app.buttons["manga-install-eu.kanade.tachiyomi.extension.nightferry"].waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertFalse(app.buttons["manga-install-eu.kanade.tachiyomi.extension.cuentosdelpuerto"].exists, "Only the phone's language to begin with")
        app.buttons["my-sources-language-any"].tap()
        XCTAssertTrue(app.buttons["manga-install-eu.kanade.tachiyomi.extension.cuentosdelpuerto"].waitForExistence(timeout: 5))
        capture("My-Sources-Add", app)

        app.buttons["my-sources-tab-health"].tap()
        XCTAssertTrue(app.buttons["source-check-all-run"].waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(app.buttons["source-check-verify-harbortales-en"].exists)
        XCTAssertTrue(app.buttons["source-check-all-retry"].exists)
        capture("My-Sources-Health", app)

        app.buttons["my-sources-tab-installed"].tap()
        XCTAssertTrue(app.buttons["manga-extensions-select"].waitForExistence(timeout: 10)); app.buttons["manga-extensions-select"].tap()
        row("harbortales").tap()
        XCTAssertTrue(app.buttons["manga-selection-check"].waitForExistence(timeout: 5)); XCTAssertTrue(row("harbortales").isSelected)
        capture("My-Sources-Select", app)
    }
    @MainActor
    func testAnotherExtensionListIsAddedShownAndRemoved() {
        let app = launch(["--ui-more-sources"])
        if XCUIApplication.isPhone { app.buttons["my-sources-tab-add"].tap() }
        else { app.segmentedControls["manga-sources-tab"].buttons.element(boundBy: 1).tap() }
        func offered(_ name: String) -> XCUIElement { app.buttons["manga-install-eu.kanade.tachiyomi.extension." + name] }
        let add = app.buttons["manga-add-list"], other = app.descendants(matching: .any)["manga-list-lists.example.org"]
        if XCUIApplication.isPhone {
            // On the first screen, over the sources.
            let lists = app.buttons["my-sources-lists"]
            XCTAssertTrue(lists.waitForExistence(timeout: 10), app.debugDescription); XCTAssertTrue(lists.isHittable)
            capture("My-Sources-Add", app); lists.tap()
        }
        app.revealInContent(add); XCTAssertTrue(add.waitForExistence(timeout: 10), app.debugDescription)
        capture("Extension-Lists-One", app)
        add.tap()
        let field = app.textFields["manga-repository-link"]
        XCTAssertTrue(field.waitForExistence(timeout: 10)); field.tap()
        field.typeText("https://example.org/news")
        app.buttons["manga-list-add"].tap()
        let failure = app.descendants(matching: .any)["manga-list-failure"]
        XCTAssertTrue(failure.waitForExistence(timeout: 10), "A link without a list says so")
        capture("Extension-Lists-Failure", app)
        // Behind the words, where the cursor goes to their end; the very edge of the row takes no tap.
        field.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.5)).tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 30) + "https://lists.example.org/index.min.json")
        app.buttons["manga-list-add"].tap()
        XCTAssertTrue(field.waitForNonExistence(timeout: 10))
        // The new list is what the page shows now.
        XCTAssertTrue(offered("tidepool").waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertFalse(offered("nightferry").exists)
        capture("Extension-Lists-New", app)
        if XCUIApplication.isPhone {
            app.buttons["my-sources-lists"].tap()
            let remove = app.buttons["manga-list-remove-lists.example.org"]
            XCTAssertTrue(remove.waitForExistence(timeout: 10), app.debugDescription); capture("Extension-Lists-Two", app); remove.tap()
        } else {
            app.revealInContent(other); capture("Extension-Lists-Two", app)
            app.buttons["Options for Harbor List"].tap()
            XCTAssertTrue(app.buttons["Remove list"].waitForExistence(timeout: 5)); app.buttons["Remove list"].tap()
        }
        XCTAssertTrue(app.staticTexts["Remove Harbor List?"].waitForExistence(timeout: 5)); app.buttons["Remove list"].firstMatch.tap()
        XCTAssertTrue(other.waitForNonExistence(timeout: 10))
        if XCUIApplication.isPhone { capture("Extension-Lists-Removed", app); app.buttons["manga-lists-done"].tap() }
        XCTAssertTrue(offered("nightferry").waitForExistence(timeout: 10), "Keiyoushi's are back")
        guard XCUIApplication.isPhone else { return }
        // A source goes from its row, after a question.
        app.buttons["my-sources-tab-installed"].tap()
        let installed = app.buttons["manga-installed-eu.kanade.tachiyomi.extension.en.webtoonpreview"]
        XCTAssertTrue(installed.waitForExistence(timeout: 10)); installed.swipeLeft()
        XCTAssertTrue(app.buttons["Remove"].waitForExistence(timeout: 5), app.debugDescription); app.buttons["Remove"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Your reading history stays."].waitForExistence(timeout: 5), app.debugDescription)
        capture("My-Sources-Remove", app); XCTAssertTrue(installed.exists, "Nothing goes before the answer")
    }
    @MainActor private func launch(_ extra: [String] = []) -> XCUIApplication {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["--ui-phase2-preview", "--ui-reset-content-preferences", "--ui-webtoon-preview", "--ui-webtoon-session", UUID().uuidString] + extra
        app.launch()
        XCTAssertTrue(app.waitForExplore(timeout: 15))
        app.openMangaCollection("sources")
        if !XCUIApplication.isPhone {
            // The page remembers its tab, and another test may have left it on Extensions.
            let tabs = app.segmentedControls["manga-sources-tab"]
            XCTAssertTrue(tabs.waitForExistence(timeout: 15))
            if !tabs.buttons.element(boundBy: 0).isSelected { tabs.buttons.element(boundBy: 0).tap() }
        }
        let first = XCUIApplication.isPhone ? app.buttons["manga-installed-eu.kanade.tachiyomi.extension.en.webtoonpreview"] : app.buttons["manga-source-preview-en"]
        XCTAssertTrue(first.waitForExistence(timeout: 15))
        return app
    }
    @MainActor private func openSource(_ app: XCUIApplication) {
        app.mangaSource("preview-en").tap()
        XCTAssertTrue(app.buttons["manga-title-0"].waitForExistence(timeout: 15))
    }
    @MainActor private func openMangaShortcut(_ app: XCUIApplication, expected: String) {
        app.openAnimeActions()
        let action = app.buttons["detail-find-manga"]
        app.revealInContent(action); action.tap()
        let field = app.textFields["manga-search-title"]
        XCTAssertTrue(field.waitForExistence(timeout: 15))
        XCTAssertEqual(field.value as? String, expected)
    }
    @MainActor private func reveal(_ element: XCUIElement, in app: XCUIApplication) {
        let catalog = app.scrollViews["manga-source-catalog"]
        for _ in 0..<12 {
            if element.exists && element.isHittable { return }
            catalog.swipeUp()
        }
        XCTAssertTrue(element.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(element.isHittable, app.debugDescription)
    }
    @MainActor private func capture(_ name: String, _ app: XCUIApplication) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "Manga-Browse-\(name)"; attachment.lifetime = .keepAlways; add(attachment)
    }
}
