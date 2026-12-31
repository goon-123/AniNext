import XCTest

/// Translating pages in the reader, with made-up Korean balloons and answers that need no network.
final class PageTranslationUITests: XCTestCase {
    @MainActor
    func testTranslatingPagesAndShowingTheOriginalAgain() {
        let app = openReader()
        let page = app.images["webtoon-page-image-0"], button = app.buttons["webtoon-translate"]
        capture("Original", app)
        XCTAssertTrue(button.waitForExistence(timeout: 10), app.debugDescription); button.tap()
        chooseKorean(app)
        capture("Options", app)
        let place = page.frame
        app.buttons["translate-start"].tap()
        waitForTranslation(page, app)
        XCTAssertEqual(page.frame.minY, place.minY, accuracy: 1, "The page must stay where it was")
        XCTAssertEqual(page.frame.height, place.height, accuracy: 1)
        XCTAssertTrue(app.staticTexts["webtoon-translating"].waitForNonExistence(timeout: 15))
        capture("Translated", app)
        // The next page is made while this one is read.
        app.scrollViews["webtoon-canvas"].swipeUp()
        waitForTranslation(app.images["webtoon-page-image-1"], app)
        capture("Translated-Next", app)
        app.scrollViews["webtoon-canvas"].swipeDown()
        if !button.exists { app.scrollViews["webtoon-canvas"].tap() }
        XCTAssertTrue(button.waitForExistence(timeout: 10)); button.tap()
        let original = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value != %@", "Translated"), object: page)
        XCTAssertEqual(XCTWaiter.wait(for: [original], timeout: 10), .completed, "A second tap shows the original")
        button.tap()
        waitForTranslation(page, app)
    }
    @MainActor
    func testAFailureKeepsThePageAndCanBeRetried() {
        let app = openReader(["--ui-translate-fails"])
        let page = app.images["webtoon-page-image-0"]
        app.buttons["webtoon-translate"].tap()
        chooseKorean(app); app.buttons["translate-start"].tap()
        let retry = app.buttons["webtoon-translate-retry"]
        XCTAssertTrue(retry.waitForExistence(timeout: 20), app.debugDescription)
        XCTAssertTrue(page.exists); XCTAssertNotEqual(page.value as? String, "Translated")
        capture("Failure", app)
        retry.tap()
        waitForTranslation(page, app)
    }
    @MainActor
    func testOptionsAreInReaderSettingsAndAnotherServiceAsksForAKey() {
        let app = openReader()
        app.buttons["webtoon-settings"].tap()
        let row = app.buttons["reader-translation"]
        XCTAssertTrue(app.navigationBars["Webtoon reader"].waitForExistence(timeout: 10))
        for _ in 0..<6 where !row.exists || row.frame.maxY > app.frame.maxY - 60 { app.swipeUp() }
        XCTAssertTrue(row.exists, app.debugDescription); row.tap()
        let claude = app.buttons["translate-with-claude"]
        XCTAssertTrue(claude.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(app.buttons["translate-with-google"].isSelected)
        XCTAssertFalse(app.buttons["translate-start"].exists)
        claude.tap()
        let field = app.secureTextFields["translate-key-field"]
        XCTAssertTrue(field.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertFalse(app.buttons["translate-key-save"].isEnabled)
        capture("Key", app)
    }

    @MainActor private func chooseKorean(_ app: XCUIApplication) {
        let picker = app.descendants(matching: .any).matching(identifier: "translate-from").firstMatch
        XCTAssertTrue(picker.waitForExistence(timeout: 10), app.debugDescription)
        app.pickChoice(picker, "Korean")
    }
    @MainActor private func waitForTranslation(_ page: XCUIElement, _ app: XCUIApplication) {
        let translated = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "Translated"), object: page)
        XCTAssertEqual(XCTWaiter.wait(for: [translated], timeout: 30), .completed, app.debugDescription)
    }
    @MainActor private func openReader(_ extra: [String] = []) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--ui-phase2-preview", "--ui-webtoon-preview", "--ui-webtoon-session", UUID().uuidString, "--ui-translate-preview"]
            + extra + SavedSeriesView.everySeries + SavedSeriesView.everyCategory
        app.launch()
        XCTAssertTrue(app.waitForExplore(timeout: 15))
        app.openMangaCollection("sources")
        let source = app.mangaSource("preview-en")
        XCTAssertTrue(source.waitForExistence(timeout: 15)); source.tap()
        let title = app.buttons["manga-title-0"]
        XCTAssertTrue(title.waitForExistence(timeout: 15)); title.tap()
        XCTAssertTrue(app.buttons["manga-read"].waitForExistence(timeout: 15)); app.buttons["manga-read"].tap()
        XCTAssertTrue(app.images["webtoon-page-image-0"].waitForExistence(timeout: 20))
        return app
    }
    @MainActor private func capture(_ name: String, _ app: XCUIApplication) {
        let picture = XCTAttachment(screenshot: app.screenshot()); picture.name = "Translation-\(name)"; picture.lifetime = .keepAlways; add(picture)
    }
}
