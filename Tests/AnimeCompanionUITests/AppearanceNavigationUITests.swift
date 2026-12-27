import XCTest

final class AppearanceNavigationUITests: XCTestCase {
    @MainActor func testChangingAppearanceKeepsTheSettingsPage() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--ui-phase2-preview", "--ui-reset-content-preferences", "--ui-redesign-preview", "--ui-unified-preview"]
        app.launch()
        XCTAssertTrue(app.buttons["home-actions"].waitForExistence(timeout: 25))
        app.buttons["home-actions"].tap()
        app.buttons["Settings"].firstMatch.tap()
        openAppearance(app)

        // Reproduce the reported Light-mode sheet, then change multiple accents.
        let scheme = app.segmentedControls["appearance-scheme"]
        app.revealInContent(scheme); scheme.buttons["Light"].tap()
        assertAppearanceVisible(app)
        for color in ["rose", "emerald", "ocean"] {
            let button = app.buttons["theme-accent-" + color]
            app.revealInContent(button)
            button.tap()
            assertAppearanceVisible(app)
            XCTAssertTrue(button.isSelected, "The selected accent must update without navigating away")
        }
        // Both normal and searched directory entries use this same saved route.
        app.leaveSettingsPage()
        openAppearance(app)
        app.revealInContent(app.buttons["theme-accent-ocean"])
        XCTAssertTrue(app.buttons["theme-accent-ocean"].isSelected)

        let canvas = app.descendants(matching: .any).matching(identifier: "theme-canvas").firstMatch
        app.revealInContent(canvas); canvas.tap()
        app.buttons["Midnight"].firstMatch.tap()
        assertAppearanceVisible(app)

        app.revealInContent(scheme, upward: false)
        for mode in ["Light", "Dark", "System"] {
            scheme.buttons[mode].tap()
            assertAppearanceVisible(app)
            XCTAssertTrue(scheme.buttons[mode].isSelected)
        }
        let reset = app.buttons["theme-reset"]
        app.revealInContent(reset); reset.tap()
        assertAppearanceVisible(app)
        app.revealInContent(app.buttons["theme-accent-peach"], upward: false)
        XCTAssertTrue(app.buttons["theme-accent-peach"].isSelected)
        app.revealInContent(canvas)
        XCTAssertTrue(canvas.label.contains("Classic") || canvas.value as? String == "Classic")

        app.closeSettings()
        XCTAssertTrue(app.buttons["home-actions"].waitForExistence(timeout: 10))
        app.appTab("Explore").tap()
        XCTAssertTrue(app.waitForExplore())
        app.appTab("Home").tap()
        XCTAssertTrue(app.buttons["home-actions"].waitForExistence(timeout: 10))
    }

    @MainActor func testAppearanceFromAccountSettingsUsesTheSameRetainedSheet() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--ui-phase2-preview", "--ui-reset-content-preferences", "--ui-redesign-preview", "--ui-unified-preview"]
        app.launch()
        XCTAssertTrue(app.buttons["account-switcher"].firstMatch.waitForExistence(timeout: 25))
        app.buttons["account-switcher"].firstMatch.tap()
        let settings = app.buttons["account-app-settings"]
        app.revealInContent(settings); settings.tap()
        openAppearance(app)
        app.revealInContent(app.buttons["theme-accent-rose"]); app.buttons["theme-accent-rose"].tap()
        assertAppearanceVisible(app)
        XCTAssertTrue(app.buttons["theme-accent-rose"].isSelected)
    }

    @MainActor func testTheAppIconChangesOnTheHomeScreen() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--ui-phase2-preview", "--ui-reset-content-preferences", "--ui-redesign-preview", "--ui-unified-preview"]
        app.launch()
        XCTAssertTrue(app.buttons["home-actions"].waitForExistence(timeout: 25))
        app.buttons["home-actions"].tap()
        app.buttons["Settings"].firstMatch.tap()
        if XCUIApplication.isPhone {
            let row = app.buttons["settings-app-icon"]
            app.revealInContent(row); row.tap()
        } else { openAppearance(app) }
        for icon in ["IconTurningPage", "IconTwoPages", "IconBooks", "IconVolumes", "AppIcon"] {
            let button = app.buttons["app-icon-" + icon]
            app.revealInContent(button)
            XCTAssertFalse(button.isSelected, icon)
            button.tap()
            // iOS says that the icon changed, over the app or on top of everything.
            let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
            let shown = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in app.alerts.firstMatch.exists || springboard.alerts.firstMatch.exists }, object: nil)
            XCTAssertEqual(XCTWaiter.wait(for: [shown], timeout: 15), .completed, "iOS confirms the change to \(icon)")
            (app.alerts.firstMatch.exists ? app : springboard).alerts.firstMatch.buttons.firstMatch.tap()
            let selected = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isSelected == true"), object: button)
            // One look at the page can take seven seconds on a busy Mac.
            XCTAssertEqual(XCTWaiter.wait(for: [selected], timeout: 30), .completed, icon)
            if icon == "IconVolumes" || icon == "AppIcon" {
                capture("app-icon-picker-" + icon)
                XCUIDevice.shared.press(.home)
                _ = springboard.icons.firstMatch.waitForExistence(timeout: 5)
                capture("app-icon-home-screen-" + icon)
                app.activate()
            }
        }
    }

    @MainActor private func capture(_ name: String) {
        let image = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        image.name = name; image.lifetime = .keepAlways; add(image)
    }
    @MainActor private func openAppearance(_ app: XCUIApplication) {
        let row = app.buttons["settings-personalization"]
        app.revealInContent(row); row.tap()
        assertAppearanceVisible(app)
    }
    @MainActor private func assertAppearanceVisible(_ app: XCUIApplication) {
        let bar = app.navigationBars["Look"]
        XCTAssertTrue(bar.waitForExistence(timeout: 10))
        // A synchronous assertion alone can miss the delayed pop after a tap.
        let popped = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            // iPad keeps the list beside the page.
            XCUIApplication.isPhone && app.navigationBars["Settings"].isHittable
        }, object: nil)
        popped.isInverted = true
        wait(for: [popped], timeout: 0.8)
        // The whole app redraws in its new colors, which can take a moment.
        let shown = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isHittable == true"), object: bar)
        XCTAssertEqual(XCTWaiter.wait(for: [shown], timeout: 8), .completed,
                       "Changing a visual preference must keep the Look page open. Bar \(bar.frame)\n" + app.debugDescription)
    }
}
