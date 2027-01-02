import XCTest
import UIKit

/// Finding settings by search, choosing title placement from sample cards, and
/// linking a source's title to MangaBaka. Owned fixtures only:
/// `--ui-details-preview` names one title "A Map of Tomorrow (RAW)", with other
/// titles in its description and 14 genres; the preview catalog knows it only
/// by its clean name.
final class SettingsAndLinkingUITests: XCTestCase {
    @MainActor
    func testSettingsSearchOpensTitlePlacementAndTheChoiceIsKept() {
        let app = launch()
        openSettings(app)
        let field = app.searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10), "Search must be there without scrolling\n" + app.debugDescription)
        capture("Settings", app)
        for word in ["grid", "card", "title", "cover"] {
            field.tap()
            if let old = field.value as? String, !old.isEmpty, old != field.placeholderValue {
                field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: old.count))
            }
            field.typeText(word)
            XCTAssertTrue(app.buttons["settings-result-cardTitles"].waitForExistence(timeout: 5), "“\(word)” must find it\n" + app.debugDescription)
        }
        capture("Settings-Search", app)
        app.buttons["settings-result-cardTitles"].tap()
        let below = app.buttons["card-title-classic"], on = app.buttons["card-title-overlay"]
        XCTAssertTrue(below.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(app.navigationBars["Look"].exists)
        XCTAssertEqual(below.label, "Below Cover"); XCTAssertEqual(on.label, "On Cover")
        capture("Title-Placement", app)
        on.tap(); selected(on)
        capture("Title-Placement-On", app)
        XCTAssertFalse(below.isSelected)
        app.leaveSettingsPage()
        // Search is still open on its results, as it was left.
        app.closeSettings()

        app.terminate(); app.launch()
        XCTAssertTrue(app.appTab("My Library").waitForExistence(timeout: 25))
        openSettings(app)
        let appearance = app.buttons["settings-personalization"]
        XCTAssertTrue(appearance.waitForExistence(timeout: 10)); appearance.tap()
        XCTAssertTrue(app.navigationBars["Look"].waitForExistence(timeout: 10))
        app.revealInContent(on); selected(on)
        below.tap(); selected(below)
    }

    /// `--ui-app-update` finds version 99.0.0 in the downloads.
    @MainActor
    func testANewVersionIsAnnouncedOnHomeUntilItIsIgnored() {
        let app = launch(["--ui-app-update"])
        app.appTab("Home").tap()
        let ignore = app.buttons["home-app-update-ignore"]
        XCTAssertTrue(ignore.waitForExistence(timeout: 30), app.debugDescription)
        XCTAssertTrue(app.descendants(matching: .any).matching(identifier: "home-app-update-title").firstMatch.label.contains("AniNext 99.0.0 is out"))
        XCTAssertTrue(app.buttons["home-app-update-download"].exists); XCTAssertTrue(app.buttons["home-app-update-notes"].exists)
        app.revealInContent(ignore); capture("New-Version-On-Home", app); ignore.tap()
        XCTAssertTrue(ignore.waitForNonExistence(timeout: 15), "An ignored version stays away")
        openSettings(app)
        app.revealSettingsDestination("settings-about")
        let discord = app.descendants(matching: .any).matching(identifier: "settings-discord").firstMatch
        XCTAssertTrue(discord.waitForExistence(timeout: 15), app.debugDescription)
        capture("Settings-Discord", app)
        app.buttons["settings-about"].tap()
        XCTAssertTrue(app.buttons["settings-update-check"].waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertTrue(app.descendants(matching: .any).matching(identifier: "settings-update-download").firstMatch.exists, "It can still be downloaded")
        capture("About-Updates", app)
    }

    @MainActor
    func testTheFirstPageChangesTheLookAndOpensTheSetupGuide() {
        let app = launch()
        openSettings(app)
        XCTAssertTrue(app.buttons["settings-accounts"].waitForExistence(timeout: 10), app.debugDescription)
        // iPad has the whole Look page beside the list.
        let accent = app.buttons[(XCUIApplication.isPhone ? "look-accent-" : "theme-accent-") + "ocean"]
        XCTAssertTrue(accent.waitForExistence(timeout: 10), app.debugDescription); accent.tap(); selected(accent)
        capture("Settings-First-Page", app)
        XCTAssertTrue(app.buttons["settings-accounts"].isHittable, "A choice on the first page must not open another one")
        let hide = app.buttons["settings-setup-left-hide"]
        XCTAssertTrue(hide.waitForExistence(timeout: 10), app.debugDescription)
        for _ in 0..<4 where hide.exists { hide.tap() }
        XCTAssertFalse(hide.exists, "What someone put away must not come back")
        let guide = app.buttons["settings-setup-guide"]
        app.revealInContent(guide); guide.tap()
        XCTAssertTrue(app.buttons["setup-start"].waitForExistence(timeout: 10), app.debugDescription)
        capture("Guide-From-Settings", app)
        app.buttons["setup-close"].tap()
        XCTAssertTrue(guide.waitForExistence(timeout: 10))
        app.closeSettings()
    }

    @MainActor
    func testReaderSettingIsFoundByAnotherWordAndSaved() {
        let app = launch()
        openSettings(app)
        let field = app.searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10)); field.tap(); field.typeText("vibration")
        let result = app.buttons["settings-result-readerHold"]
        XCTAssertTrue(result.waitForExistence(timeout: 5), app.debugDescription); result.tap()
        XCTAssertTrue(app.navigationBars["Reader"].waitForExistence(timeout: 10), app.debugDescription)
        let hold = app.switches["webtoon-hold-to-scroll"]
        XCTAssertTrue(hold.waitForExistence(timeout: 10)); XCTAssertTrue(hold.isHittable, "Search must scroll to the setting")
        capture("Reader-Settings", app)
        flip(hold)
        value(hold, "0")
        app.leaveSettingsPage()
        XCTAssertTrue(result.waitForExistence(timeout: 10), "Back returns to the results"); result.tap()
        XCTAssertTrue(hold.waitForExistence(timeout: 10)); value(hold, "0")
        flip(hold); value(hold, "1")
    }

    @MainActor
    func testGenresStayCompactAndARawTitleLinksToItsMangaBakaEntry() {
        let app = launch()
        app.openMangaCollection("sources")
        let source = app.mangaSource("preview-en")
        XCTAssertTrue(source.waitForExistence(timeout: 20), app.debugDescription); source.tap()
        let card = app.buttons["manga-title-3"]
        XCTAssertTrue(card.waitForExistence(timeout: 20), app.debugDescription); app.revealInContent(card); card.tap()
        XCTAssertTrue(app.buttons["manga-read"].waitForExistence(timeout: 20), app.debugDescription)

        let genres = app.descendants(matching: .any)["manga-genres"].firstMatch, more = app.buttons["manga-genres-more"]
        XCTAssertTrue(genres.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertLessThanOrEqual(genres.frame.maxX, app.frame.maxX + 1, "Genres must not run off the screen")
        capture("Header", app)
        let compact = genres.frame.height
        XCTAssertTrue(more.waitForExistence(timeout: 5)); more.tap()
        XCTAssertTrue(app.staticTexts["Award Winning"].waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertGreaterThan(genres.frame.height, compact)
        capture("Header-All-Genres", app)
        more.tap()
        let names = app.buttons["manga-alternative-titles"]
        XCTAssertTrue(names.exists); XCTAssertTrue(names.label.contains("Ashita no Chizu"), names.label)

        app.buttons["manga-link-to-library"].tap()
        let field = app.textFields["manga-link-search-title"]
        XCTAssertTrue(field.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertEqual(field.value as? String, "A Map of Tomorrow", "The release note is left out of the search")
        XCTAssertTrue(app.buttons["manga-link-search-option-original"].exists, "The original title stays an option")
        XCTAssertTrue(app.buttons["manga-link-search-option-extracted"].firstMatch.exists, app.debugDescription)
        let entry = app.buttons["manga-link-catalog-77"], other = app.buttons["manga-link-catalog-75"]
        XCTAssertTrue(entry.waitForExistence(timeout: 20), app.debugDescription)
        XCTAssertTrue(entry.label.contains("Same author"), entry.label)
        if other.exists { XCTAssertLessThan(entry.frame.minY, other.frame.minY, "The best match comes first") }
        capture("Link-Matches", app)
        entry.tap()
        let confirm = app.buttons["manga-link-confirm"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 10), "Linking is confirmed on a comparison\n" + app.debugDescription)
        capture("Link-Compare", app)
        confirm.tap()
        let state = app.buttons["series-manage"]
        XCTAssertTrue(state.waitForExistence(timeout: 25) || app.navigationBars.firstMatch.exists)
        if !state.exists { app.confirmSave() }
        XCTAssertTrue(state.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertTrue(state.label.contains("Linked"), state.label)
        capture("Linked", app)
    }

    // MARK: Helpers

    @MainActor private func selected(_ element: XCUIElement) {
        let done = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isSelected == true"), object: element)
        XCTAssertEqual(XCTWaiter.wait(for: [done], timeout: 5), .completed, element.debugDescription)
    }
    /// Taps the switch itself: on iPad a tap on the row's edge can be missed.
    @MainActor private func flip(_ row: XCUIElement) {
        (row.descendants(matching: .switch).allElementsBoundByIndex.last ?? row).tap()
    }
    @MainActor private func value(_ element: XCUIElement, _ expected: String) {
        let done = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", expected), object: element)
        XCTAssertEqual(XCTWaiter.wait(for: [done], timeout: 10), .completed, element.debugDescription)
    }
    /// With the real engine and the Internet Archive where the Mac has one; without, the page says so.
    @MainActor func testTheCloudstreamTrialOpensASource() {
        let app = launch()
        openSettings(app)
        app.revealSettingsDestination("settings-cloudstream")
        let row = app.buttons["settings-cloudstream"]
        XCTAssertTrue(row.waitForExistence(timeout: 10), app.debugDescription); app.revealInContent(row); row.tap()
        let first = app.buttons["cloudstream-extension-InternetArchiveProvider"]
        guard first.waitForExistence(timeout: 30) else { capture("Cloudstream-No-List", app); return }
        capture("Cloudstream-Trial", app)
        guard first.isEnabled else { XCTAssertFalse(app.buttons["cloudstream-start"].exists); return }
        first.tap()
        XCTAssertTrue(app.scrollViews["cloudstream-browse"].waitForExistence(timeout: 180), app.debugDescription)
        let title = app.buttons["cloudstream-title"].firstMatch
        let found = title.waitForExistence(timeout: 120); capture("Cloudstream-Source", app)
        guard found else { return }
        title.tap()
        let find = app.buttons["cloudstream-find"], episode = app.buttons["cloudstream-episode"].firstMatch
        for _ in 0..<60 where !find.exists && !episode.exists { sleep(1) }
        capture("Cloudstream-Title", app)
        guard find.exists || episode.exists else { return }
        (find.exists ? find : episode).tap()
        _ = app.buttons["cloudstream-link"].firstMatch.waitForExistence(timeout: 90); capture("Cloudstream-Videos", app)
        app.navigationBars.buttons.element(boundBy: 0).tap(); app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.buttons["cloudstream-report"].waitForExistence(timeout: 10), app.debugDescription)
        capture("Cloudstream-Measured", app)
    }

    @MainActor private func openSettings(_ app: XCUIApplication) {
        app.appTab("My Library").tap()
        app.openLibrarySettings()
    }
    @MainActor private func launch(_ extra: [String] = []) -> XCUIApplication {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["--ui-phase2-preview", "--ui-customization-preview", "--ui-webtoon-preview", "--ui-tracking-preview",
                               "--ui-details-preview", "--ui-webtoon-session", UUID().uuidString] + extra
        app.launch()
        XCTAssertTrue(app.appTab("My Library").waitForExistence(timeout: 60))
        return app
    }
    @MainActor private func capture(_ name: String, _ app: XCUIApplication) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "228-\(UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone")-\(name)"
        attachment.lifetime = .keepAlways; add(attachment)
    }
}
