import XCTest

/// With a made-up TV that is never contacted.
final class TVPlaybackUITests: XCTestCase {
    @MainActor private func open(_ arguments: [String]) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication(); app.launchArguments = ["--ui-library-preview", "--ui-playback-preview", "--ui-reset-content-preferences"] + arguments; app.launch()
        XCTAssertTrue(app.appTab("My Library").waitForExistence(timeout: 30))
        return app
    }
    @MainActor private func capture(_ app: XCUIApplication, _ name: String) {
        let picture = XCTAttachment(screenshot: app.screenshot()); picture.name = name; picture.lifetime = .keepAlways; add(picture)
    }
    @MainActor private func openSettingsPage(_ app: XCUIApplication) {
        app.openExploreControl("explore-settings")
        app.revealSettingsDestination("settings-player"); app.buttons["settings-player"].tap()
        let row = app.buttons["settings-tv"]
        XCTAssertTrue(row.waitForExistence(timeout: 10)); app.revealInContent(row); row.tap()
        XCTAssertTrue(app.navigationBars["Play on TV"].waitForExistence(timeout: 10))
    }

    @MainActor func testAStreamGoesToTheChosenTV() throws {
        let app = open(["--ui-tv-preview"])
        app.appTab("My Library").tap(); app.watchLibraryEntry(1)
        let choice = app.buttons["playback-destination"]
        XCTAssertTrue(choice.waitForExistence(timeout: 20)); choice.tap()
        let tv = app.buttons["Living Room"]
        XCTAssertTrue(tv.waitForExistence(timeout: 5)); capture(app, "TV-Choice"); tv.tap()
        XCTAssertTrue(app.buttons["Plays on Living Room"].waitForExistence(timeout: 5))
        let source = app.buttons["playback-source-0"]
        XCTAssertTrue(source.waitForExistence(timeout: 15))
        for _ in 0..<8 where !source.isHittable { app.contentSurface.swipeUp() }
        source.tap()
        // The remote opens by itself, with the video's chapters.
        XCTAssertTrue(app.staticTexts["tv-remote-title"].waitForExistence(timeout: 10)); capture(app, "TV-Remote")
        let pause = app.buttons["tv-remote-pause"]
        XCTAssertEqual(pause.label, "Play"); pause.tap(); XCTAssertEqual(pause.label, "Pause")
        app.swipeUp()
        let ending = app.buttons["tv-remote-chapter-3"]
        XCTAssertTrue(ending.waitForExistence(timeout: 5)); XCTAssertFalse(ending.isSelected); ending.tap()
        XCTAssertTrue(NSPredicate(format: "isSelected == true").evaluate(with: ending)); capture(app, "TV-Remote-Chapters")
        app.buttons["tv-remote-done"].tap()
        let again = app.buttons["tv-remote-open"]
        XCTAssertTrue(again.waitForExistence(timeout: 5)); XCTAssertTrue(app.buttons["tv-bar"].exists)
        let message = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Preview TV · ' AND label ENDSWITH 'Episode 9'")).firstMatch
        XCTAssertTrue(message.waitForExistence(timeout: 10)); capture(app, "TV-Playing")
    }
    @MainActor func testSettingsPageConnectsAndDisconnects() throws {
        let app = open(["--ui-tv-preview"])
        openSettingsPage(app)
        XCTAssertTrue(app.switches["tv-on"].waitForExistence(timeout: 5)); XCTAssertTrue(app.buttons["tv-remote-start"].exists); capture(app, "TV-Settings-Connected")
        let leave = app.buttons["Disconnect this TV"]
        app.revealInContent(leave); leave.tap()
        let sure = app.buttons.matching(NSPredicate(format: "label == 'Disconnect'")).firstMatch
        XCTAssertTrue(sure.waitForExistence(timeout: 5)); sure.tap()
        let field = app.textFields["tv-code"]
        XCTAssertTrue(field.waitForExistence(timeout: 10)); app.revealInContent(field)
        XCTAssertFalse(app.buttons["tv-connect"].isEnabled); capture(app, "TV-Settings-Connect")
    }
}
