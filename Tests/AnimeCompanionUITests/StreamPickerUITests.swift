import XCTest
import UIKit

/// Actual native views, WebKit/TypeScript execution and player URL builders.
/// Owned fixtures only: no production credentials, cloud adds or external apps.
final class StreamPickerUITests: XCTestCase {
    @MainActor
    func testBestStreamStandsOnTopAndTheMenusNarrowTheRest() {
        let app = openPicker()
        app.assertPlaybackEpisode(9)
        XCTAssertTrue(app.staticTexts["stream-picker-title"].exists)
        let best = app.buttons["playback-source-1"]
        XCTAssertTrue(best.waitForExistence(timeout: 15))
        XCTAssertTrue(best.label.hasPrefix("Play · "), "The first English stream is the one to play first: \(best.label)")
        XCTAssertTrue(best.label.contains("EN + JA"))
        let count = app.staticTexts["playback-result-count"]
        // Two more streams and the torrent. The production worker has a 60-second cold-start/execution bound.
        let loaded = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", "3 more"), object: count)
        XCTAssertEqual(XCTWaiter.wait(for: [loaded], timeout: 65), .completed, app.debugDescription)
        capture("Best-Stream-And-The-Rest")
        app.chooseInStreamMenu("playback-audio-filter", "English")
        app.chooseInStreamMenu("playback-source-kind", "Streaming")
        let only = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", "Only one found"), object: count)
        XCTAssertEqual(XCTWaiter.wait(for: [only], timeout: 15), .completed, app.debugDescription)
        XCTAssertTrue(best.exists)
        XCTAssertFalse(app.buttons["playback-source-0"].exists); XCTAssertFalse(app.buttons["playback-source-2"].exists)
        let open = app.buttons["playback-source-search-open"]
        app.revealInContent(open); open.tap()
        let filter = app.textFields["playback-source-search"]
        XCTAssertTrue(filter.waitForExistence(timeout: 10)); filter.tap(); filter.typeText("720p\n")
        let reset = app.buttons["playback-reset-source-filters"]
        XCTAssertTrue(reset.waitForExistence(timeout: 15), app.debugDescription); app.revealInContent(reset)
        capture("Nothing-Matches")
        reset.tap()
        XCTAssertTrue(best.waitForExistence(timeout: 15)); XCTAssertEqual(app.buttons["playback-audio-filter"].value as? String, "Any audio")
        app.chooseInStreamMenu("playback-source-kind", "Torrents")
        app.chooseInStreamMenu("playback-audio-filter", "English")
        let result = app.buttons["seanime-torrent-result"].firstMatch
        XCTAssertTrue(result.waitForExistence(timeout: 65), app.debugDescription); app.revealInContent(result)
        XCTAssertTrue(result.label.contains("English")); XCTAssertEqual(app.buttons["playback-audio-filter"].value as? String, "English")
        capture("Torrents-In-English")
        app.chooseInStreamMenu("stream-picker-options", "Sources and options")
        XCTAssertTrue(app.navigationBars["Source options"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.switches["playback-playable-only"].exists)
        app.navigationBars["Source options"].buttons["Done"].tap()
        XCTAssertTrue(app.navigationBars["Find streams"].waitForExistence(timeout: 10))
        if UIDevice.current.userInterfaceIdiom == .pad {
            XCUIDevice.shared.orientation = .landscapeLeft
            app.revealInContent(result)
            XCTAssertGreaterThanOrEqual(result.frame.minX, 0)
            XCTAssertLessThanOrEqual(result.frame.maxX, app.frame.maxX)
            capture("Stream-Page-iPad-Landscape")
            XCUIDevice.shared.orientation = .portrait
        }
    }
    @MainActor
    func testTheKindPlayedLastIsOnTopForTheNextEpisode() {
        let app = openPicker()
        let english = app.buttons["playback-source-1"], japanese = app.buttons["playback-source-0"]
        XCTAssertTrue(english.waitForExistence(timeout: 15)); XCTAssertTrue(english.label.hasPrefix("Play · "))
        app.revealInContent(japanese); XCTAssertFalse(japanese.label.hasPrefix("Play · ")); japanese.tap()
        XCTAssertTrue(app.staticTexts["playback-player-message"].waitForExistence(timeout: 15))
        XCTAssertTrue(english.label.hasPrefix("Play · "), "Nothing changes places while the player opens")
        let next = app.buttons["Next episode"]
        app.revealInContent(next, upward: false); next.tap()
        app.assertPlaybackEpisode(10)
        let onTop = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label BEGINSWITH 'Play · ' AND label CONTAINS 'anilist:1:10.json'"), object: japanese)
        XCTAssertEqual(XCTWaiter.wait(for: [onTop], timeout: 20), .completed, "The Japanese one comes first now\n" + app.debugDescription)
        app.revealInContent(english); XCTAssertFalse(english.label.hasPrefix("Play · "))
        capture("Remembered-For-The-Next-Episode")
    }
    @MainActor
    func testEveryEpisodeIsOneTapAway() {
        let app = openPicker()
        app.buttons["Next episode"].tap(); app.assertPlaybackEpisode(10)
        app.buttons["Previous episode"].tap(); app.assertPlaybackEpisode(9)
        let bar = app.buttons["playback-episode"], eight = app.buttons["playback-episode-8"]
        bar.tap()
        XCTAssertTrue(eight.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertEqual(eight.label, "Episode 8, watched"); XCTAssertEqual(app.buttons["playback-episode-9"].label, "Episode 9")
        XCTAssertTrue(app.buttons["playback-episode-9"].isSelected)
        capture("All-Episodes")
        bar.tap(); XCTAssertTrue(eight.waitForNonExistence(timeout: 15), "A second tap folds it")
        app.choosePlaybackEpisode(12)
        let number = app.textFields["playback-episode-number"]
        bar.tap()
        if number.waitForExistence(timeout: 5) {
            number.tap(); number.typeText("20")
            let go = app.buttons["playback-episode-go"]
            XCTAssertTrue(go.isEnabled); go.tap(); app.assertPlaybackEpisode(20)
        } else {
            // All 26 fit on an iPad.
            XCTAssertFalse(XCUIApplication.isPhone, app.debugDescription)
            app.buttons["playback-episode-26"].tap(); app.assertPlaybackEpisode(26)
            XCTAssertFalse(app.buttons["Next episode"].isEnabled)
        }
    }
    @MainActor
    func testTheThreeDotsOfAStream() {
        let app = openPicker()
        let more = app.buttons["playback-source-more-0"]
        XCTAssertTrue(more.waitForExistence(timeout: 15), app.debugDescription); app.revealInContent(more); more.tap()
        XCTAssertTrue(app.buttons["Play from the beginning"].waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertTrue(app.buttons["Download for offline"].exists); XCTAssertTrue(app.buttons["Information"].exists)
        capture("Three-Dots")
        app.buttons["Play with English subtitles"].tap()
        let message = app.staticTexts["playback-player-message"]
        XCTAssertTrue(message.waitForExistence(timeout: 15)); XCTAssertTrue(message.label.contains("External subtitles"), message.label)
        // The line at the end opens to every place that was asked.
        let status = app.buttons["stream-search-status"]
        let done = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", "Searched 2 places"), object: status)
        XCTAssertEqual(XCTWaiter.wait(for: [done], timeout: 65), .completed, app.debugDescription)
        app.revealInContent(status); status.tap()
        XCTAssertTrue(app.staticTexts["1 release"].waitForExistence(timeout: 15), app.debugDescription)
        app.revealInContent(app.buttons["seanime-edit-search"]); capture("Every-Place")
        app.buttons["seanime-edit-search"].tap()
        XCTAssertTrue(app.textFields["seanime-query"].waitForExistence(timeout: 15))
    }
    @MainActor
    func testTorrentSortingKeepsEnglishFirstAndPersistsTheDefault() {
        var app = openPicker(["--ui-torrent-sort-preview"])
        app.chooseInStreamMenu("playback-source-kind", "Torrents")
        let first = app.buttons["seanime-torrent-result"].firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 65), app.debugDescription)
        XCTAssertTrue(first.label.contains("Zulu release"), "The English release with 100 seeders must precede Japanese with 5,000")
        // Type and sort share a menu here.
        let sort = app.buttons["playback-source-kind"]
        XCTAssertTrue((sort.value as? String)?.contains("Highest seeders") == true)
        capture("Default-English-Then-Highest-Seeders")
        app.chooseInStreamMenu("playback-source-kind", "Release name")
        let alphabetical = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label CONTAINS %@", "Alpha release"), object: first)
        XCTAssertEqual(XCTWaiter.wait(for: [alphabetical], timeout: 10), .completed)
        XCTAssertTrue((sort.value as? String)?.contains("Release name") == true)
        capture("Saved-Torrent-Sort")
        app.terminate()
        app = openPicker(["--ui-torrent-sort-preview"], resetPreferences: false)
        app.chooseInStreamMenu("playback-source-kind", "Torrents")
        let restoredSort = app.buttons["playback-source-kind"]
        XCTAssertTrue((restoredSort.value as? String)?.contains("Release name") == true)
        let restoredFirst = app.buttons["seanime-torrent-result"].firstMatch
        XCTAssertTrue(restoredFirst.waitForExistence(timeout: 65), app.debugDescription); XCTAssertTrue(restoredFirst.label.contains("Alpha release"))
        // Restore the requested default for subsequent scenarios on this simulator.
        app.chooseInStreamMenu("playback-source-kind", "Highest seeders")
        let seeders = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label CONTAINS %@", "Zulu release"), object: restoredFirst)
        XCTAssertEqual(XCTWaiter.wait(for: [seeders], timeout: 10), .completed)
        capture("Restored-Highest-Seeders")
    }
    @MainActor
    func testUncachedReleaseShowsStableInlineStatusAndPlaysExactFileWithoutExtraDialogs() {
        let app = openPicker(["--ui-torbox-cache-miss", "--ui-torbox-downloading"])
        app.chooseInStreamMenu("playback-source-kind", "Torrents")
        let result = app.buttons["seanime-torrent-result"].firstMatch
        XCTAssertTrue(result.waitForExistence(timeout: 65), app.debugDescription); app.revealInContent(result); result.tap()
        let cached = app.buttons["torbox-add-torrent"]
        XCTAssertTrue(cached.waitForExistence(timeout: 15)); app.revealInContent(cached); cached.tap()
        let download = app.buttons["torbox-download-torrent"]
        XCTAssertTrue(download.waitForExistence(timeout: 15)); app.revealInContent(download)
        XCTAssertFalse(app.switches["torbox-cached-only"].exists)
        XCTAssertFalse(app.staticTexts["torbox-playback-error"].exists)
        capture("Compact-Uncached-Download-Action")
        download.tap()
        XCTAssertFalse(app.buttons["Confirm add to TorBox"].exists)
        let status = app.staticTexts["torbox-job-status"]
        XCTAssertTrue(status.waitForExistence(timeout: 15)); app.revealInContent(status)
        XCTAssertTrue(status.label.contains("Downloading") || status.label.contains("Ready to play"))
        XCTAssertFalse(download.exists); XCTAssertFalse(cached.exists)
        capture("Inline-TorBox-Download-Status")
        let file = app.buttons["torbox-file-10"]
        XCTAssertTrue(file.waitForExistence(timeout: 35)); app.revealInContent(file)
        XCTAssertTrue(app.navigationBars["Find streams"].exists)
        capture("Ready-Files-On-The-Same-Screen")
        file.tap()
        let message = app.staticTexts["playback-player-message"]
        app.revealInContent(message, upward: false); XCTAssertTrue(message.waitForExistence(timeout: 10))
        XCTAssertTrue(message.label.contains("TorBox file 10")); XCTAssertTrue(message.label.contains("Episode 9"))
        XCTAssertFalse(message.label.contains("synthetic-torbox-key"))
        let progress = app.staticTexts["playback-anilist-progress"]
        XCTAssertTrue(progress.exists); XCTAssertTrue(progress.label.contains("8 episodes watched"))
        capture("Exact-File-Handoff-Progress-Unchanged")
    }
    /// A long list is built in steps while it scrolls. At its end stands an open
    /// release, and playing one of its files puts a line on top of the page: that
    /// is where 271 stopped answering on an iPad.
    @MainActor
    func testALongListShowsEveryRowAndKeepsAnswering() {
        executionTimeAllowance = 1200
        let app = openPicker(["--ui-many-streams"])
        let count = app.staticTexts["playback-result-count"]
        let loaded = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", "93 more"), object: count)
        XCTAssertEqual(XCTWaiter.wait(for: [loaded], timeout: 65), .completed, app.debugDescription)
        let page = app.scrollViews["stream-picker-scroll"], release = app.buttons["seanime-torrent-result"].firstMatch
        XCTAssertFalse(release.exists, "The last rows aren't built yet")
        // Each look takes seconds on a page this long, so there are few of them.
        for _ in 0..<30 { if release.exists { break }; page.swipeUp(velocity: .fast) }
        XCTAssertTrue(release.waitForExistence(timeout: 30), "The last row comes after all the others\n" + app.debugDescription)
        for _ in 0..<8 { if release.frame.midY < page.frame.maxY - 40 { break }; page.swipeUp(velocity: .fast) }
        app.revealInContent(release); capture("The-End-Of-A-Long-List"); release.tap()
        let add = app.buttons["torbox-add-torrent"]
        XCTAssertTrue(add.waitForExistence(timeout: 30)); app.revealInContent(add); add.tap()
        let file = app.buttons["torbox-file-10"]
        XCTAssertTrue(file.waitForExistence(timeout: 30)); app.revealInContent(file); file.tap()
        let message = app.staticTexts["playback-player-message"]
        // A Mac that stalls can lose a tap: the file, still there without a word about it, is tapped once more.
        // A page that has stopped answers neither.
        if !message.waitForExistence(timeout: 20) { XCTContext.runActivity(named: "The first tap was lost") { _ in }; file.tap() }
        XCTAssertTrue(message.waitForExistence(timeout: 30), "The page still answers\n" + app.debugDescription)
        XCTAssertTrue(message.label.contains("TorBox file 10"), message.label)
        capture("After-Playing-At-The-End")
        app.buttons["Done"].tap()
        XCTAssertTrue(count.waitForNonExistence(timeout: 30), "The page closes")
    }
    /// On iOS 18 a plain button in a scrolling sheet also fires when a scroll
    /// starts on it, which here would play a video or fold a release away.
    @MainActor
    func testScrollThatStartsOnASourceOrReleaseIsNotATap() {
        let app = openPicker()
        let source = app.buttons["playback-source-0"]
        XCTAssertTrue(source.waitForExistence(timeout: 20)); app.revealInContent(source)
        drag(from: source)
        let message = app.staticTexts["playback-player-message"]
        XCTAssertFalse(message.waitForExistence(timeout: 4), "Scrolling must not start playback\n" + app.debugDescription)
        app.revealInContent(source, upward: false); source.tap()
        XCTAssertTrue(message.waitForExistence(timeout: 10), "A tap still plays\n" + app.debugDescription)

        app.chooseInStreamMenu("playback-source-kind", "Torrents")
        let release = app.buttons["seanime-torrent-result"].firstMatch
        XCTAssertTrue(release.waitForExistence(timeout: 65), app.debugDescription); app.revealInContent(release); release.tap()
        let open = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label CONTAINS %@", "Hide files"), object: release)
        XCTAssertEqual(XCTWaiter.wait(for: [open], timeout: 10), .completed, "A tap opens a release\n" + app.debugDescription)
        app.revealInContent(release, upward: false); drag(from: release)
        XCTAssertTrue(release.label.contains("Hide files"), "Scrolling must not fold a release away\n" + app.debugDescription)
        capture("Scroll-Is-Not-A-Tap")
    }
    @MainActor private func drag(from element: XCUIElement) {
        let start = element.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5))
        start.press(forDuration: 0.1, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -130)), withVelocity: .slow, thenHoldForDuration: 0.1)
    }
    @MainActor private func openPicker(_ extra: [String] = [], resetPreferences: Bool = true) -> XCUIApplication {
        continueAfterFailure = false; XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["--ui-library-preview", "--ui-playback-preview", "--ui-playback-languages", "--ui-seanime-preview", "--ui-stream-picker-preview"]
            + (resetPreferences ? ["--ui-reset-content-preferences"] : []) + extra
        app.launch()
        let library = app.appTab("My Library"); XCTAssertTrue(library.waitForExistence(timeout: 20)); library.tap()
        app.watchLibraryEntry(1)
        XCTAssertTrue(app.navigationBars["Find streams"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["playback-english-availability"].waitForExistence(timeout: 15))
        return app
    }
    @MainActor private func capture(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = "Stream-Picker-\(name)"; attachment.lifetime = .keepAlways; add(attachment)
    }
}
