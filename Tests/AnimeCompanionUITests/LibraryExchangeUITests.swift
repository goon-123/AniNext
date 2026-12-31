import XCTest

/// Bringing a library in from a list, giving its series a source, and taking it out again.
/// The sources are the preview package's own; nothing leaves the simulator.
final class LibraryExchangeUITests: XCTestCase {
    @MainActor
    func testAListedTitleGetsASourceAndCanBeExported() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--ui-phase2-preview", "--ui-webtoon-preview", "--ui-migration-preview", "--ui-numbered-source",
                               "--ui-webtoon-session", UUID().uuidString] + SavedSeriesView.everySeries + SavedSeriesView.everyCategory
        app.launch()
        XCTAssertTrue(app.waitForExplore(timeout: 15))
        app.openMangaCollection("saved")
        app.revealLibraryControl("saved-series-import-tool").tap()

        // The same ways in as other apps have.
        for id in ["mihon", "tachimanga", "aidoku", "paperback", "list", "tracker"] {
            XCTAssertTrue(app.buttons["library-import-" + id].waitForExistence(timeout: 15), id + "\n" + app.debugDescription)
        }
        capture("Import", app)
        let tracker = app.buttons["library-import-tracker"]
        reveal(tracker, app); tracker.tap()
        XCTAssertTrue(app.textFields["library-import-anilist-name"].waitForExistence(timeout: 10), app.debugDescription)
        capture("Tracker", app)
        app.buttons["Cancel"].firstMatch.tap()

        let list = app.buttons["library-import-list"]
        XCTAssertTrue(list.waitForExistence(timeout: 10)); reveal(list, app); list.tap()
        let text = app.textViews["library-import-text"]
        XCTAssertTrue(text.waitForExistence(timeout: 10), app.debugDescription)
        type("The Glass Harbor | 2\nNowhere To Be Found", into: text)
        let go = app.buttons["library-import-text-continue"]
        for _ in 0..<4 where !go.isHittable { app.swipeUp() }
        go.tap()

        let confirm = app.buttons["library-import-confirm"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 30), app.debugDescription)
        XCTAssertTrue(confirm.label.contains("2 series"), confirm.label)
        XCTAssertTrue(element(app, "library-import-needs-source").exists, app.debugDescription)
        capture("Preview", app)
        confirm.tap()
        let really = app.buttons.matching(NSPredicate(format: "label == 'Import 2 series' AND identifier != 'library-import-confirm'")).firstMatch
        XCTAssertTrue(really.waitForExistence(timeout: 10), app.debugDescription); really.tap()
        let choose = app.buttons["library-import-choose-sources"]
        XCTAssertTrue(choose.waitForExistence(timeout: 30), app.debugDescription)
        reveal(choose, app)
        _ = app.staticTexts["Never there: the page fades in"].waitForExistence(timeout: 2)
        capture("Imported", app)
        XCTAssertTrue(app.staticTexts["2 chapters of progress"].exists, app.debugDescription)
        choose.tap()

        // The one the preview sources have is found; the other stays as it is.
        let apply = app.buttons["migration-apply"]
        XCTAssertTrue(apply.waitForExistence(timeout: 20), app.debugDescription)
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isEnabled == true"), object: apply)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 60), .completed, app.debugDescription)
        capture("Sources", app)
        apply.tap()
        let move = app.buttons["Migrate series"]
        XCTAssertTrue(move.waitForExistence(timeout: 10), app.debugDescription); move.tap()
        let summary = element(app, "migration-summary")
        XCTAssertTrue(summary.waitForExistence(timeout: 30), app.debugDescription)
        XCTAssertTrue(summary.label.contains("1 series moved"), summary.label)
        app.buttons["migration-close"].tap()
        XCTAssertTrue(app.staticTexts["1 series needs a source"].waitForExistence(timeout: 15), app.debugDescription)
        app.buttons["Done"].firstMatch.tap()

        // Out again: Mihon takes the one with a source, a list takes both.
        app.revealLibraryControl("saved-series-export-tool").tap()
        let count = element(app, "library-export-count")
        XCTAssertTrue(count.waitForExistence(timeout: 20), app.debugDescription)
        XCTAssertEqual(count.label, "1 saved series")
        capture("Export-Mihon", app)
        let left = element(app, "library-export-left-out")
        reveal(left, app)
        XCTAssertTrue(left.label.contains("Nowhere To Be Found"), left.label)
        capture("Export-Left-Out", app)
        let plain = app.buttons["library-export-text"]
        for _ in 0..<5 where !plain.isHittable { app.swipeDown(velocity: .slow) }
        plain.tap()
        let both = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == '2 saved series'"), object: count)
        XCTAssertEqual(XCTWaiter.wait(for: [both], timeout: 15), .completed, app.debugDescription)
        let save = app.buttons["library-export-save"]
        XCTAssertTrue(save.isEnabled); save.tap()
        let named = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'AniNext-library_' OR value CONTAINS 'AniNext-library_'")).firstMatch
        XCTAssertTrue(named.waitForExistence(timeout: 30), "Files must offer to save it\n" + app.debugDescription)
        XCTAssertFalse(element(app, "library-export-error").exists)
        capture("Export-Save", app)
    }

    /// The number of a list's "read up to" is read back from a stored name, which must not be translated.
    @MainActor
    func testAListKeepsItsProgressInSpanish() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--ui-phase2-preview", "--ui-webtoon-preview", "--ui-migration-preview", "--ui-numbered-source",
                               "--ui-webtoon-session", UUID().uuidString, "-AppleLanguages", "(es)"]
        app.launch()
        let library = app.appTab("Mi biblioteca")
        XCTAssertTrue(library.waitForExistence(timeout: 40), app.debugDescription); library.tap()
        let controls = app.buttons["library-controls"]
        XCTAssertTrue(controls.waitForExistence(timeout: 20), app.debugDescription); controls.tap()
        app.revealInSheet(app.buttons["library-settings"])
        app.buttons["library-settings"].tap()
        let sync = app.buttons["settings-device-sync"]
        XCTAssertTrue(app.buttons["settings-accounts"].waitForExistence(timeout: 15), app.debugDescription)
        app.revealInSheet(sync); sync.tap()
        let open = app.buttons["settings-library-import"]
        app.revealInSheet(open); capture("ES-Sync", app); open.tap()
        let list = app.buttons["library-import-list"]
        XCTAssertTrue(list.waitForExistence(timeout: 15), app.debugDescription); capture("ES-Import", app)
        reveal(list, app); list.tap()
        let text = app.textViews["library-import-text"]
        XCTAssertTrue(text.waitForExistence(timeout: 10), app.debugDescription)
        type("The Glass Harbor | 2", into: text); capture("ES-List", app)
        let go = app.buttons["library-import-text-continue"]
        for _ in 0..<4 where !go.isHittable { app.swipeUp() }
        go.tap()
        let confirm = app.buttons["library-import-confirm"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 30), app.debugDescription)
        XCTAssertEqual(confirm.label, "Importar 1 serie"); capture("ES-Preview", app); confirm.tap()
        let really = app.buttons.matching(NSPredicate(format: "label == 'Importar 1 serie' AND identifier != 'library-import-confirm'")).firstMatch
        XCTAssertTrue(really.waitForExistence(timeout: 10), app.debugDescription); really.tap()
        let choose = app.buttons["library-import-choose-sources"]
        XCTAssertTrue(choose.waitForExistence(timeout: 30), app.debugDescription); reveal(choose, app)
        XCTAssertTrue(app.staticTexts["2 capítulos de progreso"].waitForExistence(timeout: 5), app.debugDescription)
        capture("ES-Imported", app); choose.tap()
        let carried = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS '2 de 2 leídos se trasladan'")).firstMatch
        XCTAssertTrue(carried.waitForExistence(timeout: 60), app.debugDescription); capture("ES-Sources", app)
        app.terminate()

        // What goes out again, with the series imported above.
        app.launch()
        XCTAssertTrue(library.waitForExistence(timeout: 40), app.debugDescription); app.appTab("Mi biblioteca").tap()
        XCTAssertTrue(controls.waitForExistence(timeout: 20), app.debugDescription); controls.tap()
        app.revealInSheet(app.buttons["library-settings"]); app.buttons["library-settings"].tap()
        XCTAssertTrue(app.buttons["settings-accounts"].waitForExistence(timeout: 15), app.debugDescription)
        app.revealInSheet(sync); sync.tap()
        let export = app.buttons["settings-library-export"]
        app.revealInSheet(export); export.tap()
        let count = element(app, "library-export-count")
        XCTAssertTrue(count.waitForExistence(timeout: 20), app.debugDescription); capture("ES-Export", app)
        reveal(element(app, "library-export-left-out"), app); capture("ES-Export-Left-Out", app)
    }

    /// A busy simulator can lose letters.
    @MainActor private func type(_ words: String, into field: XCUIElement) {
        field.tap()
        for _ in 0..<3 {
            field.typeText(words)
            let typed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", words), object: field)
            if XCTWaiter.wait(for: [typed], timeout: 5) == .completed { return }
            let there = field.value as? String ?? ""
            field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: there.count))
        }
        XCTFail("Couldn't type the list: \(field.value ?? "")")
    }
    @MainActor private func reveal(_ element: XCUIElement, _ app: XCUIApplication) {
        for _ in 0..<6 where !(element.exists && element.isHittable) { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(element.exists, app.debugDescription)
    }
    @MainActor private func element(_ app: XCUIApplication, _ id: String) -> XCUIElement { app.descendants(matching: .any)[id].firstMatch }
    @MainActor private func capture(_ name: String, _ app: XCUIApplication) {
        let a = XCTAttachment(screenshot: app.screenshot()); a.name = "Exchange-\(name)"; a.lifetime = .keepAlways; add(a)
    }
}

private extension XCUIApplication {
    @MainActor func revealInSheet(_ element: XCUIElement) {
        _ = element.waitForExistence(timeout: 5)
        // A row under the home indicator counts as tappable, but loses the tap.
        let bottom = windows.firstMatch.frame.maxY - 60
        for _ in 0..<8 where !(element.exists && element.isHittable && element.frame.maxY < bottom) { swipeUp(velocity: .slow) }
        XCTAssertTrue(element.exists, debugDescription)
    }
}
