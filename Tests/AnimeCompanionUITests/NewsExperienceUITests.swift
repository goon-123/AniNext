import XCTest
import UIKit

final class NewsExperienceUITests: XCTestCase {
    @MainActor func testSeriesHeadlinesFindBaseTitleAndArchiveAndPreserveBookmarks() {
        let app = launch(series: true)
        waitForCount(7, app)
        let markRead = app.buttons["news-options-moonlit-season"]
        reveal(markRead, in: app); markRead.tap(); app.buttons["Mark as read"].tap()
        let filters = app.buttons["news-sources"]
        filters.tap(); app.buttons["news-unread-only"].tap()
        waitForCount(5, app)
        app.appTab("My Library").tap()
        let entry = app.buttons["library-entry-1"]
        app.revealInContent(entry); entry.tap()
        app.openAnimeInfo()
        let headlines = app.buttons["series-news-view-all"]
        app.revealInContent(headlines); headlines.tap()
        XCTAssertTrue(app.navigationBars["Headlines"].waitForExistence(timeout: 10))
        waitForCount(3, app)
        let archive = app.buttons["news-save-relay-archive-0"]
        reveal(archive, in: app); archive.tap()
        let saved = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", "Remove saved story"), object: archive)
        XCTAssertEqual(XCTWaiter.wait(for: [saved], timeout: 5), .completed)
        capture("Series-Season-And-Archive", app)
        // There are no tabs over a series: leave the headlines, then the series.
        app.returnToBrowsing()
        XCTAssertTrue(app.scrollViews["anime-detail-scroll"].waitForExistence(timeout: 10))
        app.returnToBrowsing()
        XCTAssertTrue(app.buttons["library-entry-1"].waitForExistence(timeout: 10))
        app.appTab("News").tap()
        select("Saved", app); waitForCount(1, app)
        XCTAssertTrue(app.buttons["news-story-relay-archive-0"].exists)
    }
    @MainActor func testBookmarksAndPreferencesSurviveRelaunchAndPublisherChanges() {
        var app = launch()
        waitForCount(7, app)
        let save = app.buttons["news-save-harbor-dub"]
        reveal(save, in: app); save.tap()
        // A scaled hero image must not intercept its sibling bookmark button.
        let saved = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", "Remove saved story"), object: save)
        XCTAssertEqual(XCTWaiter.wait(for: [saved], timeout: 5), .completed)
        select("Saved", app)
        waitForCount(1, app)
        XCTAssertTrue(app.buttons["news-story-harbor-dub"].exists)
        capture("Saved", app)

        openPreferences(app)
        let publisher = app.switches["news-enable-animeNewsNetwork"]
        toggle(publisher, to: "0", app)
        let compact = app.switches["news-compact-layout"]
        toggle(compact, to: "1", app)
        app.buttons["news-preferences-done"].tap()
        waitForCount(1, app)
        XCTAssertTrue(app.buttons["news-story-harbor-dub"].exists)
        app.terminate()
        app = launch(keep: true)
        select("Saved", app); waitForCount(1, app)
        let remove = app.buttons["news-save-harbor-dub"]
        reveal(remove, in: app)
        XCTAssertEqual(remove.label, "Remove saved story")
        openPreferences(app)
        let persisted = app.switches["news-compact-layout"]
        reveal(persisted, in: app)
        XCTAssertEqual(persisted.value as? String, "1")
        let disabled = app.switches["news-enable-animeNewsNetwork"]
        reveal(disabled, in: app, upward: false)
        XCTAssertEqual(disabled.value as? String, "0")
        app.buttons["news-preferences-done"].tap()
        reveal(remove, in: app); remove.tap()
        waitForCount(0, app)
        XCTAssertTrue(app.staticTexts["Keep a story for later"].exists)
    }
    /// The publishers picked in News stay picked, and Home can have its own.
    @MainActor func testChosenPublishersStayAndHomeHasItsOwn() {
        var app = launch()
        waitForCount(7, app)
        app.buttons["news-sources"].tap()
        let crunchyroll = app.buttons["news-publisher-crunchyroll"]
        XCTAssertTrue(crunchyroll.waitForExistence(timeout: 10)); crunchyroll.tap()
        XCTAssertTrue(app.buttons["news-publisher-animeCorner"].waitForExistence(timeout: 5), "The menu stays open for more than one")
        capture("Publisher-Menu", app)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.97)).tap()
        waitForCount(5, app)
        app.terminate()
        app = launch(keep: true)
        waitForCount(5, app)

        app.navigationBars["Anime News"].buttons.firstMatch.tap()
        XCTAssertTrue(app.buttons["home-customize"].waitForExistence(timeout: 20))
        app.buttons["home-customize"].tap()
        let settings = app.buttons["home-settings-news"]
        app.revealInContent(settings); settings.tap()
        let same = app.switches["home-news-same"]
        app.revealInContent(same)
        XCTAssertEqual(same.value as? String, "1")
        XCTAssertFalse(app.switches["home-news-from-crunchyroll"].exists)
        (same.descendants(matching: .switch).allElementsBoundByIndex.last ?? same).tap()
        let onHome = app.switches["home-news-from-crunchyroll"]
        XCTAssertTrue(onHome.waitForExistence(timeout: 5)); app.revealInContent(onHome)
        XCTAssertEqual(onHome.value as? String, "0", "It starts with the publishers of News")
        for id in ["home-news-from-crunchyroll", "home-news-from-animeNewsNetwork", "home-news-from-animeCorner", "home-news-from-liveChart"] {
            let row = app.switches[id]
            app.revealInContent(row); (row.descendants(matching: .switch).allElementsBoundByIndex.last ?? row).tap()
        }
        capture("Home-Publishers", app)
        app.navigationBars["Headlines"].buttons.firstMatch.tap()
        app.buttons["home-finish-editing"].tap()
        let story = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'home-news-story-'")).firstMatch
        app.revealInContent(story)
        XCTAssertTrue(story.label.contains("Summer Signal") || story.label.contains("Glass Harbor"), story.label)
        capture("Home-Headlines", app)
        app.appTab("News").tap()
        waitForCount(5, app)
    }
    @MainActor func testTopicsSearchPersonalizationAndTabletRotation() {
        let app = launch()
        waitForCount(7, app)
        capture("Latest", app)
        select("For You", app)
        waitForCount(2, app)
        // The picture names the library title the story is about.
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label == %@", "Dubs · Phase 2 tracked title")).firstMatch.waitForExistence(timeout: 5))
        capture("For-You", app)
        select("Latest", app)
        let dubs = app.buttons["news-topic-dubs"]
        reveal(dubs, in: app, upward: false); dubs.tap()
        waitForCount(2, app)
        app.buttons["news-reset-filters"].tap()
        waitForCount(7, app)
        app.buttons["news-search-open"].tap()
        let search = app.textFields["news-search-field"]
        XCTAssertTrue(search.waitForExistence(timeout: 10)); search.tap(); search.typeText("Paper")
        waitForCount(1, app)
        let submit = app.keyboards.buttons.matching(NSPredicate(format: "label ==[c] %@", "search")).firstMatch
        if submit.exists { submit.tap() }
        let result = app.buttons["news-story-lantern-manga"]
        reveal(result, in: app)
        XCTAssertTrue(result.exists)
        if UIDevice.current.userInterfaceIdiom == .pad {
            XCUIDevice.shared.orientation = .landscapeLeft
            waitForCount(1, app)
            let content = app.scrollViews["news-list"]
            XCTAssertGreaterThan(content.frame.width, 900)
            let settleAfter = Date().addingTimeInterval(0.8)
            let fitted = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                guard Date() >= settleAfter else { return false }
                let window = app.frame, story = result.frame
                return window.width > window.height && story.minX >= window.minX - 1 && story.maxX <= window.maxX + 1
            }, object: nil)
            XCTAssertEqual(XCTWaiter.wait(for: [fitted], timeout: 10), .completed)
            reveal(result, in: app)
            XCTAssertTrue(result.isHittable)
        }
        capture("Search", app)
        XCUIDevice.shared.orientation = .portrait
    }
    @MainActor func testReadFilteringHistoryAndPartialPublisherFailure() {
        let app = launch(partial: true)
        waitForCount(5, app)
        let options = app.buttons["news-options-harbor-dub"]
        reveal(options, in: app); options.tap()
        app.buttons["Mark as read"].tap()
        let filter = app.buttons["news-sources"]
        filter.tap()
        app.buttons["news-unread-only"].tap()
        waitForCount(3, app) // The owned history fixture is also migrated as read.
        select("History", app)
        waitForCount(1, app)
        XCTAssertTrue(app.buttons["news-story-night-panel"].exists)
        capture("History", app)
        select("Latest", app)
        app.buttons["news-reset-filters"].tap()
        waitForCount(5, app)
        let status = app.descendants(matching: .any).matching(identifier: "news-feed-status").firstMatch
        reveal(status, in: app, upward: false)
        XCTAssertTrue(status.label.contains("Anime Corner") || app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "Anime Corner")).count > 0)
        capture("Partial-Feed", app)
    }
    /// The front page: its picture story, headlines read aloud, the library row and alerts.
    @MainActor func testFrontPageReadsAloudAndOffersLibraryAlerts() {
        let app = launch()
        waitForCount(7, app)
        XCTAssertTrue(app.buttons["news-story-harbor-dub"].exists, "The newest story leads")
        let listen = app.buttons["news-listen"]
        reveal(listen, in: app, upward: false); listen.tap()
        let title = app.staticTexts["news-listening-title"]
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        XCTAssertTrue(title.label.hasPrefix("Phase 2 tracked title"))
        app.buttons["news-listening-next"].tap()
        let next = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label BEGINSWITH %@", "Moonlit Relay"), object: title)
        XCTAssertEqual(XCTWaiter.wait(for: [next], timeout: 5), .completed)
        capture("Listening", app)
        app.buttons["news-listening-stop"].tap()
        XCTAssertTrue(title.waitForNonExistence(timeout: 5))
        let mine = app.buttons["news-mine-harbor-dub"]
        reveal(mine, in: app)
        capture("Library-Row", app)
        let visuals = app.buttons["news-open-visuals"]
        reveal(visuals, in: app)
        let trailer = app.buttons["news-story-summer-trailer"]
        reveal(trailer, in: app)
        capture("Headlines", app)
        openPreferences(app)
        toggle(app.switches["news-library-alerts"], to: "1", app)
        app.buttons["news-preferences-done"].tap()
        waitForCount(7, app)
    }
    /// An adult publisher is there only with adult content on, can be turned off like the others, and its story opens as a page of the app.
    @MainActor func testAdultPublisherIsOptionalAndItsStoriesOpenInTheApp() {
        var app = launch()
        waitForCount(7, app)
        openPreferences(app)
        // The form only makes the rows near the screen: look right after the last publisher, and once more further down.
        reveal(app.switches["news-enable-liveChart"], in: app)
        XCTAssertFalse(app.switches["news-enable-fapservice"].exists)
        reveal(app.descendants(matching: .any)["news-muted-keywords"].firstMatch, in: app)
        XCTAssertFalse(app.switches["news-enable-fapservice"].exists)
        app.terminate()

        app = launch(adult: true)
        waitForCount(37, app)
        openPreferences(app)
        let publisher = app.switches["news-enable-fapservice"]
        reveal(publisher, in: app)
        XCTAssertEqual(publisher.value as? String, "1")
        toggle(publisher, to: "0", app)
        app.buttons["news-preferences-done"].tap()
        waitForCount(7, app)
        openPreferences(app)
        reveal(publisher, in: app)
        toggle(publisher, to: "1", app)
        capture("Adult-Publisher", app)
        app.buttons["news-preferences-done"].tap()
        waitForCount(37, app)
        let story = app.buttons["news-story-harbor-nights-review"]
        reveal(story, in: app); story.tap()
        XCTAssertTrue(app.staticTexts["news-reader-title"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["Episode 11"].waitForExistence(timeout: 10))
        capture("Story-In-App", app)
        // Part of the text can be selected, not only all of it.
        let words = app.textViews.firstMatch
        XCTAssertTrue(words.waitForExistence(timeout: 5)); XCTAssertTrue((words.value as? String)?.contains("told in one sitting") == true, "Paragraphs that follow each other are one text")
        words.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.1)).press(forDuration: 1.2)
        let copy = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Copy'")).firstMatch
        XCTAssertTrue(copy.waitForExistence(timeout: 5), app.debugDescription)
        capture("Story-Selected-Words", app)
        copy.tap()
        // A video plays where it stands.
        let video = app.buttons["news-reader-video"]
        for _ in 0..<4 where !(video.exists && video.isHittable) { app.scrollViews["news-reader"].swipeUp(velocity: .slow) }
        video.tap()
        let handOver = app.buttons["news-reader-video-open"]
        XCTAssertTrue(handOver.waitForExistence(timeout: 10)); XCTAssertEqual(handOver.label, "Open in VidHub")
        let known = XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == true"), object: handOver)
        XCTAssertEqual(XCTWaiter.wait(for: [known], timeout: 30), .completed, "The page's video is found")
        capture("Story-Video", app)
        // It stays on this device until someone asks for a TV.
        let place = app.staticTexts["news-video-place"], tv = app.buttons["news-video-tv"]
        XCTAssertTrue(place.waitForExistence(timeout: 5)); XCTAssertTrue(place.label.hasPrefix("Plays only on this"), place.label)
        tv.tap()
        let asked = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label BEGINSWITH %@", "Pick your TV"), object: place)
        XCTAssertEqual(XCTWaiter.wait(for: [asked], timeout: 5), .completed); XCTAssertEqual(tv.label, "Keep it here")
        capture("Story-Video-TV", app)
        tv.tap()
        let here = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label BEGINSWITH %@", "Plays only on this"), object: place)
        XCTAssertEqual(XCTWaiter.wait(for: [here], timeout: 5), .completed)
        app.buttons["news-reader-video-close"].tap()
        XCTAssertTrue(video.waitForExistence(timeout: 5))
        for _ in 0..<4 where !app.staticTexts["news-reader-title"].isHittable { app.scrollViews["news-reader"].swipeDown(velocity: .slow) }
        let save = app.buttons["news-reader-save"]
        save.tap()
        let saved = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", "Remove saved story"), object: save)
        XCTAssertEqual(XCTWaiter.wait(for: [saved], timeout: 5), .completed)
        // The series it is about. The plus needs an AniList account, and says so on the card without one.
        let series = app.buttons["news-reader-series"], add = app.buttons["news-reader-series-add"]
        XCTAssertTrue(series.waitForExistence(timeout: 10)); XCTAssertTrue(series.label.contains("Harbor Nights"))
        add.tap()
        let told = XCTNSPredicateExpectation(predicate: NSPredicate(format: "NOT label CONTAINS %@", "Not in your library"), object: series)
        XCTAssertEqual(XCTWaiter.wait(for: [told], timeout: 10), .completed); XCTAssertTrue(add.exists)
        capture("Story-Series-Needs-Account", app)
        series.tap()
        XCTAssertTrue(app.staticTexts["news-reader-title"].waitForNonExistence(timeout: 10))
        capture("Story-Series-Page", app)
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.staticTexts["news-reader-title"].waitForExistence(timeout: 10))
        // Text options change the page behind them, and stay.
        let options = app.buttons["news-reader-text"]
        options.tap()
        let sepia = app.buttons["news-paper-sepia"]
        XCTAssertTrue(sepia.waitForExistence(timeout: 10)); sepia.tap(); XCTAssertTrue(sepia.isSelected)
        let before = app.staticTexts["Episode 11"].frame.height
        app.sliders["news-text-size"].adjust(toNormalizedSliderPosition: 0.9)
        capture("Story-Text-Options", app)
        app.buttons["news-text-done"].tap()
        XCTAssertTrue(sepia.waitForNonExistence(timeout: 10))
        XCTAssertGreaterThan(app.staticTexts["Episode 11"].frame.height, before)
        capture("Story-Sepia", app)
        options.tap()
        let automatic = app.buttons["news-paper-app"]
        XCTAssertTrue(automatic.waitForExistence(timeout: 10)); automatic.tap()
        app.sliders["news-text-size"].adjust(toNormalizedSliderPosition: 0.25)
        app.buttons["news-text-done"].tap()
        XCTAssertTrue(automatic.waitForNonExistence(timeout: 10))
        app.buttons["news-reader-close"].tap()
        select("Saved", app); waitForCount(1, app)
    }
    /// A story about several series has a card for each, and any words can be looked up.
    @MainActor func testSeriesInAStoryCanBeAddedAndWordsLookedUp() {
        let app = launch(adult: true)
        waitForCount(37, app)
        let story = app.buttons["news-story-harbor-nights-part-1"], reading = app.scrollViews["news-reader"]
        reveal(story, in: app); story.tap()
        XCTAssertTrue(app.staticTexts["news-reader-title"].waitForExistence(timeout: 10))
        func card(_ name: String) -> XCUIElement { app.buttons.matching(NSPredicate(format: "identifier == 'news-listed-series' AND label CONTAINS %@", name)).firstMatch }
        XCTAssertTrue(card("Harbor Nights").waitForExistence(timeout: 15), app.debugDescription)
        capture("Listed-Series", app)
        func show(_ element: XCUIElement) { for _ in 0..<8 where !(element.exists && element.isHittable) { reading.swipeUp(velocity: .slow) } }
        show(card("Paper Lantern")); XCTAssertTrue(card("Paper Lantern").exists)
        // A name no anime has can be looked up with other words.
        let find = app.buttons["news-reader-find-series"]
        show(find); capture("Listed-Series-Unknown", app); find.tap()
        let field = app.searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10)); XCTAssertEqual(field.value as? String, "A Name Nobody Knows")
        // On an iPad the cards of the story behind the search are there as well.
        let result = card("Phase 2 title 2")
        XCTAssertTrue(result.waitForExistence(timeout: 10))
        capture("Find-Anime", app)
        app.buttons["news-find-close"].tap()
        XCTAssertTrue(field.waitForNonExistence(timeout: 10))
        show(card("Glass Harbor")); XCTAssertTrue(card("Glass Harbor").exists)
        // Selected words have the same search in their menu.
        let words = app.textViews.matching(NSPredicate(format: "value BEGINSWITH 'A quiet evening with Glass'")).firstMatch
        show(words)
        words.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.25)).press(forDuration: 1.2)
        let look = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Find anime'")).firstMatch
        XCTAssertTrue(look.waitForExistence(timeout: 5), app.debugDescription)
        capture("Find-Anime-Menu", app)
        look.tap()
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        XCTAssertTrue(result.waitForExistence(timeout: 10))
        // Without an AniList account the plus says so on its card.
        let before = result.label
        result.coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 0.5)).withOffset(CGVector(dx: -58, dy: 0)).tap()
        let told = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label != %@", before), object: result)
        XCTAssertEqual(XCTWaiter.wait(for: [told], timeout: 10), .completed)
        result.tap()
        XCTAssertTrue(app.buttons["news-find-close"].waitForNonExistence(timeout: 10))
        capture("Find-Anime-Page", app)
    }
    /// Stories lead to each other, and one that was left opens where it was.
    @MainActor func testStoriesLinkToEachOtherKeepTheirPlaceAndGoOn() {
        let app = launch(adult: true)
        waitForCount(37, app)
        let story = app.buttons["news-story-harbor-nights-review"]
        reveal(story, in: app); story.tap()
        XCTAssertTrue(app.staticTexts["news-reader-title"].waitForExistence(timeout: 10))
        // A link to another of its stories opens as a page with a way back.
        let link = app.links["Our first review"]
        for _ in 0..<4 where !(link.exists && link.isHittable) { app.scrollViews["news-reader"].swipeUp(velocity: .slow) }
        // It can go over two lines, with nothing of it in the middle: its words are at the lower left or the upper right.
        sleep(1); capture("Story-Link", app)
        let linked = app.textViews.matching(NSPredicate(format: "value CONTAINS %@", "The first evening at the harbor.")).firstMatch
        link.coordinate(withNormalizedOffset: CGVector(dx: 0.05, dy: 0.8)).tap()
        if !linked.waitForExistence(timeout: 10) {
            capture("Story-Link-Tapped", app)
            if link.exists { link.coordinate(withNormalizedOffset: CGVector(dx: 0.97, dy: 0.2)).tap() }
        }
        XCTAssertTrue(linked.waitForExistence(timeout: 10), app.debugDescription)
        capture("Story-Linked", app)
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(link.waitForExistence(timeout: 10))
        for _ in 0..<4 where !app.buttons["news-reader-picture"].firstMatch.isHittable { app.scrollViews["news-reader"].swipeDown(velocity: .slow) }
        app.buttons["news-reader-picture"].firstMatch.tap()
        let viewer = app.descendants(matching: .any)["expanded-anime-image"]
        XCTAssertTrue(viewer.waitForExistence(timeout: 10))
        viewer.swipeDown(velocity: .fast)
        XCTAssertTrue(viewer.waitForNonExistence(timeout: 10))
        let reading = app.scrollViews["news-reader"]
        reading.swipeUp(); capture("Story-Pictures", app); reading.swipeUp(velocity: .slow)
        app.buttons["news-reader-close"].tap()
        // It opens where it was left, and goes back to the start when asked.
        reveal(story, in: app); story.tap()
        XCTAssertTrue(app.buttons["news-reader-start-over"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.staticTexts["news-reader-title"].isHittable)
        // It goes away by itself after a few seconds: nothing slow before this tap.
        app.buttons["news-reader-start-over"].tap()
        XCTAssertTrue(app.staticTexts["news-reader-title"].waitForExistence(timeout: 5))
        let next = app.buttons["news-reader-next"]
        for _ in 0..<20 where !(next.exists && next.isHittable) { reading.swipeUp() }
        capture("Story-End", app)
        next.tap()
        // The next one that opens in the app, whoever published it.
        let other = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label CONTAINS %@", "Summer Signal"), object: app.staticTexts["news-reader-title"])
        XCTAssertEqual(XCTWaiter.wait(for: [other], timeout: 10), .completed)
        app.buttons["news-reader-close"].tap()

        // Older stories come by themselves at the end of the list.
        select("Latest", app)
        let list = app.scrollViews["news-list"]
        for _ in 0..<30 where !app.buttons["news-story-harbor-nights-part-34"].exists { list.swipeUp(velocity: .fast) }
        XCTAssertTrue(app.buttons["news-story-harbor-nights-part-34"].waitForExistence(timeout: 5))
        capture("Older-Stories", app)
    }
    /// Publishers with a feed of headlines open in the same page, with their whole text, pictures and videos.
    @MainActor func testOtherPublishersStoriesOpenInTheReader() {
        let app = launch()
        waitForCount(7, app)
        func words(_ text: String) -> XCUIElement { app.textViews.matching(NSPredicate(format: "value CONTAINS %@", text)).firstMatch }
        let trailer = app.buttons["news-story-summer-trailer"]
        reveal(trailer, in: app); trailer.tap()
        XCTAssertTrue(words("Every word of the signal").waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["news-reader-title"].exists)
        capture("Crunchyroll-Story", app)
        let video = app.buttons["news-reader-video"]
        for _ in 0..<4 where !(video.exists && video.isHittable) { app.scrollViews["news-reader"].swipeUp(velocity: .slow) }
        XCTAssertTrue(video.label.contains("YouTube"), video.label)
        app.buttons["news-reader-close"].tap()
        let manga = app.buttons["news-story-lantern-manga"]
        reveal(manga, in: app); manga.tap()
        XCTAssertTrue(words("The last lantern").waitForExistence(timeout: 10))
        XCTAssertFalse(video.exists)
        capture("AnimeCorner-Story", app)
        app.buttons["news-reader-text"].tap()
        XCTAssertTrue(app.buttons["news-paper-sepia"].waitForExistence(timeout: 10))
        app.buttons["news-text-done"].tap()
        app.buttons["news-reader-close"].tap()
        XCTAssertTrue(manga.waitForExistence(timeout: 10))
    }
    /// With only the adult publisher on, Home shows its stories too, and News can show nothing else.
    @MainActor func testHomeAndNewsCanShowOnlyTheAdultPublisher() {
        let app = launch(adult: true)
        waitForCount(37, app)
        app.buttons["news-sources"].tap()
        let only = app.buttons["news-only-adult"]
        XCTAssertTrue(only.waitForExistence(timeout: 10)); only.tap()
        XCTAssertTrue(app.buttons["news-publisher-crunchyroll"].waitForNonExistence(timeout: 5))
        capture("Only-Adult-Menu", app)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.97)).tap()
        waitForCount(30, app)
        app.navigationBars["Anime News"].buttons.firstMatch.tap()
        XCTAssertTrue(app.buttons["home-customize"].waitForExistence(timeout: 20))
        let story = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'home-news-story-'")).firstMatch
        app.revealInContent(story)
        XCTAssertTrue(story.label.contains("Harbor Nights"), story.label)
        capture("Home-Adult-Headlines", app)
        story.tap()
        XCTAssertTrue(app.staticTexts["news-reader-title"].waitForExistence(timeout: 10), "Its stories open in the app from Home too")
        app.buttons["news-reader-close"].tap()
    }
    @MainActor private func reveal(_ item: XCUIElement, in app: XCUIApplication, upward: Bool = true) {
        // These journeys only use the News feed and its own preferences form.
        // Target that surface directly instead of scanning unrelated app sheets
        // or requiring a container (rather than its button) to be tappable.
        for _ in 0..<8 {
            if item.exists && item.isHittable { return }
            let preferences = app.navigationBars["Customize News"].exists
            let scroll = preferences ? app.collectionViews.firstMatch : app.scrollViews["news-list"]
            let surface: XCUIElement = scroll.exists ? scroll : app
            let bounds = surface.frame
            let backwards = item.exists && item.frame.height > 0 ? item.frame.midY < bounds.midY : !upward
            let start = surface.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: backwards ? 0.35 : 0.75))
            let end = surface.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: backwards ? 0.70 : 0.40))
            start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.05)
        }
        XCTAssertTrue(item.isHittable, "Could not reveal \(item.identifier)")
    }
    @MainActor private func launch(keep: Bool = false, partial: Bool = false, series: Bool = false, adult: Bool = false) -> XCUIApplication {
        continueAfterFailure = false; XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["--ui-phase2-preview", "--ui-reset-content-preferences", "--ui-catalog-loading-preview", "--ui-news-preview"]
        if keep { app.launchArguments.append("--ui-news-keep-state") }
        if adult { app.launchArguments.append("--ui-adult-content") }
        if partial { app.launchArguments.append("--ui-news-partial") }
        if series { app.launchArguments.append("--ui-news-series-preview") }
        app.launch()
        XCTAssertTrue(app.waitForExplore(timeout: 20))
        let news = app.appTab("News")
        XCTAssertTrue(news.waitForExistence(timeout: 20)); news.tap()
        XCTAssertTrue(app.segmentedControls["news-collections"].waitForExistence(timeout: 30))
        return app
    }
    @MainActor private func select(_ title: String, _ app: XCUIApplication) {
        let button = app.segmentedControls["news-collections"].buttons[title]
        reveal(button, in: app, upward: false)
        button.tap()
    }
    @MainActor private func openPreferences(_ app: XCUIApplication) {
        app.buttons["news-sources"].tap()
        let button = app.buttons["news-customize"]
        XCTAssertTrue(button.waitForExistence(timeout: 5)); button.tap()
        XCTAssertTrue(app.navigationBars["Customize News"].waitForExistence(timeout: 10))
    }
    @MainActor private func toggle(_ row: XCUIElement, to value: String, _ app: XCUIApplication) {
        reveal(row, in: app)
        let control = row.descendants(matching: .switch).allElementsBoundByIndex.last ?? row
        control.tap()
        let changed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", value), object: row)
        XCTAssertEqual(XCTWaiter.wait(for: [changed], timeout: 5), .completed)
    }
    @MainActor private func waitForCount(_ count: Int, _ app: XCUIApplication) {
        let result = app.staticTexts["news-results-count"]
        let expected = "\(count) \(count == 1 ? "story" : "stories")"
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == true AND label BEGINSWITH %@", expected), object: result)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 20), .completed)
    }
    @MainActor private func capture(_ title: String, _ app: XCUIApplication) {
        // Capture the actual display after the window-fit check. Cropped app
        // screenshots can retain portrait coordinates after iPad rotation.
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = "News-\(UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone")-\(title)"
        shot.lifetime = .keepAlways; add(shot)
    }
}
