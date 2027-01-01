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
        XCTAssertEqual(app.buttons["tv-remote-audio"].value as? String, "English")
        let title = app.navigationBars["Living Room"].frame
        app.buttons["tv-remote-speed"].tap()
        let usual = app.buttons["tv-speed-250"], shown = app.staticTexts["tv-speed-value"]
        XCTAssertTrue(usual.waitForExistence(timeout: 5)); usual.tap(); XCTAssertEqual(shown.label, "2.5×")
        app.buttons["tv-speed-faster"].tap(); XCTAssertEqual(shown.label, "2.55×")
        app.sliders["tv-speed-slider"].adjust(toNormalizedSliderPosition: 1); XCTAssertEqual(shown.label, "5×"); XCTAssertFalse(app.buttons["tv-speed-faster"].isEnabled)
        app.buttons["tv-speed-150"].tap(); XCTAssertEqual(shown.label, "1.5×")
        XCTAssertTrue(app.buttons["tv-speed-150"].isSelected); capture(app, "TV-Remote-Speed")
        // Beside the popover, on the remote's title bar.
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: title.minX + 4, dy: title.midY)).tap()
        XCTAssertTrue(shown.waitForNonExistence(timeout: 5))
        XCTAssertEqual(app.buttons["tv-remote-speed"].value as? String, "1.5×")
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
    /// The bar above the tabs, and lower where a page has none.
    @MainActor func testTheBarSitsRightAboveTheTabs() throws {
        let app = open(["--ui-tv-preview", "--ui-tv-remote-preview", "--ui-tv-playing-preview"])
        let bar = app.buttons["tv-bar"]
        XCTAssertTrue(bar.waitForExistence(timeout: 20)); capture(app, "TV-Bar-Tabs")
        let above = bar.frame.maxY
        app.appTab("My Library").tap()
        let entry = app.buttons["library-entry-1"]
        XCTAssertTrue(entry.waitForExistence(timeout: 45)); app.revealInContent(entry); entry.tap()
        XCTAssertTrue(app.buttons["detail-floating-comments"].waitForExistence(timeout: 20))
        let comments = app.buttons["detail-floating-comments"].frame
        let lower = NSPredicate { _, _ in abs(bar.frame.midY - comments.midY) < 8 }
        XCTAssertEqual(XCTWaiter.wait(for: [expectation(for: lower, evaluatedWith: nil)], timeout: 5), .completed, "\(bar.frame) beside \(comments)")
        capture(app, "TV-Bar-Page")
        XCTAssertGreaterThan(bar.frame.minX, comments.maxX); XCTAssertGreaterThanOrEqual(bar.frame.maxY, above - 8)
        bar.tap(); XCTAssertTrue(app.staticTexts["tv-remote-title"].waitForExistence(timeout: 10)); capture(app, "TV-Remote-Volume")
        // The website shows this one.
        app.buttons["tv-remote-speed"].tap(); XCTAssertTrue(app.buttons["tv-speed-125"].waitForExistence(timeout: 5))
        app.buttons["tv-speed-125"].tap(); XCTAssertEqual(app.staticTexts["tv-speed-value"].label, "1.25×"); capture(app, "TV-Website-Speed")
    }
    @MainActor func testTheKeysOfTheTVsRemote() throws {
        let app = open(["--ui-tv-preview", "--ui-tv-remote-preview"])
        openSettingsPage(app)
        let remote = app.buttons["tv-open-remote"]
        app.revealInContent(remote); remote.tap()
        XCTAssertTrue(app.buttons["tv-key-ok"].waitForExistence(timeout: 10)); capture(app, "TV-Keys")
        for key in ["power", "up", "left", "ok", "right", "down", "back", "home", "play", "rewind", "forward"] { XCTAssertTrue(app.buttons["tv-key-" + key].isHittable, key) }
        app.buttons["tv-key-up"].tap(); app.buttons["tv-key-ok"].tap()
        app.buttons["tv-key-typing"].tap()
        let field = app.textFields["tv-type"]
        XCTAssertTrue(field.waitForExistence(timeout: 5)); field.tap(); field.typeText("Frieren"); capture(app, "TV-Keys-Typing")
        app.buttons["tv-type-send"].tap(); XCTAssertNotEqual(field.value as? String, "Frieren")
        app.buttons["tv-remote-done"].tap()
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
