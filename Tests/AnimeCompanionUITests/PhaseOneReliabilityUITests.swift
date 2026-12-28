import XCTest
import UIKit

final class PhaseOneReliabilityUITests: XCTestCase {
    @MainActor
    func testMalformedSourceTextIsCleanedAndOriginalTextIsAvailableOnDemand() throws {
        let app = openPlayback(extra: ["--ui-playback-malformed-source"])
        let source = app.buttons["playback-source-0"]
        XCTAssertTrue(source.label.contains("1080p · English audio"))
        XCTAssertTrue(source.label.contains("2.4 GB"))
        XCTAssertFalse(source.label.contains("invalid expression"))
        app.buttons["playback-source-info-0"].tap()
        XCTAssertTrue(app.navigationBars["Source information"].waitForExistence(timeout: 10))
        let original = app.descendants(matching: .any).matching(identifier: "playback-original-source-text").firstMatch
        XCTAssertTrue(original.waitForExistence(timeout: 10)); original.tap()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "invalid expression")).firstMatch.waitForExistence(timeout: 10))
        capture("Source-Information")
        app.buttons["close-source-information"].tap()
        XCTAssertTrue(source.waitForExistence(timeout: 10)); source.tap()
        XCTAssertTrue(app.staticTexts["Preview launch · Episode 9"].waitForExistence(timeout: 10))
    }
    @MainActor
    func testFailedSourceRefreshKeepsTheSelectedEpisodeAndPreviouslyLoadedSources() throws {
        let app = openPlayback(extra: ["--ui-playback-refresh-failure"])
        app.chooseInStreamMenu("stream-picker-options", "Look again")
        let status = app.buttons["stream-search-status"]
        let failed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", "UI preview didn't answer"), object: status)
        XCTAssertEqual(XCTWaiter.wait(for: [failed], timeout: 15), .completed, app.debugDescription)
        app.revealInContent(status); status.tap()
        let notice = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "The add-on could not be reached or timed out.")).firstMatch
        XCTAssertTrue(notice.waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["playback-source-0"].exists)
        app.assertPlaybackEpisode(9)
        XCTAssertFalse(app.staticTexts["playback-empty-results"].exists)
        let source = app.buttons["playback-source-0"]
        app.revealInContent(source, upward: false); source.tap()
        XCTAssertTrue(app.staticTexts["Preview launch · Episode 9"].waitForExistence(timeout: 10))
        capture("Sources-Preserved-After-Failed-Refresh")
    }
    @MainActor
    func testVidHubReturnSavesResumeOnlyForTheLaunchedEpisode() throws {
        let app = openPlayback(extra: ["--ui-playback-return-preview"])
        let source = app.buttons["playback-source-0"]
        source.tap()
        func says(_ start: String, _ message: String) {
            let said = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label BEGINSWITH %@", start), object: source)
            XCTAssertEqual(XCTWaiter.wait(for: [said], timeout: 15), .completed, "\(message): \(source.label)")
        }
        says("Resume at 2:05 · ", "The button says where it stopped")
        capture("Resume-On-The-Play-Button")
        let restart = app.buttons["playback-restart"]
        app.revealInContent(restart); restart.tap(); says("Play from the beginning · ", "Starting over is a tap away"); restart.tap()
        says("Resume at 2:05 · ", "And back")
        XCTAssertTrue(app.staticTexts["playback-anilist-progress"].label.contains("8 episodes watched"), "A player return must not change AniList progress")
        app.choosePlaybackEpisode(10)
        let updated = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label CONTAINS %@", "anilist:1:10.json"), object: source)
        XCTAssertEqual(XCTWaiter.wait(for: [updated], timeout: 15), .completed)
        says("Play · ", "Episode 10 has nothing to go on with")
        capture("Callback-Progress-Isolated-By-Episode")
        app.buttons["Done"].tap()
        // Watching from the library leaves the library underneath.
        app.watchLibraryEntry(1)
        app.assertPlaybackEpisode(9)
        XCTAssertTrue(source.waitForExistence(timeout: 15))
        says("Resume at 2:05 · ", "The saved time still belongs to AniList's next episode, not episode 10")
    }
    @MainActor
    func testDubFilterFindsAMatchBeyondTheFirstFourPages() throws {
        let app = openFilteredDiscovery(search: "deep")
        XCTAssertTrue(app.buttons["discovery-entry-990206"].waitForExistence(timeout: 20))
        XCTAssertFalse(app.staticTexts["No matching titles"].exists)
        XCTAssertFalse(app.buttons["discovery-more"].exists)
        capture("Dub-Match-Beyond-Early-Pages")
    }
    @MainActor
    func testPartialFilteredScanExplainsCoverageAndCanContinueToCatalogEnd() throws {
        let app = openFilteredDiscovery(search: "empty")
        // This fixture excludes the only dubbed title from every page of this search.
        XCTAssertTrue(app.staticTexts["No matches yet"].waitForExistence(timeout: 20))
        XCTAssertTrue(app.staticTexts["discovery-partial-results"].exists)
        XCTAssertFalse(app.staticTexts["No matching titles"].exists)
        XCTAssertFalse(app.buttons["discovery-more"].exists)
        for _ in 0..<8 where !app.staticTexts["No matching titles"].exists { app.browseSurface.swipeUp() }
        XCTAssertTrue(app.staticTexts["No matching titles"].waitForExistence(timeout: 20))
        capture("Filtered-Catalog-Fully-Checked")
    }
    @MainActor
    private func openFilteredDiscovery(search: String) -> XCUIApplication {
        continueAfterFailure = false; XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["--ui-discovery-preview", "--ui-reset-content-preferences"]
        app.launch()
        XCTAssertTrue(app.waitForExplore(timeout: 20))
        app.openExploreControl("explore-dub-filter-toolbar")
        XCTAssertTrue(app.buttons["dub-filter-reset"].waitForExistence(timeout: 10)); app.buttons["dub-filter-reset"].tap()
        app.buttons["dub-filter-available"].tap(); app.buttons["Done"].tap()
        app.openAnimeCatalogSearch()
        let field = app.textFields["discovery-search"]
        XCTAssertTrue(field.waitForExistence(timeout: 10)); field.tap(); field.typeText(search + "\n")
        return app
    }
    @MainActor
    private func openPlayback(extra: [String]) -> XCUIApplication {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["--ui-library-preview", "--ui-playback-preview", "--ui-reset-content-preferences"] + extra
        app.launch()
        XCTAssertTrue(app.appTab("My Library").waitForExistence(timeout: 30)); app.appTab("My Library").tap()
        app.watchLibraryEntry(1)
        XCTAssertTrue(app.buttons["playback-source-0"].waitForExistence(timeout: 15))
        app.assertPlaybackEpisode(9)
        return app
    }
    @MainActor private func capture(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = "Phase-1-\(UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone")-\(name)"
        attachment.lifetime = .keepAlways; add(attachment)
    }
}
