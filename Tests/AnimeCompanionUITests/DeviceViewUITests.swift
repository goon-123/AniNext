import XCTest
import UIKit

/// Settings can show the other device's pages, and My Library has its own choice.
final class DeviceViewUITests: XCTestCase {
    @MainActor
    func testEachDeviceCanShowTheOtherOnesPages() {
        let app = launch()
        let phone = XCUIApplication.isPhone
        choose(phone ? "iPad" : "iPhone", app)
        XCTAssertTrue(app.buttons["home-customize"].waitForExistence(timeout: 20) || app.buttons["library-controls"].waitForExistence(timeout: 5), app.debugDescription)
        checkPages(phoneView: !phone, app)
        choose(phone ? "iPhone" : "iPad", app)
        app.appTab("My Library").tap()
        XCTAssertEqual(element(app, "library-shelves").waitForExistence(timeout: 10), phone)
    }

    @MainActor
    func testMyLibraryChangesItsLayoutAlone() {
        let app = launch()
        let phone = XCUIApplication.isPhone
        app.appTab("My Library").tap()
        XCTAssertEqual(element(app, "library-shelves").waitForExistence(timeout: 15), phone)
        app.openLibraryControls(); settle(); capture("Library-Options")
        // First on the sheet, which stays open while the page changes behind it.
        let own = app.buttons[phone ? "library-look-shelves" : "library-look-wall"], other = app.buttons[phone ? "library-look-wall" : "library-look-shelves"]
        XCTAssertTrue(own.isSelected, app.debugDescription); other.tap()
        let picked = XCTNSPredicateExpectation(predicate: NSPredicate(format: "selected == true"), object: other)
        XCTAssertEqual(XCTWaiter.wait(for: [picked], timeout: 15), .completed, app.debugDescription)
        settle(); capture("Library-Options-Other-Layout")
        app.closeLibraryControls()
        let shelves = element(app, "library-shelves")
        let changed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == %@", NSNumber(value: !phone)), object: shelves)
        XCTAssertEqual(XCTWaiter.wait(for: [changed], timeout: 15), .completed, app.debugDescription)
        settle(); capture("Library-Look")
        // Explore still belongs to this device.
        app.appTab("Explore").tap()
        XCTAssertTrue(element(app, phone ? "explore-kind-tv" : "explore-season-winter").waitForExistence(timeout: 15), app.debugDescription)
    }

    /// The third layout: chosen in the options, with its own covers per row, lists, search and parts.
    @MainActor
    func testMyLibraryAsAGrid() {
        let app = launch(), phone = XCUIApplication.isPhone
        app.appTab("My Library").tap()
        XCTAssertEqual(element(app, "library-shelves").waitForExistence(timeout: 15), phone)
        app.openLibraryControls()
        let grid = app.buttons["library-look-grid"]
        XCTAssertTrue(grid.waitForExistence(timeout: 10), app.debugDescription); XCTAssertFalse(grid.isSelected); grid.tap()
        wait(grid, "selected == true", app)
        // Beside this preview's sidebar an iPad's page has room for three.
        let usual = app.buttons["library-grid-columns-\(phone ? 2 : 3)"], more = app.buttons["library-grid-columns-\(phone ? 3 : 4)"]
        XCTAssertTrue(usual.waitForExistence(timeout: 10), app.debugDescription); XCTAssertTrue(usual.isSelected)
        settle(); capture("Grid-Options")
        more.tap(); wait(more, "selected == true", app)
        settle(); capture("Grid-Options-More")
        usual.tap(); wait(usual, "selected == true", app)
        app.closeLibraryControls()
        XCTAssertTrue(element(app, "library-grid-header").waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertFalse(element(app, "library-shelves").exists)
        settle(); capture("Grid-First")
        // Another list, from the row under the title.
        let completed = app.buttons["library-status-COMPLETED"]
        for _ in 0..<4 where !completed.exists || !completed.isHittable { element(app, "library-grid-lists").swipeLeft() }
        XCTAssertTrue(completed.waitForExistence(timeout: 10), app.debugDescription); completed.tap()
        wait(completed, "selected == true", app)
        settle(); capture("Grid-Completed")
        // Search, and back.
        app.buttons["library-search-open"].tap()
        let field = app.textFields["library-search"]
        XCTAssertTrue(field.waitForExistence(timeout: 10), app.debugDescription); field.typeText("zzzz")
        XCTAssertTrue(app.staticTexts["No matching anime"].waitForExistence(timeout: 10), app.debugDescription)
        capture("Grid-Search")
        app.buttons["library-search-cancel"].tap()
        XCTAssertTrue(app.buttons["library-search-open"].waitForExistence(timeout: 10), app.debugDescription)
        // The title changes the part.
        for part in ["written", "saved", "anime"] {
            app.buttons["library-section"].firstMatch.tap()
            let choice = app.buttons["library-section-" + part].firstMatch
            XCTAssertTrue(choice.waitForExistence(timeout: 10), app.debugDescription); choice.tap()
            wait(choice, "exists == false", app)
            settle(); capture("Grid-" + part)
        }
        // Back to this device's own layout.
        app.openLibraryControls(); app.buttons[phone ? "library-look-shelves" : "library-look-wall"].tap(); app.closeLibraryControls()
        // Local is empty here, so iPhone has no shelves to look for, only the words over them.
        XCTAssertEqual(app.segmentedControls["library-section"].waitForExistence(timeout: 10), phone, app.debugDescription)
        XCTAssertFalse(element(app, "library-grid-header").exists)
    }

    /// There is no All page and no list with everything in it, in any layout. A search still looks through every list.
    @MainActor func testTheLibraryHasNoAllOnShelves() { noAll("shelves") }
    @MainActor func testTheLibraryHasNoAllOnTheWall() { noAll("wall") }
    @MainActor func testTheLibraryHasNoAllInTheGrid() { noAll("grid") }
    @MainActor private func noAll(_ look: String) {
        // All and its lists were the choices of someone who comes from an earlier build.
        let app = launch(["-library.look.v1", look, "-display.ipad.layout.v2", "fullWidth", "-library.mediaSection", "all",
                          "-library.anime.defaultStatus", "all", "-library.reading.defaultStatus", "all"])
        app.appTab("My Library").tap()
        XCTAssertTrue(app.buttons["library-entry-203"].firstMatch.waitForExistence(timeout: 20), "It opens on Anime\n" + app.debugDescription)
        settle(); capture("NoAll-\(look)")
        if look == "shelves" {
            XCTAssertEqual(app.segmentedControls["library-section"].buttons.count, 3, app.debugDescription)
            XCTAssertTrue(app.segmentedControls["library-section"].buttons["Anime"].isSelected)
        } else {
            XCTAssertTrue(app.buttons["library-status-CURRENT"].isSelected, app.debugDescription)
            app.buttons["library-section"].firstMatch.tap()
            let written = app.buttons["library-section-written"].firstMatch
            XCTAssertTrue(written.waitForExistence(timeout: 10), app.debugDescription)
            XCTAssertFalse(app.buttons["library-section-all"].exists)
            capture("NoAll-\(look)-Sections")
            app.buttons["library-section-anime"].firstMatch.tap(); wait(written, "exists == false", app)
        }
        XCTAssertFalse(app.buttons["library-status-all"].exists)
        // Finished, while the list being watched is the one that is open.
        if look != "shelves" { app.buttons["library-search-open"].firstMatch.tap() }
        let field = app.textFields["library-search"]
        XCTAssertTrue(field.waitForExistence(timeout: 10), app.debugDescription); field.tap(); field.typeText("zzzz")
        XCTAssertTrue(app.staticTexts["No matching anime"].waitForExistence(timeout: 10), app.debugDescription)
        app.buttons["Clear library search"].firstMatch.tap(); field.tap(); field.typeText(Self.finished)
        let found = app.buttons["library-entry-212"].firstMatch
        XCTAssertTrue(found.waitForExistence(timeout: 10), app.debugDescription)
        settle(); capture("NoAll-\(look)-Search")
        app.buttons["library-search-cancel"].tap()
        XCTAssertTrue(app.buttons["library-entry-203"].firstMatch.waitForExistence(timeout: 10), app.debugDescription)
    }
    /// A finished anime of the preview, number 212.
    private static let finished = "iron"

    /// First below the picture, where the iPhone's page used to leave it out.
    @MainActor func testTheSeasonCountdownShowsRightUnderThePicture() {
        let app = launch(["--ui-countdown-first"])
        app.appTab("Explore").tap()
        let countdown = app.buttons["explore-row-widget.seasonCountdown"].firstMatch
        XCTAssertTrue(countdown.waitForExistence(timeout: 25), app.debugDescription)
        for _ in 0..<3 where !countdown.isHittable { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(countdown.isHittable, app.debugDescription)
        settle(); capture("Explore-Countdown")
        countdown.tap()
        wait(countdown, "hittable == false", app)
        settle(); capture("Explore-Countdown-Opened")
    }

    /// Local has the person's own categories and what is in none, in every layout. A search still finds everything.
    @MainActor func testLocalHasOnlyTheOwnListsOnShelves() { localLists("shelves") }
    @MainActor func testLocalHasOnlyTheOwnListsOnTheWall() { localLists("wall") }
    @MainActor func testLocalHasOnlyTheOwnListsInTheGrid() { localLists("grid") }
    @MainActor private func localLists(_ look: String) {
        let app = launch(["--ui-webtoon-preview", "--ui-tracking-preview", "-library.look.v1", look, "-display.ipad.layout.v2", "fullWidth"] + SavedSeriesView.everySeries)
        app.appTab("My Library").tap()
        if look == "shelves" {
            let local = app.segmentedControls["library-section"].buttons["Local"]
            XCTAssertTrue(local.waitForExistence(timeout: 15), app.debugDescription); local.tap()
        } else {
            let section = app.buttons["library-section"].firstMatch
            XCTAssertTrue(section.waitForExistence(timeout: 15), app.debugDescription); section.tap()
            let local = app.buttons["library-section-saved"].firstMatch
            XCTAssertTrue(local.waitForExistence(timeout: 10), app.debugDescription); local.tap()
        }
        XCTAssertTrue(app.buttons["manga-saved-title-0"].firstMatch.waitForExistence(timeout: 20), app.debugDescription)
        let loose = app.buttons["saved-category-none"].firstMatch
        XCTAssertTrue(loose.waitForExistence(timeout: 10), app.debugDescription)
        settle(); capture("Local-\(look)")
        for gone in ["saved-category-all", "saved-progress-reading", "saved-progress-unread", "saved-progress-finished"] {
            XCTAssertFalse(app.buttons[gone].exists, gone)
        }
        // In the second category; the first is open.
        if look != "shelves" { app.buttons["library-search-open"].firstMatch.tap() }
        let field = app.textFields["saved-series-search"]
        XCTAssertTrue(field.waitForExistence(timeout: 10), app.debugDescription); field.tap(); field.typeText("sunday")
        let found = app.buttons["manga-saved-title-0"].firstMatch
        wait(found, "label CONTAINS 'Sunday Boxer'", app)
        settle(); capture("Local-\(look)-Search")
        app.buttons["library-search-cancel"].tap()
        wait(found, "exists == true AND NOT (label CONTAINS 'Sunday Boxer')", app)
        // The list's page on the shelves, its place in the row otherwise.
        if look == "shelves" { app.revealInContent(loose) }
        loose.tap()
        if look == "shelves" { XCTAssertTrue(app.navigationBars["Uncategorized"].waitForExistence(timeout: 15), app.debugDescription) }
        else { wait(loose, "selected == true", app) }
        settle(); capture("Local-\(look)-Uncategorized")
    }

    /// Holding a cover shows its menu every time and never opens the series.
    @MainActor func testHoldingCoversInTheGrid() { holdCovers("grid") }
    @MainActor func testHoldingCoversInTheWall() { holdCovers("wall") }
    @MainActor private func holdCovers(_ look: String) {
        let app = launch(["--ui-webtoon-preview", "--ui-tracking-preview", "-library.look.v1", look, "-display.ipad.layout.v2", "fullWidth"])
        app.appTab("My Library").tap()
        let section = app.buttons["library-section"].firstMatch
        XCTAssertTrue(section.waitForExistence(timeout: 15), app.debugDescription); section.tap()
        let local = app.buttons["library-section-saved"].firstMatch
        XCTAssertTrue(local.waitForExistence(timeout: 10), app.debugDescription); local.tap()
        XCTAssertTrue(app.buttons["manga-saved-title-0"].waitForExistence(timeout: 20), app.debugDescription)
        var results: [String] = []
        for (round, index) in [0, 1, 2, 0, 1].enumerated() {
            let cover = app.buttons["manga-saved-title-\(index)"]
            XCTAssertTrue(cover.waitForExistence(timeout: 15), app.debugDescription)
            settle(); cover.press(forDuration: 1.5)
            let menu = app.buttons["Select series"].waitForExistence(timeout: 8)
            results.append(menu ? "menu" : cover.exists ? "nothing" : "opened")
            capture("Hold-\(look)-\(round + 1)")
            if menu {
                app.coordinate(withNormalizedOffset: CGVector(dx: 0.96, dy: 0.97)).tap()
                XCTAssertTrue(app.buttons["Select series"].waitForNonExistence(timeout: 10), app.debugDescription)
            } else if !cover.exists { app.leavePages(until: section) }
        }
        print("HOLDS \(look): \(results.joined(separator: ", "))")
        XCTAssertEqual(results, Array(repeating: "menu", count: results.count))
    }

    /// Local as a grid: the last chapter on top, the switches, a cover's menu and selecting.
    @MainActor
    func testLocalAsAGrid() {
        let app = launch(["--ui-webtoon-preview", "--ui-tracking-preview", "-library.look.v1", "grid", "-display.ipad.layout.v2", "fullWidth"])
        app.appTab("My Library").tap()
        XCTAssertTrue(element(app, "library-grid-header").waitForExistence(timeout: 15), app.debugDescription)
        app.buttons["library-section"].firstMatch.tap()
        let local = app.buttons["library-section-saved"].firstMatch
        XCTAssertTrue(local.waitForExistence(timeout: 10), app.debugDescription); local.tap()
        let first = app.buttons["manga-saved-title-0"], select = app.buttons["saved-series-select"]
        XCTAssertTrue(first.waitForExistence(timeout: 20), app.debugDescription)
        settle(); capture("Grid-Local")
        app.openLibraryControls()
        let titles = app.switches["library-grid-titles"]
        for _ in 0..<5 where !titles.exists || !titles.isHittable { app.scrollViews["library-controls-page"].swipeUp() }
        XCTAssertTrue(titles.waitForExistence(timeout: 10), app.debugDescription)
        settle(); capture("Grid-Local-Options")
        // The row's name isn't part of the switch itself.
        titles.coordinate(withNormalizedOffset: CGVector(dx: 0.94, dy: 0.5)).tap()
        wait(titles, "value == '0'", app)
        app.closeLibraryControls(); settle(); capture("Grid-Local-No-Titles")
        first.press(forDuration: 1.5)
        let choose = app.buttons["Select series"]
        XCTAssertTrue(choose.waitForExistence(timeout: 10), app.debugDescription); capture("Grid-Local-Menu"); choose.tap()
        wait(select, "label == 'Done'", app)
        settle(); capture("Grid-Local-Selecting")
        select.tap(); wait(select, "label == 'Select'", app)
        // What is in no category has a list of its own.
        app.buttons["saved-category-none"].firstMatch.tap()
        wait(app.buttons["saved-category-none"].firstMatch, "selected == true", app)
        settle(); capture("Grid-Local-Uncategorized")
    }

    /// Manga & Novels starts with Tiles on both devices, and has Spotlight as its other style.
    @MainActor
    func testMangaPageChangesItsStyleAlone() {
        let app = launch(), phone = XCUIApplication.isPhone
        app.appTab("Explore").tap(); openManga(app)
        let formats = app.staticTexts["What will you read?"], picture = element(app, "reading-spotlight")
        XCTAssertTrue(formats.waitForExistence(timeout: 20), app.debugDescription)
        settle(); capture("Manga-Tiles")
        app.revealInContent(app.buttons["explore-list-rising"]); capture("Manga-Tiles-Lists")
        style("Spotlight", app)
        XCTAssertTrue(picture.waitForExistence(timeout: 20), app.debugDescription)
        settle(); capture("Manga-Spotlight")
        // My Library still belongs to this device.
        app.appTab("My Library").tap()
        XCTAssertEqual(element(app, "library-shelves").waitForExistence(timeout: 10), phone)
        app.appTab("Explore").tap()
        style("Tiles", app)
        XCTAssertTrue(formats.waitForExistence(timeout: 20), app.debugDescription)
        XCTAssertFalse(picture.exists)
    }

    /// On iPad, Spotlight has the sources as icons, and feeds inside For you.
    @MainActor
    func testIPadsMangaPageHasSourcesAndFeedsLikeIPhone() throws {
        guard !XCUIApplication.isPhone else { throw XCTSkip("iPhone's page has its own test") }
        let app = launch()
        app.appTab("Explore").tap(); openManga(app); style("Spotlight", app)
        XCTAssertTrue(element(app, "reading-spotlight").waitForExistence(timeout: 20), app.debugDescription)
        capture("iPad-Manga-Picture")
        let new = app.buttons["explore-new-feed"]
        app.revealInContent(new); capture("iPad-Manga-For-You")
        let sources = app.buttons["explore-reading-sources"]
        app.revealInContent(sources); capture("iPad-Manga-Sources")
        XCTAssertTrue(app.buttons["explore-reading-search"].exists && app.buttons["explore-open-saved-library"].exists, app.debugDescription)
        app.revealInContent(new); new.tap()
        XCTAssertTrue(app.buttons["discovery-feed-save"].waitForExistence(timeout: 15), app.debugDescription)
    }

    // MARK: Helpers

    @MainActor private func wait(_ element: XCUIElement, _ format: String, _ app: XCUIApplication) {
        let reached = XCTNSPredicateExpectation(predicate: NSPredicate(format: format), object: element)
        XCTAssertEqual(XCTWaiter.wait(for: [reached], timeout: 15), .completed, app.debugDescription)
    }
    @MainActor private func checkPages(phoneView: Bool, _ app: XCUIApplication) {
        let name = phoneView ? "iPhone-View" : "iPad-View"
        app.appTab("Home").tap(); settle(); capture(name + "-Home")
        app.appTab("Explore").tap(); settle(); capture(name + "-Anime")
        openManga(app)
        XCTAssertTrue(app.staticTexts["What will you read?"].waitForExistence(timeout: 10), app.debugDescription)
        settle(); capture(name + "-Manga")
        app.appTab("My Library").tap()
        XCTAssertEqual(element(app, "library-shelves").waitForExistence(timeout: 10), phoneView, app.debugDescription)
        settle(); capture(name + "-Library")
    }
    @MainActor private func style(_ name: String, _ app: XCUIApplication) {
        app.chooseExploreOption("explore-page-style", name)
    }
    @MainActor private func openManga(_ app: XCUIApplication) {
        let written = app.buttons["explore-media-written"]
        XCTAssertTrue(written.waitForExistence(timeout: 20), app.debugDescription); written.tap()
    }
    @MainActor private func choose(_ view: String, _ app: XCUIApplication) {
        app.appTab("My Library").tap()
        app.openLibrarySettings()
        app.revealSettingsDestination("settings-ipad-layout")
        let row = app.buttons["settings-ipad-layout"]
        app.revealInContent(row); XCTAssertTrue(row.waitForExistence(timeout: 10)); row.tap()
        let choice = element(app, "settings-device-view").buttons[view]
        XCTAssertTrue(choice.waitForExistence(timeout: 10), app.debugDescription); choice.tap()
        capture("Settings-" + view)
        app.closeSettings()
        let closed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: app.navigationBars["Settings"])
        XCTAssertEqual(XCTWaiter.wait(for: [closed], timeout: 10), .completed)
    }
    @MainActor private func launch(_ extra: [String] = []) -> XCUIApplication {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["--ui-reset-content-preferences", "--ui-phase2-preview", "--ui-customization-preview", "--ui-unified-preview", "--ui-classic-explore",
                               "--ui-redesign-preview", "--ui-tour-preview", "--ui-redesign-dark"] + extra
        app.launch()
        XCTAssertTrue(app.buttons["home-customize"].waitForExistence(timeout: 30), app.debugDescription)
        return app
    }
    @MainActor private func settle() { _ = XCTWaiter.wait(for: [XCTestExpectation(description: "Settle")], timeout: 1.5) }
    @MainActor private func element(_ app: XCUIApplication, _ id: String) -> XCUIElement { app.descendants(matching: .any).matching(identifier: id).firstMatch }
    @MainActor private func capture(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name; attachment.lifetime = .keepAlways; add(attachment)
    }
}
