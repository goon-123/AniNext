import XCTest
import UIKit

/// The tidy MangaBaka series page: More Info, Similar, and Read with the
/// person's own sources. Owned fixtures only (`SeriesPagePreview`): The Glass
/// Harbor is in both preview sources, Paper Moon Station in neither.
final class MangaBakaPageUITests: XCTestCase {
    @MainActor private func launch(_ extra: [String] = []) -> XCUIApplication {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["--ui-reset-content-preferences", "--ui-phase2-preview", "--ui-customization-preview", "--ui-webtoon-preview", "--ui-migration-preview",
                               "--ui-tracking-preview", "--ui-series-page-preview", "-mangabaka.page.v1", "tidy", "--ui-webtoon-session", UUID().uuidString] + extra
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

    /// A source without the series says so and offers the others; the earlier page is one choice away.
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

    /// The page up to build 278 stays a choice.
    @MainActor func testTheEarlierPageStays() {
        let app = launch(["-mangabaka.page.v1", "classic"]); _ = open("The Glass Harbor", app)
        let info = app.buttons["mangabaka-tab-More Info"]
        app.revealInContent(info); info.tap()
        XCTAssertTrue(app.staticTexts["Information"].firstMatch.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertFalse(app.buttons["mangabaka-info-publishers"].exists)
        capture("Earlier-Info", app)
    }
}
