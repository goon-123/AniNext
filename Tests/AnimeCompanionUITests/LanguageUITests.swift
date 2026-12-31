import XCTest

/// AniNext in another language: every page still opens, says it in that language and
/// has room for it. Run it with `show_screens` to look at the pages.
final class LanguageUITests: XCTestCase {
    @MainActor private func launch(_ language: String?, extra: [String] = []) -> XCUIApplication {
        continueAfterFailure = true
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["--ui-reset-content-preferences", "--ui-phase2-preview", "--ui-customization-preview", "--ui-unified-preview",
                               "--ui-redesign-preview", "--ui-news-preview", "--ui-webtoon-preview", "--ui-tracking-preview", "--ui-tour-preview", "--ui-redesign-dark"]
            + (language.map { ["-AppleLanguages", "(\($0))"] } ?? []) + extra
        app.launch()
        XCTAssertTrue(app.buttons["home-customize"].waitForExistence(timeout: 40), app.debugDescription)
        return app
    }
    @MainActor private func capture(_ title: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = title; attachment.lifetime = .keepAlways; add(attachment)
    }
    @MainActor private func wait(_ seconds: TimeInterval) {
        _ = XCTWaiter.wait(for: [XCTestExpectation(description: "Settle")], timeout: seconds)
    }
    @MainActor private func scroll(_ app: XCUIApplication, _ title: String, screens: Int) {
        wait(2); capture("\(title)-1")
        for index in 1..<screens {
            let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.80)), to = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.14))
            from.press(forDuration: 0.05, thenDragTo: to, withVelocity: 500, thenHoldForDuration: 0.6)
            wait(1.2); capture("\(title)-\(index + 1)")
        }
    }
    @MainActor private func openSettings(_ app: XCUIApplication, library: String) {
        app.appTab(library).tap()
        let controls = app.buttons["library-controls"]
        XCTAssertTrue(controls.waitForExistence(timeout: 20), app.debugDescription); controls.tap()
        let settings = app.buttons["library-settings"]
        _ = settings.waitForExistence(timeout: 5)
        for _ in 0..<8 where !(settings.exists && settings.isHittable) { app.swipeUp() }
        settings.tap()
        XCTAssertTrue(app.buttons["settings-accounts"].waitForExistence(timeout: 15), app.debugDescription)
    }
    @MainActor private func openLanguage(_ app: XCUIApplication) {
        let row = app.buttons["settings-language"]
        for _ in 0..<8 where !(row.exists && row.isHittable) { app.swipeUp() }
        row.tap()
        XCTAssertTrue(app.buttons["language-device"].waitForExistence(timeout: 10), app.debugDescription)
    }

    @MainActor func testSpanishHomeAndExplore() {
        let app = launch("es")
        XCTAssertTrue(app.appTab("Inicio").exists, app.debugDescription)
        scroll(app, "ES-Home", screens: 5)
        app.appTab("Explorar").tap()
        XCTAssertTrue(app.buttons["explore-media-anime"].waitForExistence(timeout: 20), app.debugDescription)
        scroll(app, "ES-Explore-Anime", screens: 3)
        app.appTab("Explorar").tap(); wait(1)
        for _ in 0..<4 where !app.buttons["explore-media-written"].isHittable { app.swipeDown() }
        app.buttons["explore-media-written"].tap()
        scroll(app, "ES-Explore-Manga", screens: 4)
    }
    @MainActor func testSpanishLibraryAndSettings() {
        let app = launch("es")
        app.appTab("Mi biblioteca").tap(); scroll(app, "ES-Library", screens: 2)
        app.appTab("Mi biblioteca").tap(); wait(1)
        openSettings(app, library: "Mi biblioteca")
        XCTAssertTrue(app.staticTexts["Ajustes"].firstMatch.exists, app.debugDescription)
        scroll(app, "ES-Settings", screens: 3)
        openLanguage(app); wait(1); capture("ES-Language")
        XCTAssertTrue(app.buttons["language-es"].exists); XCTAssertTrue(app.buttons["language-en"].exists)
    }
    /// A page for each tab: an anime, a series on MangaBaka and one in a source, down to the reader.
    @MainActor func testSpanishAnimePage() {
        let app = launch("es")
        app.appTab("Mi biblioteca").tap()
        let entry = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'library-entry-'")).firstMatch
        XCTAssertTrue(entry.waitForExistence(timeout: 20), app.debugDescription); entry.tap()
        XCTAssertTrue(app.buttons["detail-options"].waitForExistence(timeout: 30), app.debugDescription)
        scroll(app, "ES-Anime-Page", screens: 3)
        app.buttons["detail-options"].tap(); wait(1.5); capture("ES-Anime-Menu")
    }
    @MainActor func testSpanishMangaPages() throws {
        guard XCUIApplication.isPhone else { throw XCTSkip("The pages say the same on iPad") }
        continueAfterFailure = true
        let app = XCUIApplication()
        app.launchArguments = ["--ui-reset-content-preferences", "--ui-phase2-preview", "--ui-customization-preview", "--ui-webtoon-preview", "--ui-migration-preview",
                               "--ui-tracking-preview", "--ui-series-page-preview", "--ui-redesign-dark", "--ui-webtoon-session", UUID().uuidString, "-AppleLanguages", "(es)"]
        app.launch()
        XCTAssertTrue(app.appTab("Mi biblioteca").waitForExistence(timeout: 40), app.debugDescription)
        app.appTab("Mi biblioteca").tap()
        let local = app.segmentedControls["library-section"].buttons["Local"]
        XCTAssertTrue(local.waitForExistence(timeout: 20), app.debugDescription); local.tap()
        let card = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'manga-saved-title-' AND label BEGINSWITH 'The Glass Harbor'")).firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 20), app.debugDescription); wait(1); capture("ES-Local"); card.tap()
        XCTAssertTrue(app.scrollViews["mangabaka-detail-scroll"].waitForExistence(timeout: 20), app.debugDescription)
        wait(2); capture("ES-Manga-Read")
        for tab in ["More Info", "Similar"] {
            let button = app.buttons["mangabaka-tab-" + tab]
            app.revealInContent(button); button.tap()
            scroll(app, "ES-Manga-" + tab.replacingOccurrences(of: " ", with: "-"), screens: 2)
        }
    }
    @MainActor func testSpanishSourcesAndDownloads() throws {
        guard XCUIApplication.isPhone else { throw XCTSkip("The pages say the same on iPad") }
        let app = launch("es")
        app.appTab("Descargas").tap(); wait(2); capture("ES-Downloads")
        app.appTab("Explorar").tap()
        XCTAssertTrue(app.buttons["explore-media-written"].waitForExistence(timeout: 20), app.debugDescription)
        app.buttons["explore-media-written"].tap()
        let sources = app.buttons["explore-reading-sources"]
        app.revealInContent(sources); sources.tap()
        XCTAssertTrue(app.buttons["my-sources-tab-add"].waitForExistence(timeout: 15), app.debugDescription)
        wait(2); capture("ES-Sources")
        app.buttons["my-sources-tab-add"].tap(); wait(2); capture("ES-Sources-Add")
        app.buttons["my-sources-tab-health"].tap(); wait(2); capture("ES-Sources-Health")
        app.buttons["my-sources-tab-installed"].tap()
        app.mangaSource("preview-en").tap()
        let title = app.buttons["manga-title-0"]
        XCTAssertTrue(title.waitForExistence(timeout: 20), app.debugDescription); wait(1); capture("ES-Source")
        title.tap()
        XCTAssertTrue(app.buttons["manga-read"].waitForExistence(timeout: 20), app.debugDescription)
        scroll(app, "ES-Source-Series", screens: 2)
        app.buttons["manga-read"].tap(); wait(3); capture("ES-Reader")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap(); wait(1.5); capture("ES-Reader-Controls")
    }
    /// The choice in Settings holds the next time the app opens, and can be taken back.
    @MainActor func testChoosingALanguage() {
        var app = launch(nil)
        openSettings(app, library: "My Library"); openLanguage(app)
        XCTAssertFalse(app.descendants(matching: .any)["language-reopen"].exists)
        app.buttons["language-es"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["language-reopen"].firstMatch.waitForExistence(timeout: 5), app.debugDescription)
        capture("Language-Reopen"); wait(1); app.terminate()

        app = launch(nil)
        XCTAssertTrue(app.appTab("Inicio").exists, app.debugDescription)
        openSettings(app, library: "Mi biblioteca"); openLanguage(app)
        app.buttons["language-device"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["language-reopen"].firstMatch.waitForExistence(timeout: 5), app.debugDescription)
        wait(1); app.terminate()

        app = launch(nil)
        XCTAssertTrue(app.appTab("Home").exists, app.debugDescription)
    }
}
