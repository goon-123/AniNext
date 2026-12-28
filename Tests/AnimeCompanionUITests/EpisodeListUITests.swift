import XCTest

/// An anime's episodes as slim rows, as numbers and as cards.
/// `--ui-long-series` gives the first library title 1,122 made-up episodes, 1,004 of them watched.
final class EpisodeListUITests: XCTestCase {
    @MainActor func testSlimRowsUnfoldTheirSummaryAndThePicturePlays() {
        let app = openEpisodes()
        // iPad's pages keep the cards until something else is chosen.
        if !XCUIApplication.isPhone { choose("Slim rows", app) }
        let next = app.buttons["episode-open-1005"]
        XCTAssertTrue(next.waitForExistence(timeout: 30), app.debugDescription)
        app.revealInContent(next)
        // Episode 1005's details come from the eleventh page, without the ten before it.
        wait(next, labelContains: "1005. Old Friends, New Swords")
        XCTAssertEqual(next.value as? String, "Unwatched")
        capture("Slim", app)
        next.tap()
        let mark = app.buttons["episode-mark-1005"], play = app.buttons["episode-details-play-1005"]
        XCTAssertTrue(mark.waitForExistence(timeout: 10), app.debugDescription); XCTAssertTrue(play.exists)
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Part 1005 of the long way home'")).firstMatch.exists, app.debugDescription)
        capture("Slim-Unfolded", app)
        next.tap()
        XCTAssertTrue(mark.waitForNonExistence(timeout: 10))
        app.buttons["episode-play-1005"].tap()
        let episode = app.buttons["playback-episode"]
        XCTAssertTrue(episode.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertTrue(plain(episode.label).contains("1005"), episode.label)
    }

    @MainActor func testALongSeriesShowsItsNumbersAndRemembersThem() {
        let app = openEpisodes()
        let layout = app.buttons["episode-layout-switch"]
        XCTAssertTrue(layout.waitForExistence(timeout: 30), app.debugDescription)
        app.revealInContent(layout)
        XCTAssertEqual(layout.label, "Show as numbers")
        layout.tap()
        let title = element("episode-chosen-title", app)
        XCTAssertTrue(title.waitForExistence(timeout: 15), app.debugDescription)
        wait(title, labelContains: "1005. Old Friends, New Swords")
        XCTAssertEqual(plain(element("episode-numbers-progress", app).label), "1004 of 1122 watched")
        // Numbers are only there once they are on the screen.
        let first = app.buttons["episode-number-1005"]
        app.revealInContent(first)
        XCTAssertTrue(first.isSelected, "Starts on the next one to watch")
        XCTAssertTrue(app.buttons["episode-part-1001"].isSelected)
        capture("Numbers", app)

        // A number shows its episode on top, also when the top had gone off the screen.
        let further = app.buttons["episode-number-1080"]
        app.revealInContent(further); further.tap()
        wait(title, labelContains: "1080. Ice Road")
        XCTAssertTrue(app.buttons["episode-play-1080"].waitForExistence(timeout: 10))
        let back = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in title.isHittable }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [back], timeout: 15), .completed, "The chosen episode comes back on the screen\n" + app.debugDescription)
        XCTAssertTrue(app.buttons["episode-mark-1080"].label.contains("up to here"), app.buttons["episode-mark-1080"].label)
        capture("Numbers-Chosen", app)

        // Any episode by its number, and another part of the numbers without choosing one.
        let field = app.textFields["episode-number-field"]
        app.revealInContent(field, upward: false); field.tap(); field.typeText("57")
        wait(title, labelContains: "57. Feathers")
        app.buttons["Done"].firstMatch.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 10))
        let typed = app.buttons["episode-number-57"]
        app.revealInContent(typed)
        XCTAssertEqual(typed.label, "Episode 57, watched"); XCTAssertTrue(typed.isSelected)
        let part = app.buttons["episode-part-101"]
        app.revealInContent(part); part.tap()
        app.revealInContent(app.buttons["episode-number-110"])
        XCTAssertFalse(typed.exists)
        XCTAssertTrue(title.label.contains("57. Feathers"), title.label)

        app.terminate()
        app.launchArguments.removeAll { $0 == "--ui-fresh-feeds-and-chapters" }
        app.launch(); openTheEpisodes(app)
        XCTAssertTrue(title.waitForExistence(timeout: 30), "Numbers stay with this anime\n" + app.debugDescription)
        app.revealInContent(layout)
        XCTAssertEqual(layout.label, "Show as a list")
        layout.tap()
        XCTAssertTrue(title.waitForNonExistence(timeout: 10))
    }

    @MainActor func testTheOptionsHaveAllThreeLayouts() {
        let app = openEpisodes()
        app.revealInContent(app.buttons["chapter-filter-button"])
        choose("Numbers", app) {
            XCTAssertTrue(app.segmentedControls["episode-filter-picker"].waitForNonExistence(timeout: 10), "Numbers always shows every episode")
        }
        XCTAssertTrue(element("episode-chosen-title", app).waitForExistence(timeout: 15), app.debugDescription)
        choose("Cards", app)
        // A card's buttons all carry the row's name.
        XCTAssertTrue(app.buttons["Find streams for episode 1005"].waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertFalse(app.buttons["episode-open-1005"].exists, "Cards look as before"); XCTAssertFalse(element("episode-chosen-title", app).exists)
        capture("Cards", app)
        choose("Slim rows", app)
        XCTAssertTrue(app.buttons["episode-open-1005"].waitForExistence(timeout: 15), app.debugDescription)
    }

    // MARK: Helpers

    /// "1,004 of 1,122" as "1004 of 1122".
    private func plain(_ text: String) -> String { text.replacingOccurrences(of: ",", with: "") }

    @MainActor private func openEpisodes() -> XCUIApplication {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["--ui-phase2-preview", "--ui-library-design-preview", "--ui-library-detail-preview", "--ui-long-series",
                               "--ui-playback-preview", "--ui-reset-content-preferences", "--ui-fresh-feeds-and-chapters"]
        app.launch(); openTheEpisodes(app)
        return app
    }
    @MainActor private func openTheEpisodes(_ app: XCUIApplication) {
        XCTAssertTrue(app.appTab("My Library").waitForExistence(timeout: 25)); app.appTab("My Library").tap()
        let entry = app.buttons["library-entry-1"]
        XCTAssertTrue(entry.waitForExistence(timeout: 15), app.debugDescription)
        app.revealInContent(entry); entry.tap()
        XCTAssertTrue(app.buttons["chapter-filter-button"].waitForExistence(timeout: 30), app.debugDescription)
    }
    @MainActor private func choose(_ layout: String, _ app: XCUIApplication, then check: () -> Void = {}) {
        let options = app.buttons["chapter-filter-button"]
        if !options.isHittable { app.revealInContent(options) }
        options.tap()
        let picker = app.segmentedControls["episode-layout-picker"]
        XCTAssertTrue(picker.waitForExistence(timeout: 10), app.debugDescription)
        picker.buttons[layout].tap()
        XCTAssertTrue(picker.buttons[layout].isSelected)
        check()
        capture("Options-" + layout.replacingOccurrences(of: " ", with: "-"), app)
        app.navigationBars["Episodes"].buttons["Done"].tap()
        XCTAssertTrue(picker.waitForNonExistence(timeout: 10))
    }
    @MainActor private func element(_ id: String, _ app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }
    @MainActor private func wait(_ element: XCUIElement, labelContains text: String) {
        let done = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label CONTAINS %@", text), object: element)
        XCTAssertEqual(XCTWaiter.wait(for: [done], timeout: 30), .completed, "Expected “\(text)” in “\(element.label)”")
    }
    @MainActor private func capture(_ name: String, _ app: XCUIApplication) {
        let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = "Episodes-\(name)"; shot.lifetime = .keepAlways; add(shot)
    }
}
