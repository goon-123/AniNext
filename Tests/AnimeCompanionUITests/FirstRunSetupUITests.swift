import XCTest

/// The setup guide on a new install: one question on each page.
final class FirstRunSetupUITests: XCTestCase {
    @MainActor
    func testEveryQuestionForWatchingAndReading() {
        let app = launch()
        capture("Welcome", app)
        app.buttons["setup-start"].tap()
        title("What are you here for?", app)
        let anime = app.buttons["setup-want-anime"], reading = app.buttons["setup-want-reading"], next = app.buttons["setup-continue"]
        XCTAssertTrue(anime.isSelected); XCTAssertTrue(reading.isSelected)
        anime.tap(); reading.tap()
        XCTAssertFalse(next.isEnabled, "Something has to be picked")
        anime.tap(); reading.tap()
        let downloads = app.switches["setup-downloads-tab"]
        app.revealInContent(downloads); XCTAssertEqual(downloads.value as? String, "0")
        app.flip(downloads, to: "1"); capture("Interests", app); next.tap()

        title("Bring your lists", app)
        // The preview is signed in, so both say so instead of offering to connect.
        for name in ["AniList", "MangaBaka"] {
            XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", name)).firstMatch.exists, name + "\n" + app.debugDescription)
        }
        capture("Accounts", app); next.tap()

        title("Show adult content?", app)
        XCTAssertTrue(app.buttons["setup-adult-hide"].isSelected, "Off unless someone turns it on")
        capture("Adult", app); next.tap()

        title("Where do videos come from?", app)
        XCTAssertTrue(app.buttons["setup-aiostreams"].exists)
        app.buttons["setup-route-seanime"].tap()
        XCTAssertTrue(app.buttons["setup-seanime"].waitForExistence(timeout: 5)); XCTAssertTrue(app.buttons["setup-torbox"].exists)
        let player = app.segmentedControls["setup-player"]
        app.revealInContent(player); player.buttons["Infuse"].tap()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Infuse isn'")).firstMatch.waitForExistence(timeout: 5), app.debugDescription)
        capture("Videos", app); next.tap()

        title("Add a place to read", app)
        let all = app.buttons["setup-keiyoushi"]
        app.revealInContent(all); capture("Reading", app); all.tap()
        XCTAssertTrue(app.navigationBars["Manga extensions"].waitForExistence(timeout: 10), app.debugDescription)
        app.leaveSettingsPage()
        XCTAssertTrue(next.waitForExistence(timeout: 10)); next.tap()

        title("Make it yours", app)
        let ocean = app.buttons["look-accent-ocean"]
        app.revealInContent(ocean); ocean.tap(); XCTAssertTrue(ocean.isSelected)
        XCTAssertEqual(next.label, "Finish"); capture("Look", app); next.tap()

        title("You’re ready", app)
        for id in ["accounts", "watching", "reading"] { XCTAssertTrue(element("setup-summary-" + id, app).exists, id) }
        capture("Ready", app)
        app.buttons["setup-start-exploring"].tap()
        XCTAssertTrue(app.tabBars.firstMatch.waitForExistence(timeout: 15)
            || app.descendants(matching: .any).matching(identifier: "companion-sidebar").firstMatch.exists)
        XCTAssertTrue(app.appTab("Downloads").waitForExistence(timeout: 10), "The tab picked on the first page")
        capture("Downloads-Tab", app)
    }

    @MainActor
    func testOnlyReadingSkipsVideosAndTheAdultChoiceSurvivesGoingBack() {
        let app = launch()
        app.buttons["setup-start"].tap()
        title("What are you here for?", app)
        app.buttons["setup-want-anime"].tap()
        XCTAssertTrue(app.switches["setup-downloads-tab"].waitForNonExistence(timeout: 5), "Downloads are for episodes")
        app.buttons["setup-continue"].tap()
        title("Bring your lists", app)
        XCTAssertFalse(app.buttons["setup-anilist-connect"].exists); XCTAssertTrue(app.buttons["setup-mangabaka-connect"].exists)
        app.buttons["setup-skip"].tap()
        title("Show adult content?", app)
        let hide = app.buttons["setup-adult-hide"], show = app.buttons["setup-adult-show"]
        XCTAssertTrue(hide.isSelected, "Off unless someone turns it on")
        show.tap(); XCTAssertTrue(show.isSelected); XCTAssertFalse(hide.isSelected)
        app.buttons["setup-continue"].tap(); title("Add a place to read", app)
        app.buttons["setup-back"].tap(); title("Show adult content?", app)
        XCTAssertTrue(show.isSelected); hide.tap(); XCTAssertTrue(hide.isSelected)
        app.buttons["setup-continue"].tap(); title("Add a place to read", app)
        app.buttons["setup-skip"].tap(); title("Make it yours", app)
        app.buttons["setup-continue"].tap()
        title("You’re ready", app)
        XCTAssertFalse(element("setup-summary-watching", app).exists)
        XCTAssertTrue(element("setup-summary-reading", app).exists)
    }

    @MainActor
    func testLookingAroundFirstAndComingBackFromAnotherDevice() {
        let app = launch()
        app.buttons["setup-restore"].tap()
        title("Welcome back", app)
        for way in ["iCloud", "gitHub", "file"] { XCTAssertTrue(app.buttons["setup-restore-" + way].exists, way) }
        app.buttons["setup-restore-gitHub"].tap(); capture("Restore", app)
        let go = app.buttons["setup-restore-continue"]
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == true"), object: go)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 20), .completed, app.debugDescription)
        go.tap()
        XCTAssertTrue(app.navigationBars["Sync with GitHub"].waitForExistence(timeout: 10), app.debugDescription)
        app.navigationBars["Sync with GitHub"].buttons["Cancel"].tap()
        title("Welcome back", app)
        app.buttons["setup-back"].tap()
        XCTAssertTrue(app.buttons["setup-later"].waitForExistence(timeout: 10)); app.buttons["setup-later"].tap()
        title("You’re ready", app)
        app.buttons["setup-again"].tap()
        XCTAssertTrue(app.buttons["setup-start"].waitForExistence(timeout: 10)); app.buttons["setup-later"].tap()
        title("You’re ready", app)
        app.buttons["setup-start-exploring"].tap()
        XCTAssertFalse(app.buttons["setup-start-exploring"].waitForExistence(timeout: 2))
    }

    // MARK: Helpers

    @MainActor private func launch() -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--ui-onboarding-preview", "--ui-phase2-preview", "--ui-redesign-preview"]
        app.launch()
        XCTAssertTrue(app.buttons["setup-start"].waitForExistence(timeout: 25), app.debugDescription)
        return app
    }
    @MainActor private func title(_ text: String, _ app: XCUIApplication) {
        XCTAssertTrue(app.staticTexts[text].waitForExistence(timeout: 10), "No page “\(text)”\n" + app.debugDescription)
    }
    @MainActor private func element(_ id: String, _ app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }
    @MainActor private func capture(_ name: String, _ app: XCUIApplication) {
        let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = "Guide-" + name; shot.lifetime = .keepAlways; add(shot)
    }
}
