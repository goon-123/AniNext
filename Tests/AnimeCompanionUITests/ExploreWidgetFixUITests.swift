import XCTest
import UIKit

/// Short offline checks for Explore controls and the cinematic series destinations.
final class ExploreWidgetFixUITests: XCTestCase {
    @MainActor func testSeriesOpensEpisodesFirstAndCommentsHaveTwoDestinations() {
        let app = launch()
        app.pictureTitle(1).tap()
        let comments = app.buttons["detail-floating-comments"]
        XCTAssertTrue(comments.waitForExistence(timeout: 15))
        capture("Series-Cinematic-Header")
        let moreInfo = app.buttons["More Info"]
        for _ in 0..<8 {
            if moreInfo.exists && moreInfo.isHittable { break }
            app.scrollViews["anime-detail-scroll"].swipeUp()
        }
        XCTAssertTrue(moreInfo.isHittable)
        XCTAssertTrue(app.buttons["Episodes"].isSelected, "Episodes must be the initial tab")
        moreInfo.tap()
        XCTAssertTrue(app.descendants(matching: .any).matching(identifier: "series-info-tab").firstMatch.waitForExistence(timeout: 10))
        capture("Series-More-Info")
        comments.tap()
        let tabs = app.segmentedControls["series-community-tabs"]
        XCTAssertTrue(tabs.waitForExistence(timeout: 10))
        XCTAssertTrue(tabs.buttons["Series Reviews"].exists)
        XCTAssertTrue(tabs.buttons["Episode Comments"].exists)
        capture("Series-Reviews-And-Comments")
    }
    /// Rows are held and dragged like on Home, turned off and on, and nothing else can be added.
    @MainActor func testRowsMoveAndTurnOffLikeOnHomeAndStayThatWay() {
        let app = launch()
        app.openExploreOptions()
        XCTAssertFalse(app.buttons["explore-add-widgets"].exists, "Explore only has its own rows")
        let first = element("explore-visible-catalog.topTen", app), second = element("explore-visible-catalog.seasonal", app)
        app.revealInContent(second)
        XCTAssertTrue(first.exists, app.debugDescription); XCTAssertLessThan(first.frame.minY, second.frame.minY)
        capture("Explore-Options")
        second.press(forDuration: 1, thenDragTo: first, withVelocity: .slow, thenHoldForDuration: 0.5)
        let moved = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in second.exists && first.exists && second.frame.minY < first.frame.minY }, object: nil)
        capture("Explore-Options-Dragged")
        // A slow Mac takes seconds for each look at the rows.
        XCTAssertEqual(XCTWaiter.wait(for: [moved], timeout: 40), .completed, "The row must be above the one it was dropped on\n" + app.debugDescription)
        app.buttons["explore-hide-catalog.topTen"].tap()
        let on = app.buttons["explore-show-catalog.topTen"]
        app.revealInContent(on); capture("Explore-Options-Turned-Off")
        app.closeExploreOptions()
        XCTAssertFalse(app.buttons["explore-category-topTen"].exists)

        app.terminate()
        app.launchArguments.removeAll { $0 == "--ui-reset-content-preferences" }
        app.launch()
        XCTAssertTrue(app.buttons["explore-customize"].waitForExistence(timeout: 20))
        app.openExploreOptions()
        app.revealInContent(on); on.tap()
        app.revealInContent(first, upward: false)
        XCTAssertLessThan(second.frame.minY, first.frame.minY, "The order must survive a relaunch")
    }

    /// The lists are one row, which moves as one. Its page has each of them.
    @MainActor func testMangaListsAreOneRowWithTheirOwnPage() {
        let app = launch()
        app.openMangaExplore()
        app.openExploreOptions()
        let lists = app.buttons.matching(NSPredicate(format: "label == 'Options for Lists'")).firstMatch
        app.revealInContent(lists); capture("Manga-Options"); lists.tap()
        let gems = app.switches["explore-list-catalog.gems"]
        XCTAssertTrue(gems.waitForExistence(timeout: 10), app.debugDescription)
        app.flip(gems, to: "0"); capture("Manga-Options-Lists")
        app.navigationBars["Lists"].buttons.firstMatch.tap()
        let on = app.buttons["explore-show-catalog.gems"]
        app.revealInContent(on); on.tap()
        let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: on)
        XCTAssertEqual(XCTWaiter.wait(for: [gone], timeout: 10), .completed)
        app.closeExploreOptions()
    }

    @MainActor func testSpotlightHasNoTopGapAndHiddenSpotlightKeepsRowsBelowTheHeader() {
        let app = launch()
        assertNoSpotlightGap(app)
        capture("Explore-Spotlight-No-Top-Gap")
        app.openExploreOptions()
        let off = app.buttons["explore-hide-catalog.spotlight"], on = app.buttons["explore-show-catalog.spotlight"]
        app.revealInContent(off); off.tap()
        app.closeExploreOptions()
        // iPhone starts with the kinds of shows, iPad with the seasons.
        let first = app.buttons[XCUIApplication.isPhone ? "explore-kind-tv" : "explore-season-winter"]
        XCTAssertTrue(first.waitForExistence(timeout: 10))
        let header = element("explore-media-switch", app)
        // The editor may still be sliding away.
        let shown = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isHittable == true"), object: first)
        XCTAssertEqual(XCTWaiter.wait(for: [shown], timeout: 8), .completed,
                       "First chip \(first.frame), header \(header.frame), page \(app.scrollViews["explore-scroll"].frame)\n" + app.debugDescription)
        XCTAssertGreaterThanOrEqual(first.frame.minY, header.frame.maxY - 1,
            "Without the picture the page starts below the fixed header")
        XCTAssertFalse(element("explore-picture", app).exists)
        capture("Explore-Hidden-Spotlight-Safe-Header")
        app.openExploreOptions()
        app.revealInContent(on); on.tap()
        app.closeExploreOptions()
        assertNoSpotlightGap(app)
    }
    @MainActor private func launch() -> XCUIApplication {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["--ui-phase2-preview", "--ui-catalog-loading-preview", "--ui-reset-content-preferences"]
        app.launch()
        XCTAssertTrue(app.buttons["explore-customize"].waitForExistence(timeout: 20))
        XCTAssertTrue(app.pictureTitle(1).waitForExistence(timeout: 20))
        return app
    }
    @MainActor private func assertNoSpotlightGap(_ app: XCUIApplication) {
        let picture = element("explore-picture", app)
        XCTAssertTrue(picture.waitForExistence(timeout: 15))
        let header = element("explore-media-switch", app)
        XCTAssertGreaterThan(picture.frame.height, 300)
        XCTAssertLessThanOrEqual(picture.frame.minY, header.frame.maxY + 1,
            "The picture must touch or extend behind the fixed header")
    }
    @MainActor private func element(_ id: String, _ app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }
    @MainActor private func capture(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name; attachment.lifetime = .keepAlways; add(attachment)
    }
}
