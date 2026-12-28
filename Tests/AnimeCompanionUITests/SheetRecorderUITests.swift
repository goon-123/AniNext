import XCTest

/// Says what happened around a menu and a text field in a sheet.
final class SheetRecorderUITests: XCTestCase {
    @MainActor
    func testMenuAndFieldInASheet() {
        continueAfterFailure = true
        let file = "/tmp/aninext-sheet-\(UUID().uuidString).txt"
        let app = XCUIApplication()
        app.launchArguments = ["--ui-library-preview", "--ui-playback-preview", "--ui-playback-languages", "--ui-seanime-preview", "--ui-stream-picker-preview",
                               "--ui-reset-content-preferences", "--ui-sheet-recorder", file]
        app.launch()
        let library = app.appTab("My Library"); XCTAssertTrue(library.waitForExistence(timeout: 20)); library.tap()
        app.watchLibraryEntry(1)
        XCTAssertTrue(app.staticTexts["playback-english-availability"].waitForExistence(timeout: 30))
        func step(_ name: String, _ action: () -> Void) {
            let before = (try? String(contentsOfFile: file, encoding: .utf8)) ?? ""
            action()
            RunLoop.current.run(until: Date().addingTimeInterval(4))
            let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            shot.name = "Sheet-\(name)"; shot.lifetime = .keepAlways; add(shot)
            let after = (try? String(contentsOfFile: file, encoding: .utf8)) ?? "nothing recorded"
            print("SHEET \(name)\n\(after.hasPrefix(before) ? String(after.dropFirst(before.count)) : after)\nEND SHEET")
        }
        step("Opened") {}
        step("Menu") { app.buttons["playback-audio-filter"].tap() }
        let english = app.buttons["English"].firstMatch.exists
        print("SHEET menu is open: \(english)")
        if english { step("Chosen") { app.buttons["English"].firstMatch.tap() } }
        step("Episodes") { app.buttons["playback-episode"].tap() }
        let number = app.textFields["playback-episode-number"]
        let twelve = app.buttons["playback-episode-12"]
        if !number.exists, twelve.exists { step("Twelve") { twelve.tap() }; step("Episodes again") { app.buttons["playback-episode"].tap() } }
        print("SHEET field is there: \(number.exists)")
        if number.exists { step("Field") { number.tap() } }
        print("SHEET field is still there: \(number.exists), keyboard: \(app.keyboards.firstMatch.exists)")
        XCTAssertTrue(english, "The menu opened"); XCTAssertTrue(number.exists, "The field stayed")
    }
}
