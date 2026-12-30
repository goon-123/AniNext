import XCTest
import UIKit

/// The MangaBaka series page: More Info, Similar, and Read with the
/// person's own sources. Owned fixtures only (`SeriesPagePreview`): The Glass
/// Harbor is in both preview sources, Paper Moon Station in neither.
final class MangaBakaPageUITests: XCTestCase {
    @MainActor private func launch(_ extra: [String] = []) -> XCUIApplication {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["--ui-reset-content-preferences", "--ui-phase2-preview", "--ui-customization-preview", "--ui-webtoon-preview", "--ui-migration-preview",
                               "--ui-tracking-preview", "--ui-series-page-preview", "--ui-webtoon-session", UUID().uuidString] + extra
        app.launch()
        XCTAssertTrue(app.appTab("My Library").waitForExistence(timeout: 25))
        app.openMangaCollection("saved")
        return app
    }
    @MainActor private func open(_ title: String, _ app: XCUIApplication) -> XCUIElement {
        let card = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'manga-saved-title-' AND label BEGINSWITH %@", title)).firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 20), app.debugDescription); card.tap()
        let page = app.scrollViews["mangabaka-detail-scroll"]
        XCTAssertTrue(page.waitForExistence(timeout: 20), app.debugDescription)
        return page
    }
    @MainActor private func capture(_ name: String, _ app: XCUIApplication) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "MangaBakaPage-\(UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone")-\(name)"
        attachment.lifetime = .keepAlways; add(attachment)
    }
    @MainActor private func removeLink(_ app: XCUIApplication) {
        app.openSourcesSheet()
        app.revealSourcesRow("manga-remove-source-link").tap()
        let confirm = app.buttons["Remove link"].firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 10), app.debugDescription); confirm.tap()
        XCTAssertTrue(app.buttons["manga-find-source-link"].waitForExistence(timeout: 15), "The page asks where to read\n" + app.debugDescription)
    }

    /// Everything in More Info is in the open: rows, chips, bars, covers, the anime and the sites.
    @MainActor func testMoreInfoShowsItsRowsAndOpensThem() {
        let app = launch(), page = open("The Glass Harbor", app)
        let info = app.buttons["mangabaka-tab-More Info"]
        app.revealInContent(info); info.tap()
        let publishers = app.buttons["mangabaka-info-publishers"]
        app.revealInContent(publishers)
        XCTAssertTrue(publishers.label.contains("Harbor Press and 3 more"), publishers.label)
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'February 7, 2022'")).firstMatch.exists, app.debugDescription)
        let titles = app.buttons["mangabaka-info-titles"]
        app.revealInContent(titles)
        capture("Info-Top", app)
        titles.tap()
        XCTAssertTrue(app.navigationBars["Other titles"].waitForExistence(timeout: 10), app.debugDescription)
        capture("Other-Titles", app)
        app.navigationBars["Other titles"].buttons["Done"].tap()

        let tags = app.buttons["mangabaka-tags-expand"]
        app.revealInContent(tags); XCTAssertEqual(tags.label, "All 10 tags"); tags.tap()
        app.revealInContent(tags); XCTAssertEqual(tags.label, "Fewer tags")
        capture("Info-Tags", app)
        app.revealInContent(app.otherElements["mangabaka-ratings"])
        let anime = app.buttons["mangabaka-open-anime-1"]
        app.revealInContent(anime)
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Chapter 41'")).firstMatch.exists)
        capture("Info-Anime", app)
        let covers = app.buttons["mangabaka-covers-all"]
        app.revealInContent(covers); XCTAssertEqual(covers.label, "See every cover")
        capture("Info-Covers", app)
        covers.tap()
        XCTAssertTrue(app.navigationBars["Covers"].waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(app.buttons["Enlarge Volume 14 · EN"].waitForExistence(timeout: 10), app.debugDescription)
        capture("All-Covers", app)
        app.navigationBars["Covers"].buttons.firstMatch.tap()
        XCTAssertTrue(page.waitForExistence(timeout: 10))
        app.revealInContent(app.otherElements["mangabaka-sites"])
        for site in ["AniList", "MyAnimeList", "MangaUpdates", "Kitsu", "example.com"] {
            XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", site)).firstMatch.exists, "Missing \(site)\n" + app.debugDescription)
        }
        capture("Info-Sites", app)
    }

    /// Related series stand on top and aren't repeated; the switch changes the grid.
    @MainActor func testSimilarIsOneGridWithASwitch() {
        let app = launch(); _ = open("The Glass Harbor", app)
        let similar = app.buttons["mangabaka-tab-Similar"]
        app.revealInContent(similar); similar.tap()
        XCTAssertTrue(app.buttons["related-series-120"].waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertTrue(app.buttons["series-related-all"].label.contains("3"))
        let first = app.buttons["similar-series-100"]
        app.revealInContent(first)
        XCTAssertTrue(first.label.contains("30 tags"), first.label)
        XCTAssertFalse(app.buttons["similar-series-120"].exists, "A related series isn't listed twice")
        capture("Similar-Tags", app)
        let picker = app.segmentedControls["series-similar-picker"]
        app.revealInContent(picker, upward: false); picker.buttons["Readers like"].tap()
        let reader = app.buttons["similar-series-105"]
        XCTAssertTrue(reader.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertTrue(reader.label.contains("1.8k readers"), reader.label)
        capture("Similar-Readers", app)
        picker.buttons["In stacks"].tap()
        XCTAssertTrue(app.buttons["series-stack-901"].waitForExistence(timeout: 15), app.debugDescription)
        capture("Similar-Stacks", app)
        picker.buttons["Same tags"].tap()
        XCTAssertTrue(first.waitForExistence(timeout: 10), "What was loaded is still there"); app.revealInContent(first); first.tap()
        XCTAssertTrue(app.staticTexts["Salt and Starlight"].firstMatch.waitForExistence(timeout: 15), app.debugDescription)
    }

    /// Tapping a source looks for the series in it; Read here brings its chapters.
    @MainActor func testReadLooksInASourceAndBringsItsChapters() {
        let app = launch(); _ = open("The Glass Harbor", app)
        removeLink(app)
        let source = app.buttons["mangabaka-read-source-preview-mirror"]
        app.revealInContent(source)
        capture("Read-Sources", app)
        source.tap()
        let read = app.buttons["mangabaka-read-here"]
        XCTAssertTrue(read.waitForExistence(timeout: 20), app.debugDescription)
        let counted = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS '4 chapters'")).firstMatch
        XCTAssertTrue(counted.waitForExistence(timeout: 15), "Its chapters are counted\n" + app.debugDescription)
        app.revealInContent(read)
        capture("Read-Found", app)
        app.buttons["manga-find-source-link"].tap()
        let row = app.buttons["mangabaka-read-from-preview-mirror"]
        XCTAssertTrue(app.buttons["mangabaka-read-from-preview-en"].waitForExistence(timeout: 20), app.debugDescription)
        XCTAssertTrue(row.exists)
        capture("Read-All", app)
        app.revealInContent(row); row.tap()
        XCTAssertTrue(app.buttons["manga-source-menu"].waitForExistence(timeout: 25), "The chapters take the place of the sources\n" + app.debugDescription)
        capture("Read-Linked", app)
    }

    /// Looking everywhere shows each source while it is asked, and goes on while another tab is open.
    @MainActor func testLookingEverywhereGoesOnInAnotherTab() {
        let app = launch(["--ui-slow-source-search", "75"]); _ = open("The Glass Harbor", app)
        removeLink(app)
        let everywhere = app.buttons["manga-find-source-link"]
        app.revealInContent(everywhere); everywhere.tap()
        let first = app.buttons["mangabaka-read-from-preview-en"], second = app.buttons["mangabaka-read-from-preview-mirror"]
        XCTAssertTrue(first.waitForExistence(timeout: 14), "The quick source is there before the slow one\n" + app.debugDescription)
        XCTAssertFalse(second.exists)
        let atWork = app.descendants(matching: .any)["mangabaka-read-at-work-preview-mirror"]
        XCTAssertTrue(atWork.exists, app.debugDescription)
        capture("Read-Live", app)
        let info = app.buttons["mangabaka-tab-More Info"]
        app.revealInContent(info, upward: false); info.tap()
        XCTAssertTrue(app.descendants(matching: .any)["mangabaka-info-publishers"].waitForExistence(timeout: 10), app.debugDescription)
        capture("Read-Elsewhere", app)
        // The circle beside Read is there while a source is still being asked, and goes away
        // once the last one has answered. Nobody goes back to Read in between.
        let read = app.buttons["mangabaka-tab-Read"]
        let mark = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Still looking in your sources'")).firstMatch
        XCTAssertTrue(mark.exists, "It is still looking while More Info is open\n" + app.debugDescription)
        XCTAssertTrue(mark.waitForNonExistence(timeout: 100), "It never finished while More Info was open\n" + app.debugDescription)
        XCTAssertTrue(app.descendants(matching: .any)["mangabaka-info-publishers"].exists)
        capture("Read-Elsewhere-Done", app)
        read.tap()
        XCTAssertTrue(second.waitForExistence(timeout: 6), "It answered while More Info was open\n" + app.debugDescription)
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Found in 2 of your 2 sources'")).firstMatch.exists, app.debugDescription)
        capture("Read-Back", app)
    }
    /// A source that only has other titles shows them, as one of them can be this series after all.
    @MainActor func testOtherTitlesASourceCameUpWith() {
        let app = launch(["--ui-slow-source-search"]); _ = open("Lanterns After Rain", app)
        removeLink(app)
        let everywhere = app.buttons["manga-find-source-link"]
        app.revealInContent(everywhere); everywhere.tap()
        let similar = app.buttons["mangabaka-read-similar-preview-mirror"]
        XCTAssertTrue(similar.waitForExistence(timeout: 110), app.debugDescription)
        XCTAssertTrue(similar.label.contains("3 other titles"), similar.label)
        app.revealInContent(similar); similar.tap()
        let title = app.buttons["Blue Hour, Harbor Mirror"]
        app.revealInContent(title)
        capture("Read-Similar", app)
        title.tap()
        XCTAssertTrue(app.staticTexts["Blue Hour"].firstMatch.waitForExistence(timeout: 15), app.debugDescription)
    }
    /// The window of a source's own check says what is going on, then asks for the tap, then goes.
    @MainActor func testTheSiteCheckSaysWhatItIsDoing() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--ui-reset-content-preferences", "--ui-phase2-preview", "--ui-webtoon-preview", "--ui-site-check-preview"]
        app.launch()
        let notice = app.staticTexts["manga-site-check-notice"]
        XCTAssertTrue(notice.waitForExistence(timeout: 40), app.debugDescription)
        XCTAssertEqual(notice.label, "The site is checking your connection")
        capture("Check-Waiting", app)
        let box = app.buttons["Owned test box"]
        XCTAssertTrue(box.waitForExistence(timeout: 20), app.debugDescription)
        XCTAssertEqual(notice.label, "Tap the box to go on")
        capture("Check-Tap", app)
        box.tap()
        XCTAssertTrue(notice.waitForNonExistence(timeout: 10), "It closes by itself\n" + app.debugDescription)
    }

    /// A source without the series says so and offers the others.
    @MainActor func testASourceWithoutTheSeriesSaysSo() {
        let app = launch(); _ = open("Lanterns After Rain", app)
        removeLink(app)
        let source = app.buttons["mangabaka-read-source-preview-en"]
        app.revealInContent(source); source.tap()
        let answer = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "Glass House doesn't have it")).firstMatch
        XCTAssertTrue(answer.waitForExistence(timeout: 25), app.debugDescription)
        app.revealInContent(app.buttons["mangabaka-read-browse"])
        capture("Read-Missing", app)
        app.buttons["manga-find-source-link"].tap()
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'None of your sources has it'")).firstMatch.waitForExistence(timeout: 25), app.debugDescription)
        app.buttons["mangabaka-read-missing"].tap()
        XCTAssertTrue(app.staticTexts["Harbor Mirror"].firstMatch.waitForExistence(timeout: 5))
        capture("Read-None", app)
    }
}
