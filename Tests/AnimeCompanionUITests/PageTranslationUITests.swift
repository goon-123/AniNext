import XCTest

/// Translating pages in the reader, with made-up Korean balloons and answers that need no network.
final class PageTranslationUITests: XCTestCase {
    @MainActor
    func testTranslatingPagesAndShowingTheOriginalAgain() {
        let app = openReader()
        let page = app.images["webtoon-page-image-0"], button = app.buttons["webtoon-translate"]
        capture("Original", app)
        openOptions(app)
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
        let next = app.images["webtoon-page-image-1"]
        for _ in 0..<6 where !next.exists || next.frame.minY > app.frame.height * 0.6 { app.scrollViews["webtoon-canvas"].swipeUp(velocity: .slow) }
        waitForTranslation(next, app)
        capture("Translated-Next", app)
        for _ in 0..<8 where !page.exists { app.scrollViews["webtoon-canvas"].swipeDown(velocity: .slow) }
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
        openOptions(app)
        chooseKorean(app); app.buttons["translate-start"].tap()
        let retry = app.buttons["webtoon-translate-retry"]
        XCTAssertTrue(retry.waitForExistence(timeout: 20), app.debugDescription)
        XCTAssertTrue(page.exists); XCTAssertNotEqual(page.value as? String, "Translated")
        capture("Failure", app)
        retry.tap()
        waitForTranslation(page, app)
    }
    @MainActor
    func testTheNextFreeTranslatorTakesOverAndSaysWhy() {
        let app = openReader(["--ui-translate-switches"])
        openOptions(app)
        chooseKorean(app); app.buttons["translate-start"].tap()
        let notice = app.staticTexts["webtoon-translate-notice"]
        XCTAssertTrue(notice.waitForExistence(timeout: 60), app.debugDescription)
        XCTAssertTrue(notice.label.contains("Gemini"), notice.label)
        capture("Switched", app)
        waitForTranslation(app.images["webtoon-page-image-0"], app)
        XCTAssertFalse(app.buttons["webtoon-translate-retry"].exists)
        XCTAssertTrue(notice.waitForNonExistence(timeout: 20), "It must not stay in the way")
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
        XCTAssertTrue(app.navigationBars["Translate pages"].waitForExistence(timeout: 10), app.debugDescription)
        // The sheet is half as high as the screen, and a list holds only what it shows.
        let google = app.buttons["translate-with-google"]
        for _ in 0..<4 where !google.exists { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(google.isSelected, app.debugDescription)
        let local = app.buttons["translate-with-local"]
        for _ in 0..<8 where !local.isHittable { app.swipeUp(velocity: .slow) }
        capture("Free", app)
        local.tap()
        // The simulator can't run one, so it says so and offers no download.
        XCTAssertTrue(app.staticTexts["local-model-obstacle"].waitForExistence(timeout: 10), app.debugDescription)
        capture("Models", app)
        app.navigationBars["Downloaded models"].buttons.firstMatch.tap()
        XCTAssertTrue(local.waitForExistence(timeout: 10))
        // At the very edge it counts as hittable, but the tap is the system's.
        for _ in 0..<8 where !claude.exists || claude.frame.maxY > app.frame.maxY - 60 { app.swipeUp(velocity: .slow) }
        XCTAssertFalse(app.buttons["translate-start"].exists)
        capture("Paid", app)
        app.swipeUp(); capture("End", app); app.swipeDown(velocity: .slow)
        for _ in 0..<8 where !claude.exists || claude.frame.maxY > app.frame.maxY - 60 { app.swipeUp(velocity: .slow) }
        for _ in 0..<4 where !claude.isHittable { app.swipeDown(velocity: .slow) }
        claude.tap()
        let field = app.secureTextFields["translate-key-field"]
        XCTAssertTrue(field.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertFalse(app.buttons["translate-key-save"].isEnabled)
        capture("Key", app)
    }

    @MainActor private func openOptions(_ app: XCUIApplication) {
        let button = app.buttons["webtoon-translate"], sheet = app.navigationBars["Translate pages"]
        XCTAssertTrue(button.waitForExistence(timeout: 10), app.debugDescription); button.tap()
        // A slow Mac can lose the first tap.
        if !sheet.waitForExistence(timeout: 15) { print("The first tap on Translate was lost"); button.tap() }
        XCTAssertTrue(sheet.waitForExistence(timeout: 15), app.debugDescription)
    }
    @MainActor private func chooseKorean(_ app: XCUIApplication) {
        let picker = app.descendants(matching: .any).matching(identifier: "translate-from").firstMatch
        XCTAssertTrue(picker.waitForExistence(timeout: 10), app.debugDescription)
        app.pickChoice(picker, "Korean")
    }
    @MainActor private func waitForTranslation(_ page: XCUIElement, _ app: XCUIApplication) {
        let translated = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "Translated"), object: page)
        XCTAssertEqual(XCTWaiter.wait(for: [translated], timeout: 60), .completed, app.debugDescription)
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
