import XCTest

final class CommunityExperienceUITests: XCTestCase {
    /// Watched episodes stand apart from the ones to come; a conversation is
    /// read, liked, answered and saved.
    @MainActor func testReadyConversationsTakeLikesRepliesAndBookmarks() {
        let app = launch()
        let ready = app.buttons["community-thread-7101"]
        XCTAssertTrue(ready.waitForExistence(timeout: 20), app.debugDescription)
        XCTAssertTrue(app.buttons["community-thread-7104"].exists)
        XCTAssertFalse(app.buttons["community-thread-7103"].exists, "Episode 11 is still to be watched")
        let quoted = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label CONTAINS %@", "worth the wait"), object: ready)
        XCTAssertEqual(XCTWaiter.wait(for: [quoted], timeout: 10), .completed)
        capture("Ready", app)
        let waiting = app.buttons["community-waiting-7103"]
        app.revealInContent(waiting)
        XCTAssertTrue(waiting.label.contains("Watch 3 more episodes"), waiting.label)
        XCTAssertTrue(app.buttons["community-watch-7103"].exists)
        capture("Watch-First", app)

        app.revealInContent(ready, upward: false); ready.tap()
        let like = app.buttons["community-like-201"]
        XCTAssertTrue(like.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertEqual(like.value as? String, "30 likes")
        app.revealInContent(like); like.tap()
        expect(like, "value == %@", "31 likes")
        app.buttons["community-reply-203"].tap()
        let field = app.descendants(matching: .any).matching(identifier: "community-reply-field").firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap(); field.typeText("I agree")
        // A slow simulator is still filling the field when typing returns.
        expect(field, "value == %@", "I agree")
        capture("Reply", app)
        app.buttons["community-reply-send"].tap()
        XCTAssertTrue(field.waitForExistence(timeout: 5)); expect(field, "value != %@", "I agree")
        // The reply stands under the comment it answers, which can be below the screen.
        app.revealInContent(app.staticTexts["I agree"])
        let save = app.buttons["community-save"]
        save.tap(); expect(save, "label == %@", "Remove from Saved")
        capture("Conversation", app)
        app.navigationBars["Conversation"].buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.scrollViews["community-feed"].waitForExistence(timeout: 10))
        app.segmentedControls["community-filter"].buttons["Saved"].tap()
        let kept = app.buttons["community-thread-7101"]
        XCTAssertTrue(kept.waitForExistence(timeout: 10))
        // The made-up site has three more replies by the time Saved looks.
        expect(kept, "label CONTAINS %@", "new")
        XCTAssertFalse(app.buttons["community-thread-7104"].exists)
        capture("Saved", app)
    }
    /// An episode still to watch stays hidden, and a search and a new conversation open.
    @MainActor func testHiddenConversationsSearchAndStarting() {
        let app = launch()
        let waiting = app.buttons["community-waiting-7105"]
        XCTAssertTrue(waiting.waitForExistence(timeout: 20), app.debugDescription)
        app.revealInContent(waiting); waiting.tap()
        let reveal = app.buttons["community-reveal-unwatched"]
        XCTAssertTrue(reveal.waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["community-like-201"].exists)
        reveal.tap()
        XCTAssertTrue(app.buttons["community-like-201"].waitForExistence(timeout: 15))
        app.navigationBars["Conversation"].buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.scrollViews["community-feed"].waitForExistence(timeout: 10))
        app.buttons["community-search"].tap()
        let field = app.textFields["community-search-field"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap(); field.typeText("best song")
        XCTAssertTrue(app.buttons["community-thread-7102"].waitForExistence(timeout: 10))
        let others = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: app.buttons["community-thread-7101"])
        XCTAssertEqual(XCTWaiter.wait(for: [others], timeout: 10), .completed)
        app.buttons["community-search-cancel"].tap()
        app.buttons["community-start"].tap()
        XCTAssertTrue(app.navigationBars["Start a conversation"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["community-start-post"].isEnabled)
        capture("Start", app)
        app.navigationBars.buttons["Cancel"].tap()
        XCTAssertTrue(app.scrollViews["community-feed"].waitForExistence(timeout: 10))
    }
    @MainActor private func launch() -> XCUIApplication {
        continueAfterFailure = false; XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["--ui-reset-content-preferences", "--ui-phase2-preview", "--ui-catalog-loading-preview", "--ui-redesign-preview", "--ui-community-preview"]
        app.launch()
        let open = app.buttons["home-community-open"]
        XCTAssertTrue(app.scrollViews["home-dashboard"].waitForExistence(timeout: 30), app.debugDescription)
        app.revealInContent(open); open.tap()
        XCTAssertTrue(app.scrollViews["community-feed"].waitForExistence(timeout: 15), app.debugDescription)
        app.segmentedControls["community-filter"].buttons["My Shows"].tap()
        return app
    }
    @MainActor private func expect(_ element: XCUIElement, _ format: String, _ value: String) {
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: format, value), object: element)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 10), .completed, element.debugDescription)
    }
    @MainActor private func capture(_ title: String, _ app: XCUIApplication) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "Community-\(UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone")-\(title)"
        shot.lifetime = .keepAlways; add(shot)
    }
}
