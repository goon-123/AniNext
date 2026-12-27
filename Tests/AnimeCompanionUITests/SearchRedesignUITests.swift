import XCTest

/// Search looks the same on iPhone and iPad: a field, one row of parts, and the
/// place it searches in the title.
final class SearchRedesignUITests: XCTestCase {
    @MainActor func testMangaSearchFiltersInPlaceAndRemembersWhatWasSearched() {
        continueAfterFailure = false; XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["--ui-reset-content-preferences", "--ui-phase2-preview", "--ui-customization-preview", "--ui-unified-preview"]
        app.launch()
        XCTAssertTrue(app.waitForExplore(timeout: 20))
        app.openMangaExplore(); app.openExploreSearch()
        let field = app.storySearchField
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap(); field.typeText("harbor\n")
        let novel = app.buttons["explore-story-mangabaka:74"], manga = app.buttons["explore-story-mangabaka:73"]
        XCTAssertTrue(novel.waitForExistence(timeout: 15), app.debugDescription); XCTAssertTrue(manga.exists)
        XCTAssertFalse(app.buttons["explore-story-anilist:1"].exists, "Manga & novels never shows anime")
        capture("Search-Manga-All")
        app.chooseSearchPart("Novels")
        XCTAssertTrue(manga.waitForNonExistence(timeout: 10)); XCTAssertTrue(novel.waitForExistence(timeout: 15))
        app.chooseSearchPart("Manga")
        XCTAssertTrue(manga.waitForExistence(timeout: 15)); XCTAssertTrue(novel.waitForNonExistence(timeout: 10))

        let filters = app.buttons["story-search-filters"]
        XCTAssertEqual(filters.value as? String, "None"); filters.tap()
        let status = app.buttons["Status, Any status"].firstMatch
        let row = status.waitForExistence(timeout: 10) ? status : app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Status'")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5), app.debugDescription); row.tap()
        app.tapMenuItem("Releasing")
        capture("Search-Manga-Filters")
        app.buttons["discovery-filters-apply"].tap()
        let chip = app.buttons["story-filter-active-status"]
        XCTAssertTrue(chip.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertEqual(filters.value as? String, "1 picked")
        capture("Search-Manga-Filtered")
        chip.tap(); XCTAssertTrue(chip.waitForNonExistence(timeout: 10))

        app.buttons["Clear search"].tap()
        let recent = app.buttons["search-recent-harbor"]
        XCTAssertTrue(recent.waitForExistence(timeout: 10), app.debugDescription)
        capture("Search-Recent")
        recent.tap()
        XCTAssertEqual(field.value as? String, "harbor"); XCTAssertTrue(manga.waitForExistence(timeout: 15))

        app.chooseSearchPlace("catalogs")
        XCTAssertTrue(app.searchPart("Anime").waitForExistence(timeout: 10))
        capture("Search-Everything")
        app.chooseSearchPlace("anime")
        let anime = app.textFields["discovery-search"]
        XCTAssertTrue(anime.waitForExistence(timeout: 15)); XCTAssertEqual(anime.value as? String, "harbor", "The words come along")
        capture("Search-Anime")
    }
    @MainActor private func capture(_ name: String) {
        let image = XCTAttachment(screenshot: XCUIScreen.main.screenshot()); image.name = name; image.lifetime = .keepAlways; add(image)
    }
}
