import XCTest
import UIKit

/// Launch arguments that open Saved Series unfiltered, on what is in no category. The filter and category a
/// person last used are remembered, so one test's choice would otherwise hide the
/// series the next test saved. Don't use them where a test changes that choice.
enum SavedSeriesView {
    static let everySeries = ["-savedSeries.filter", "All series"]
    static let everyCategory = ["-savedSeries.category", "none"]
}

extension XCUIApplication {
    /// Goes back until a tab's first page shows `root`. A slow simulator draws
    /// the tab late, so wait before each step; on the first page itself the
    /// bar's first button is the account button, not a way back.
    @MainActor func leavePages(until root: XCUIElement) {
        for _ in 0..<8 where !root.waitForExistence(timeout: 2) {
            let back = navigationBars.buttons.firstMatch
            guard back.exists, back.isHittable, back.identifier != "account-switcher" else { break }
            back.tap()
        }
    }
    @MainActor func openMangaExplore() { openExploreMedia(written: true) }
    /// One half of Explore, from the words at the top of its page.
    @MainActor func openExploreMedia(written: Bool) {
        appTab("Explore").tap()
        let choice = buttons[written ? "explore-media-written" : "explore-media-anime"]
        leavePages(until: choice)
        XCTAssertTrue(choice.waitForExistence(timeout: 15), debugDescription)
        if !choice.isSelected { choice.tap() }
    }
    /// My Library's Local section, at its root.
    @MainActor func openSavedSeries() {
        // Series pages hide the tab bar, so leave them first.
        var tab = appTab("My Library")
        for _ in 0..<4 where !(tab.exists && tab.isHittable) { returnToBrowsing(); tab = appTab("My Library") }
        tab.tap()
        openLibrarySection("Local")
    }

    // MARK: Explore's picture

    /// What opens a title on Explore's picture: its name on iPhone, whose two
    /// buttons watch and add, or iPad's own button.
    @MainActor func pictureTitle(_ id: Int) -> XCUIElement {
        guard Self.isPhone else { return buttons["featured-details-\(id)"] }
        return descendants(matching: .any).matching(identifier: "featured-title-\(id)").firstMatch
    }
    /// The title on the picture, whichever it is.
    @MainActor var anyPictureTitle: XCUIElement {
        guard Self.isPhone else { return buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'featured-details-'")).firstMatch }
        return descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'featured-title-'")).firstMatch
    }
    @MainActor func pictureID(_ title: XCUIElement) -> Int { Int(title.identifier.split(separator: "-").last ?? "") ?? 0 }

    // MARK: My Library

    /// iPhone shows My Library as shelves with a page for each list, and its
    /// options as plain rows. iPad has the wall of covers with a bar below.
    @MainActor static var isPhone: Bool { UIDevice.current.userInterfaceIdiom == .phone }
    /// The words over iPhone's shelves, or the button that starts iPad's bar.
    @MainActor var librarySection: XCUIElement { Self.isPhone ? segmentedControls["library-section"] : buttons["library-section"] }
    /// "Anime", "Manga & Novels" or "Local".
    @MainActor func openLibrarySection(_ title: String) {
        let menu = librarySection
        leavePages(until: menu)
        XCTAssertTrue(menu.waitForExistence(timeout: 15), debugDescription)
        if Self.isPhone {
            let choice = menu.buttons[title == "Manga & Novels" ? "Reading" : title]
            if !(choice.exists && choice.isHittable) { revealInContent(choice, upward: false) }
            if !choice.isSelected { choice.tap() }
            assertLibrarySection(title); return
        }
        if menu.value as? String == title { return }
        let ids = ["Anime": "anime", "Manga & Novels": "written", "Local": "saved"]
        menu.tap()
        let choice = buttons["library-section-" + (ids[title] ?? title)].firstMatch
        XCTAssertTrue(choice.waitForExistence(timeout: 10), debugDescription); choice.tap()
        assertLibrarySection(title)
    }
    @MainActor func assertLibrarySection(_ title: String, file: StaticString = #filePath, line: UInt = #line) {
        if Self.isPhone {
            let choice = librarySection.buttons[title == "Manga & Novels" ? "Reading" : title]
            let shown = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in choice.exists && choice.isSelected }, object: nil)
            XCTAssertEqual(XCTWaiter.wait(for: [shown], timeout: 40), .completed, "My Library isn't on \(title)\n" + debugDescription, file: file, line: line)
            return
        }
        let shown = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == true AND value == %@", title), object: buttons["library-section"])
        XCTAssertEqual(XCTWaiter.wait(for: [shown], timeout: 40), .completed, "My Library isn't on \(title)\n" + debugDescription, file: file, line: line)
    }
    /// One list, by its identifier such as "library-status-CURRENT": the page
    /// behind its shelf on iPhone, its word in the bar on iPad.
    @MainActor func openLibraryList(_ id: String) {
        let list = buttons[id].firstMatch
        if Self.isPhone {
            leavePages(until: librarySection)
            XCTAssertTrue(librarySection.exists, debugDescription)
            revealInContent(list); list.tap()
            XCTAssertTrue(librarySection.waitForNonExistence(timeout: 10), "\(id) has a page of its own\n" + debugDescription)
            XCTAssertTrue(searchFields.firstMatch.waitForExistence(timeout: 10), debugDescription)
        } else {
            XCTAssertTrue(list.waitForExistence(timeout: 10), debugDescription); list.tap()
            XCTAssertTrue(list.isSelected, debugDescription)
        }
    }
    /// The list the library opens on: iPhone's first shelf, iPad's chosen word.
    @MainActor func assertFirstLibraryList(_ id: String, file: StaticString = #filePath, line: UInt = #line) {
        let list = buttons[id].firstMatch
        XCTAssertTrue(list.waitForExistence(timeout: 15), debugDescription, file: file, line: line)
        guard Self.isPhone else { return XCTAssertTrue(list.isSelected, debugDescription, file: file, line: line) }
        let all = buttons.matching(NSPredicate(format: "label BEGINSWITH 'See all, '")).allElementsBoundByIndex
        let first = all.min { $0.frame.minY < $1.frame.minY }
        XCTAssertEqual(first?.identifier, id, debugDescription, file: file, line: line)
    }
    /// Covers or a list, and how many in a row, are for the page of one list on iPhone.
    @MainActor private func openFirstListOnPhone() {
        guard Self.isPhone, librarySection.exists else { return }
        let local = librarySection.buttons["Local"].isSelected
        // What a test saved without a category, where there is any.
        let loose = buttons["saved-category-none"].firstMatch
        let first = local && loose.waitForExistence(timeout: 5) ? loose : buttons.matching(NSPredicate(format: "label BEGINSWITH 'See all, '")).firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 15), debugDescription)
        openLibraryList(first.identifier)
    }
    /// Opens the controls behind the sliders button.
    @MainActor func openLibraryControls() {
        if buttons["library-controls-done"].exists { return }
        let button = buttons["library-controls"]
        XCTAssertTrue(button.waitForExistence(timeout: 15), debugDescription); button.tap()
        XCTAssertTrue(buttons["library-controls-done"].waitForExistence(timeout: 10), debugDescription)
    }
    @MainActor func closeLibraryControls() {
        let done = buttons["library-controls-done"]
        done.tap()
        XCTAssertTrue(done.waitForNonExistence(timeout: 10), debugDescription)
    }
    /// A button inside the controls, or the slider for a list's covers, scrolled into view.
    @MainActor @discardableResult func revealLibraryControl(_ id: String) -> XCUIElement {
        openLibraryControls()
        let control = (id == "library-list-size" ? sliders : buttons)[id].firstMatch, page = scrollViews["library-controls-page"]
        // Its middle has to be inside the page and below the sheet's fixed header, which
        // lies over the page: a choice under it counts as tappable, but the header takes the tap.
        let done = buttons["library-controls-done"]
        for _ in 0..<8 {
            let place = control.exists ? control.frame : .zero, bounds = page.frame
            let above = place.height > 0 && place.minY < done.frame.maxY + 8
            if place.height > 0, !above, place.midY < bounds.maxY - 12, control.isHittable { break }
            let start = page.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: above ? 0.24 : 0.62)), end = page.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: above ? 0.62 : 0.24))
            start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.05)
        }
        XCTAssertTrue(control.waitForExistence(timeout: 5), "Missing \(id)\n" + debugDescription)
        return control
    }
    /// Covers or a list, for the section being shown.
    @MainActor func chooseLibraryLayout(_ name: String) {
        openFirstListOnPhone()
        let change = revealLibraryControl("library-layout-switch")
        // The button names the other layout.
        if change.label != (name == "Grid" ? "Show as a list" : "Show covers") { change.tap() }
        closeLibraryControls()
    }
    @MainActor func assertLibraryLayout(_ name: String, file: StaticString = #filePath, line: UInt = #line) {
        let change = revealLibraryControl("library-layout-switch")
        XCTAssertEqual(change.label, name == "Grid" ? "Show as a list" : "Show covers", file: file, line: line)
        closeLibraryControls()
    }
    /// What My Library says about an anime's progress: a list row counts it and
    /// names the next episode, a cover says "8 of 26".
    @MainActor func assertLibraryProgress(_ mediaID: Int, watched: Int, of total: Int, layout: String, file: StaticString = #filePath, line: UInt = #line) {
        let label = buttons["library-entry-\(mediaID)"].label
        if layout == "List" {
            XCTAssertTrue(label.contains("Watched \(watched)/\(total)"), label, file: file, line: line)
            XCTAssertTrue(label.contains("Next: Ep \(watched + 1)"), label, file: file, line: line)
        } else { XCTAssertTrue(label.contains("\(watched) of \(total)"), label, file: file, line: line) }
    }
    /// How many covers stand in a row; 0 is Auto.
    @MainActor func chooseLibraryColumns(_ count: Int, scope: String = "library") {
        openFirstListOnPhone()
        let option = revealLibraryControl("\(scope)-column-option-\(count)")
        option.tap()
        XCTAssertTrue(option.isSelected, debugDescription)
        closeLibraryControls()
    }
    @MainActor func chooseLibraryOrder(_ name: String) {
        let option = revealLibraryControl("library-order-" + name)
        option.tap()
        XCTAssertTrue(option.isSelected, debugDescription)
        closeLibraryControls()
    }
    /// Turns the order around until it reads `direction`, such as "Z–A".
    @MainActor func chooseLibraryDirection(_ direction: String) {
        let button = revealLibraryControl("library-order-direction")
        if button.value as? String != direction { button.tap() }
        XCTAssertEqual(button.value as? String, direction)
        closeLibraryControls()
    }
    @MainActor func assertLibraryColumns(_ count: Int, scope: String = "library", file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(revealLibraryControl("\(scope)-column-option-\(count)").isSelected, debugDescription, file: file, line: line)
        closeLibraryControls()
    }
    @MainActor func assertLibraryOrder(_ name: String, direction: String? = nil, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(revealLibraryControl("library-order-" + name).isSelected, debugDescription, file: file, line: line)
        if let direction { XCTAssertEqual(buttons["library-order-direction"].value as? String, direction, file: file, line: line) }
        closeLibraryControls()
    }
    /// The search in My Library's bar, or the field over iPhone's shelves.
    @MainActor @discardableResult func openLibrarySearch(_ field: String = "library-search") -> XCUIElement {
        // A list's own page searches from its title bar.
        if Self.isPhone, !librarySection.exists, searchFields.firstMatch.waitForExistence(timeout: 5) { return searchFields.firstMatch }
        let search = textFields[field]
        if Self.isPhone, !(search.exists && search.isHittable) { revealInContent(search, upward: false) }
        if !search.exists {
            let open = buttons["library-search-open"]
            XCTAssertTrue(open.waitForExistence(timeout: 10), debugDescription); open.tap()
        }
        XCTAssertTrue(search.waitForExistence(timeout: 10), debugDescription)
        return search
    }

    // MARK: Layouts

    /// The shared layout control: Grid or List, a segmented picker.
    @MainActor func chooseLayout(_ name: String, in identifier: String = "discovery-layout") {
        if identifier == "discovery-layout" {
            let button = discoveryLayout
            XCTAssertTrue(button.waitForExistence(timeout: 10), "\(identifier) is missing")
            if button.value as? String != name { button.tap() }
            let shown = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", name), object: button)
            XCTAssertEqual(XCTWaiter.wait(for: [shown], timeout: 10), .completed)
            return
        }
        let control = segmentedControls[identifier]
        XCTAssertTrue(control.waitForExistence(timeout: 10), "\(identifier) is missing")
        let option = control.buttons[name]
        if !option.isSelected { option.tap() }
        XCTAssertTrue(option.isSelected)
    }
    /// An anime list's own switch is one button.
    @MainActor var discoveryLayout: XCUIElement { buttons["discovery-layout"] }
    /// Picks filters of an anime list on its Filters page, by the end of
    /// their identifiers, such as "genre-Action" or "status-RELEASING".
    @MainActor func pickAnimeFilters(_ names: [String]) {
        let open = buttons["anime-filters"]
        XCTAssertTrue(open.waitForExistence(timeout: 10)); open.tap()
        let page = scrollViews["anime-filters-page"], show = buttons["anime-filters-show"]
        XCTAssertTrue(page.waitForExistence(timeout: 10)); XCTAssertTrue(show.waitForExistence(timeout: 10))
        for name in names {
            let chip = buttons["anime-filter-" + name]
            XCTAssertTrue(chip.waitForExistence(timeout: 10), "\(name) is missing")
            for _ in 0..<12 where !chip.isHittable || chip.frame.maxY > show.frame.minY {
                let above = chip.frame.midY < page.frame.midY
                page.coordinate(withNormalizedOffset: CGVector(dx: 0.96, dy: above ? 0.35 : 0.65))
                    .press(forDuration: 0.05, thenDragTo: page.coordinate(withNormalizedOffset: CGVector(dx: 0.96, dy: above ? 0.65 : 0.35)),
                           withVelocity: .slow, thenHoldForDuration: 0.05)
            }
            chip.tap()
            let picked = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isSelected == true"), object: chip)
            XCTAssertEqual(XCTWaiter.wait(for: [picked], timeout: 10), .completed, "\(name) wasn't picked")
        }
        show.tap()
        XCTAssertTrue(show.waitForNonExistence(timeout: 10))
    }
    /// The anime list on screen shows this genre and nothing else is picked.
    @MainActor func assertAnimeGenre(_ name: String) {
        let open = buttons["anime-filters"]
        XCTAssertTrue(open.waitForExistence(timeout: 10))
        XCTAssertEqual(open.value as? String, "None"); open.tap()
        let chip = buttons["anime-filter-genre-" + name], show = buttons["anime-filters-show"]
        XCTAssertTrue(chip.waitForExistence(timeout: 10)); XCTAssertTrue(chip.isSelected, "The opened page must apply the tapped genre, not retain old filters")
        show.tap(); XCTAssertTrue(show.waitForNonExistence(timeout: 10))
    }
    @MainActor func showsLayout(_ name: String, in identifier: String = "discovery-layout") -> Bool {
        if identifier == "discovery-layout" { return discoveryLayout.value as? String == name }
        return segmentedControls[identifier].buttons[name].isSelected
    }
    /// The titles-per-row button beside it, shown only for the grid.
    @MainActor func chooseColumns(_ count: Int, in identifier: String = "discovery-columns") {
        if identifier == "discovery-columns" {
            // Anime lists keep it in "…".
            let options = buttons["discovery-options"]
            XCTAssertTrue(options.waitForExistence(timeout: 10)); options.tap()
            tapMenuItem("Covers across"); tapMenuItem("\(count) across")
            _ = buttons["\(count) across"].waitForNonExistence(timeout: 10)
            return
        }
        let menu = buttons[identifier]
        XCTAssertTrue(menu.waitForExistence(timeout: 10), "\(identifier) is missing")
        menu.tap()
        let scope = identifier.hasSuffix("-columns") ? String(identifier.dropLast("-columns".count)) : identifier
        let option = buttons["\(scope)-column-option-\(count)"]
        XCTAssertTrue(option.waitForExistence(timeout: 10)); option.tap()
        let closed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: option)
        _ = XCTWaiter.wait(for: [closed], timeout: 10)
        XCTAssertTrue(menu.label.contains("\(count) per row"), menu.label)
    }
    @MainActor func openMangaCollection(_ collection: String) {
        // Saved series moved from Explore to My Library.
        if collection == "saved" { openSavedSeries(); return }
        openMangaExplore()
        let tile = buttons["explore-reading-" + collection]
        revealInContent(tile)
        XCTAssertTrue(tile.waitForExistence(timeout: 15)); tile.tap()
        // iPhone's Sources page has no tabs. iPad's opens on the tab used last, also by an earlier test.
        if Self.isPhone { return }
        let sources = segmentedControls["manga-sources-tab"].buttons["Sources"]
        if collection == "sources", sources.waitForExistence(timeout: 10), !sources.isSelected { sources.tap() }
    }
    /// The button that opens an installed source. On iPhone it is on the source's card.
    @MainActor func mangaSource(_ id: String) -> XCUIElement {
        guard Self.isPhone else { return buttons["manga-source-" + id] }
        let open = buttons.matching(NSPredicate(format: "identifier IN %@", ["manga-source-" + id, "my-source-list-" + id])).firstMatch
        if open.exists { return open }
        let row = buttons["manga-installed-eu.kanade.tachiyomi.extension.en.webtoonpreview"]
        XCTAssertTrue(row.waitForExistence(timeout: 30), debugDescription)
        row.tap()
        // A slow Mac can lose the first tap.
        if !open.waitForExistence(timeout: 10), row.isHittable { row.tap() }
        return open
    }
    @MainActor func openReadingHistory() {
        openMangaCollection("saved")
        revealLibraryControl("saved-series-history").tap()
        XCTAssertTrue(navigationBars["Reading history"].waitForExistence(timeout: 10), debugDescription)
    }
    @MainActor func openAnimeActions() {
        let options = buttons["detail-options"]
        XCTAssertTrue(options.waitForExistence(timeout: 45)); options.tap()
        XCTAssertTrue(buttons["watch-in-vidhub"].waitForExistence(timeout: 10))
    }
    @MainActor func dismissAnimeActions() {
        coordinate(withNormalizedOffset: CGVector(dx: 0.05, dy: 0.40)).tap()
    }
    @MainActor func openLibraryActions(_ mediaID: Int) {
        let entry = buttons["library-entry-\(mediaID)"]
        XCTAssertTrue(entry.waitForExistence(timeout: 45)); revealInContent(entry)
        entry.press(forDuration: 1.1)
        // While a slow Mac is still loading the covers, a press can be missed, or
        // count as a tap and open the series. The covers have settled by now.
        if !buttons["library-watch-\(mediaID)"].waitForExistence(timeout: 10) {
            if buttons["detail-options"].exists { returnToBrowsing(); XCTAssertTrue(entry.waitForExistence(timeout: 15), debugDescription) }
            if entry.isHittable { entry.press(forDuration: 1.5) }
        }
        XCTAssertTrue(buttons["library-watch-\(mediaID)"].waitForExistence(timeout: 10), debugDescription)
    }
    @MainActor func watchLibraryEntry(_ mediaID: Int) {
        openLibraryActions(mediaID)
        buttons["library-watch-\(mediaID)"].tap()
    }
    @MainActor func chooseAiringLayout(_ title: String) {
        let options = buttons["schedule-airing-layout"]
        XCTAssertTrue(options.waitForExistence(timeout: 15)); revealInContent(options, upward: false)
        options.tap(); buttons[title].firstMatch.tap()
    }
    /// Explore is on screen: its options button is in every Explore
    /// design's header.
    @MainActor private func openExploreTab() {
        if buttons["explore-customize"].waitForExistence(timeout: 5) { return }
        // While the app starts, only its launch screen may be there.
        if UIDevice.current.userInterfaceIdiom == .phone { _ = tabBars.buttons["Explore"].waitForExistence(timeout: 20) }
        else {
            // iPad: the sidebar's row, or the tab bar beside a split view.
            _ = descendants(matching: .any).matching(NSPredicate(format: "identifier == 'sidebar-tab-explore' OR (elementType == %d AND label == 'Explore')",
                XCUIElement.ElementType.button.rawValue)).firstMatch.waitForExistence(timeout: 20)
        }
        appTab("Explore").tap()
    }
    @MainActor func waitForExplore(timeout: TimeInterval = 15) -> Bool {
        // A launch without preview flags opens on the last tab used, or Home.
        openExploreTab()
        return buttons["explore-customize"].waitForExistence(timeout: timeout)
    }
    /// Opens the floating catalog search or the Manga toolbar search.
    @MainActor func openExploreSearch() {
        let unified = buttons["unified-explore-search"]
        if unified.exists && unified.isHittable { unified.tap(); return }
        let search = buttons["explore-search"]
        XCTAssertTrue(search.waitForExistence(timeout: 10)); search.tap()
    }
    /// The field of the search for manga, novels and everything.
    @MainActor var storySearchField: XCUIElement { textFields["story-search-field"] }
    /// Moves an open search to "Anime", "Manga & novels" or "Everything".
    @MainActor func chooseSearchPlace(_ id: String) {
        let place = buttons["search-place"]
        XCTAssertTrue(place.waitForExistence(timeout: 10), debugDescription); place.tap()
        let choice = buttons["search-place-" + id]
        XCTAssertTrue(choice.waitForExistence(timeout: 10), debugDescription); choice.tap()
    }
    /// One part of a search's results: "All", "Anime", "Manga", "Novels" or "Sources".
    @MainActor func searchPart(_ title: String) -> XCUIElement { segmentedControls.buttons[title].firstMatch }
    @MainActor func chooseSearchPart(_ title: String, file: StaticString = #filePath, line: UInt = #line) {
        let part = searchPart(title)
        XCTAssertTrue(part.waitForExistence(timeout: 10), debugDescription, file: file, line: line); part.tap()
        let selected = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isSelected == true"), object: part)
        XCTAssertEqual(XCTWaiter.wait(for: [selected], timeout: 10), .completed, "\(title) wasn't selected", file: file, line: line)
    }
    /// The search through every catalog, from Explore. Each part of Explore
    /// opens its own; the page's title leads here.
    @MainActor func openStorySearch() {
        openExploreSearch()
        chooseSearchPlace("catalogs")
        XCTAssertTrue(storySearchField.waitForExistence(timeout: 10), debugDescription)
    }
    /// Anime's full catalog search: the anime page's own button, or "Anime" in
    /// the other search's title. Its results are "discovery-entry-<id>" under
    /// the shared "discovery-layout" control.
    @MainActor func openAnimeCatalogSearch() {
        openExploreSearch()
        let field = textFields["discovery-search"]
        if field.waitForExistence(timeout: 12) { return }
        if storySearchField.exists { chooseSearchPlace("anime") } else {
            // Recorded by name so a run shows whether the first tap was lost.
            XCTContext.runActivity(named: "Explore search needed a second tap") { _ in
                let unified = buttons["unified-explore-search"]
                if unified.exists && unified.isHittable { unified.tap() }
            }
        }
        XCTAssertTrue(field.waitForExistence(timeout: 15), "Anime search did not open\n" + debugDescription)
    }
    /// Explore's header opens one sheet of options. What a row there names opens
    /// once the sheet has closed. Browse pages retain their normal toolbar actions.
    @MainActor func openExploreControl(_ id: String) {
        if buttons[id].exists && buttons[id].isHittable { buttons[id].tap(); return }
        // An opened anime list has its own "…". (`isHittable` can say no although it answers.)
        let list = buttons["discovery-options"]
        if id == "explore-display-options", list.exists { list.tap(); tapMenuItem("Display options"); return }
        // A launch without preview flags opens on the last tab used.
        openExploreTab()
        let options = buttons["explore-customize"]
        XCTAssertTrue(options.waitForExistence(timeout: 15))
        // The first screen can still be fading in on a slow Mac.
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in options.exists && options.isHittable }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 15), .completed, "Explore's options can't be tapped\n" + debugDescription)
        // Display, dub and season options belong to the anime catalog.
        let animeOnly = ["explore-display-options", "explore-dub-filter-toolbar"]
        let media = buttons["explore-media-anime"]
        if animeOnly.contains(id), media.exists, !media.isSelected {
            media.tap()
            let anime = XCTNSPredicateExpectation(predicate: NSPredicate(format: "selected == true"), object: media)
            XCTAssertEqual(XCTWaiter.wait(for: [anime], timeout: 10), .completed)
            if buttons[id].exists && buttons[id].isHittable { buttons[id].tap(); return }
        }
        openExploreOptions()
        let row = buttons[id]
        revealInContent(row); row.tap()
    }
    /// The sheet with everything about the Explore page that is showing.
    @MainActor func openExploreOptions() {
        let options = buttons["explore-customize"], done = buttons["explore-options-done"]
        XCTAssertTrue(options.waitForExistence(timeout: 15), debugDescription); options.tap()
        XCTAssertTrue(done.waitForExistence(timeout: 10), debugDescription)
    }
    @MainActor func closeExploreOptions() {
        let done = buttons["explore-options-done"]
        done.tap()
        let closed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: done)
        XCTAssertEqual(XCTWaiter.wait(for: [closed], timeout: 10), .completed, debugDescription)
    }
    /// Picks a choice of one of the options that are menus, then closes the sheet.
    @MainActor func chooseExploreOption(_ id: String, _ choice: String) {
        openExploreOptions()
        let picker = descendants(matching: .any).matching(identifier: id).firstMatch
        XCTAssertTrue(picker.waitForExistence(timeout: 10), debugDescription)
        pickChoice(picker, choice); closeExploreOptions()
    }
    /// Picks a choice of a row in Explore options or Edit Home, which then names it.
    /// A Mac that stalls can lose the tap, so it's repeated once.
    @MainActor func pickChoice(_ row: XCUIElement, _ choice: String) {
        openChoices(row, choice); tapMenuItem(choice)
        let picked = NSPredicate(format: "label CONTAINS %@", choice)
        if XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: picked, object: row)], timeout: 15) == .completed { return }
        // Only when the menu is still open: a Mac can also just be late to say what was picked.
        if row.label.contains(choice) { return }
        tapMenuItem(choice)
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: picked, object: row)], timeout: 10), .completed,
                       "\(choice) wasn't picked\n" + debugDescription)
    }
    /// Unfolds the choices of a row in Explore options or Edit Home.
    @MainActor func openChoices(_ row: XCUIElement, _ choice: String) {
        row.tap()
        let item = buttons.matching(NSPredicate(format: "label == %@", choice)).firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 10), debugDescription)
        let page = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        page.name = "Choices"; page.lifetime = .keepAlways
        XCTContext.runActivity(named: "The choices") { $0.add(page) }
        if !item.isHittable { revealInContent(item) }
    }
    /// MangaBaka's search with filters: See all under the most popular list.
    @MainActor func openReadingSearch() {
        let popular = buttons["explore-list-popular"], all = buttons["explore-list-link"]
        revealInContent(popular); popular.tap()
        revealInContent(all); all.tap()
    }
    /// Every feed: a hold on + in For you.
    @MainActor func openFeedManager() {
        let add = buttons["explore-new-feed"]
        revealInContent(add); add.press(forDuration: 1.2); tapMenuItem("All feeds")
    }
    /// The series page's Info tab, called More Info outside the Classic design.
    @MainActor func openAnimeInfo() {
        let info = descendants(matching: .any).matching(identifier: "anime-detail-tabs").firstMatch.buttons.matching(NSPredicate(format: "label IN %@", ["More Info", "Info"])).firstMatch
        XCTAssertTrue(info.waitForExistence(timeout: 15), debugDescription)
        if !info.isSelected { revealInContent(info); info.tap() }
    }
    /// An item of the open menu. The page behind it can hold a button with the
    /// same name, which the menu covers.
    @MainActor func tapMenuItem(_ label: String, file: StaticString = #filePath, line: UInt = #line) {
        let items = buttons.matching(NSPredicate(format: "label == %@", label))
        XCTAssertTrue(items.firstMatch.waitForExistence(timeout: 10), debugDescription, file: file, line: line)
        for _ in 0..<5 {
            if let item = items.allElementsBoundByIndex.first(where: { $0.isHittable }) { item.tap(); return }
            Thread.sleep(forTimeInterval: 0.5)
        }
        XCTFail("No menu item \(label)\n" + debugDescription, file: file, line: line)
    }
    /// From the very edge and slowly, like a thumb: a fast drag that starts further in isn't an edge swipe.
    @MainActor func swipeFromTheEdge() {
        let origin = coordinate(withNormalizedOffset: .zero)
        origin.withOffset(CGVector(dx: 1, dy: frame.height * 0.5))
            .press(forDuration: 0.1, thenDragTo: origin.withOffset(CGVector(dx: frame.width * 0.8, dy: frame.height * 0.5)),
                   withVelocity: .slow, thenHoldForDuration: 0.1)
    }
    /// Settings from My Library's controls.
    @MainActor func openLibrarySettings() {
        revealLibraryControl("library-settings").tap()
        XCTAssertTrue(navigationBars["Settings"].waitForExistence(timeout: 10), debugDescription)
    }
    /// Back through any pages and an open search, then Done. iPhone has it on the
    /// first page, iPad over the page beside the list.
    @MainActor func closeSettings() {
        for _ in 0..<5 {
            let done = buttons["settings-done"].firstMatch
            if done.exists && done.isHittable { done.tap(); return }
            let cancel = buttons["Cancel"].firstMatch
            if navigationBars["Settings"].exists && cancel.exists && cancel.isHittable { cancel.tap() } else { leaveSettingsPage() }
            _ = done.waitForExistence(timeout: 2)
        }
        XCTFail("Could not close Settings\n" + debugDescription)
    }
    /// Back once. A page beside iPad's list has nothing to go back to.
    @MainActor func leaveSettingsPage() {
        let names = ["Settings", "Back"] + Self.settingsPages
        let back = navigationBars.buttons.matching(NSPredicate(format: "identifier == 'BackButton' OR label IN %@", names))
        back.allElementsBoundByIndex.last { $0.isHittable }?.tap()
    }
    @MainActor private static let settingsPages = ["Accounts", "Look", "Video sources", "Video player", "Reader", "Home and Explore", "My Library",
                                                   "Ratings and discussions", "Sync and backup", "Downloads and storage", "About"]
    @MainActor func revealSettingsDestination(_ id: String) {
        let parents = [
            "settings-video-sources": ["playback-settings", "seanime-settings", "settings-torbox", "settings-safari-vidhub", "settings-cloudstream"],
            "settings-personalization": ["settings-ipad-layout", "settings-grid-density", "settings-series-appearance", "settings-page-designs"],
            "settings-discovery": ["settings-home-sections", "settings-explore-design", "settings-bottom-tabs"],
            "settings-device-sync": ["settings-library-import", "settings-library-export"],
            "settings-storage": ["settings-downloads", "settings-downloads-help"],
            "settings-accounts": ["settings-account", "settings-account-switcher", "settings-mangabaka-account"],
            "settings-about": ["settings-reset-app", "settings-update-check"]
        ]
        let parent = parents.first { $0.value.contains(id) }?.key
        if buttons[id].exists { return }
        let rows = buttons.matching(NSPredicate(format: "identifier IN %@", Self.settingsRows))
        for _ in 0..<3 where !rows.firstMatch.exists { leaveSettingsPage(); _ = rows.firstMatch.waitForExistence(timeout: 2) }
        // The list only holds the rows near the screen, so go the way the row is.
        let target = parent ?? id, order = Self.settingsRows
        let shown = rows.allElementsBoundByIndex.compactMap { order.firstIndex(of: $0.identifier) }
        guard let place = order.firstIndex(of: target) else { return }
        revealInContent(buttons[target], upward: place > (shown.min() ?? 0))
        if parent != nil { buttons[target].tap(); _ = buttons[id].waitForExistence(timeout: 5) }
    }
    /// The first page's rows, top to bottom.
    @MainActor private static let settingsRows = ["settings-accounts", "settings-personalization", "settings-app-icon", "settings-video-sources", "settings-player", "settings-manga-extensions",
                                                  "settings-reader", "settings-discovery", "settings-library", "settings-browsing", "settings-device-sync",
                                                  "settings-storage", "settings-language", "settings-setup-guide", "settings-about"]
    /// iPad's adaptive tabs may be represented as a top bar or sidebar rather
    /// than the phone's bottom tab bar. Keep feature assertions in both modes.
    @MainActor func appTab(_ title: String) -> XCUIElement {
        // Legacy feature journeys now enter through Home's permanent links.
        // Calendar and Airing Now have separate Home destinations.
        if title == "Schedule" || title == "Airing Now" || title == "News" {
            let home = appTab("Home")
            if home.waitForExistence(timeout: 10) { home.tap() }
            // Quick access names each shortcut; an older layout's tile is found by its label.
            let id = title == "Schedule" ? "home-open-schedule" : (title == "Airing Now" ? "home-open-catchUp" : "home-open-news")
            let label = title == "Schedule" ? "Calendar," : title + ","
            let action = buttons.matching(NSPredicate(format: "identifier == %@ OR (identifier BEGINSWITH 'home-widget-' AND label BEGINSWITH %@)", id, label)).firstMatch
            for _ in 0..<8 {
                if action.exists && action.isHittable { return action }
                let back = navigationBars.buttons.matching(NSPredicate(format: "label IN %@", ["Home", "Back", "Anime News", "Headlines", "Schedule", "Weekly schedule", "Airing now"])).firstMatch
                if back.exists && back.isHittable { back.tap() }
                else if scrollViews["home-dashboard"].exists { scrollViews["home-dashboard"].swipeDown() }
                else { break }
            }
            return action
        }
        let ids = ["Home": "home", "Explore": "explore", "My Library": "library", "Manga": "manga", "Schedule": "schedule", "News": "news"]
        if let id = ids[title] {
            let sidebar = descendants(matching: .any).matching(identifier: "sidebar-tab-" + id).firstMatch
            // A sheet that is still closing hides the iPad sidebar for a moment.
            if UIDevice.current.userInterfaceIdiom == .pad { _ = sidebar.waitForExistence(timeout: 3) }
            if sidebar.exists && sidebar.isHittable { return sidebar }
        }
        // The sidebar's row, before a page's own back button with the same name.
        let row = descendants(matching: .any).matching(identifier: "companion-sidebar").firstMatch.staticTexts[title].firstMatch
        if row.exists && row.isHittable { return row }
        let tab = tabBars.buttons[title].firstMatch
        if tab.exists && tab.isHittable { return tab }
        let button = buttons.matching(NSPredicate(format: "label == %@", title)).firstMatch
        if button.exists { return button }
        // While the app starts nothing is there yet: hand back the tab itself, or
        // the row in iPad's sidebar, for the test to wait for.
        if UIDevice.current.userInterfaceIdiom == .phone { return tab }
        guard let id = ids[title] else { return staticTexts[title].firstMatch }
        return descendants(matching: .any).matching(NSPredicate(format: "identifier == %@ OR (elementType == %d AND label == %@)",
            "sidebar-tab-" + id, XCUIElement.ElementType.button.rawValue, title)).firstMatch
    }

    @MainActor var browseSurface: XCUIElement {
        for id in ["community-native-reader", "community-feed", "home-dashboard", "library-controls-page", "combined-library", "mangabaka-library", "manga-library", "unified-search", "unified-explore-discover", "unified-explore-posterGrid", "discovery-scroll", "library-scroll", "explore-scroll", "manga-explore-scroll", "downloads-page", "schedule-airing-scroll", "news-list"] {
            let scroll = scrollViews[id]
            if scroll.exists { return scroll }
        }
        for id in ["library-controls-page", "my-sources-installed", "my-sources-add", "my-sources-health"] {
            let list = collectionViews[id]
            if list.exists { return list }
        }
        return self
    }

    @MainActor var contentSurface: XCUIElement {
        // Settings first: on a slow Mac everything below takes half a minute to rule out.
        if navigationBars.matching(NSPredicate(format: "identifier IN %@", ["Settings"] + Self.settingsPages.filter { $0 != "My Library" })).firstMatch.exists { return self }
        if navigationBars["Customize News"].exists { return self }
        let news = scrollViews["news-list"]
        if news.exists && news.isHittable { return news }
        let picker = scrollViews["stream-picker-scroll"].firstMatch
        if picker.exists && picker.isHittable { return picker }
        if descendants(matching: .any).matching(identifier: "torbox-webdav-list").firstMatch.exists { return self }
        // Explore's options are a sheet over Explore.
        let exploring = descendants(matching: .any).matching(identifier: "explore-edit-sheet").firstMatch
        if exploring.exists && exploring.isHittable { return exploring }
        // Edit Home and a widget's settings are a sheet over Home.
        let editing = descendants(matching: .any).matching(identifier: "home-edit-sheet").firstMatch
        if editing.exists && editing.isHittable { return editing }
        if buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'home-style-'")).firstMatch.exists { return self }
        // A sheet sits over the browse/detail panes; drag its form, not the
        // retained view underneath. The screen center is inside these sheets.
        // One query for all of them: asking for each in turn took over half a minute.
        let sheets = ["Sources & playback", "Look", "Video sources", "Home and Explore", "Ratings and discussions", "Sync and backup", "Downloads and storage", "About", "Content preferences", "Reader", "Grid density", "Customize Home", "Saved views", "Accounts", "MangaBaka account", "Customize News", "Display options", "Dub filters", "Settings", "Watch in VidHub", "Find streams", "Source options", "Playback help", "Release information", "Edit AniList tracking", "Stremio add-ons", "Browse add-ons", "Review add-on", "Installed catalogs", "Exact video ID", "Add-on sources", "Subtitles", "Seanime extensions", "Torrent extensions", "TorBox", "AniList account", "Video player", "Compatibility & privacy", "Review Seanime extension", "Seanime sources", "TorBox playback", "Configure provider"]
        if navigationBars.matching(NSPredicate(format: "identifier IN %@", sheets)).firstMatch.exists {
            return self
        }
        if navigationBars["iPhone & iPad view"].exists { return self }
        let detail = scrollViews["anime-detail-scroll"]
        return detail.exists ? detail : browseSurface
    }

    /// The match furthest right: the detail column's, when both iPad columns have one.
    @MainActor func trailingmost(_ query: XCUIElementQuery) -> XCUIElement {
        let found = query.allElementsBoundByIndex
        return found.max { $0.frame.minX < $1.frame.minX } ?? query.firstMatch
    }

    @MainActor func returnToBrowsing() {
        let back = buttons["back-to-browsing"]
        if back.exists { back.tap(); return }
        // The iPad sidebar's bar comes first; its button shows or hides the sidebar.
        let system = navigationBars.buttons["BackButton"]
        if system.exists && system.isHittable { system.tap(); return }
        navigationBars.buttons.matching(NSPredicate(format: "identifier != 'ToggleSidebar'")).firstMatch.tap()
    }

    /// The episode Find streams looks for.
    @MainActor func assertPlaybackEpisode(_ number: Int, _ message: String = "", file: StaticString = #filePath, line: UInt = #line) {
        let bar = buttons["playback-episode"]
        XCTAssertTrue(bar.waitForExistence(timeout: 30), message + "\n" + debugDescription, file: file, line: line)
        let shown = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", "Episode \(number)"), object: bar)
        XCTAssertEqual(XCTWaiter.wait(for: [shown], timeout: 15), .completed, "\(message) \(bar.label)", file: file, line: line)
    }
    /// Opens the list of episodes and taps one of them.
    @MainActor func choosePlaybackEpisode(_ number: Int, file: StaticString = #filePath, line: UInt = #line) {
        let bar = buttons["playback-episode"], choice = buttons["playback-episode-\(number)"]
        XCTAssertTrue(bar.waitForExistence(timeout: 30), file: file, line: line)
        if !choice.exists { revealInContent(bar, upward: false); bar.tap() }
        XCTAssertTrue(choice.waitForExistence(timeout: 15), "The list shows episode \(number)\n" + debugDescription, file: file, line: line)
        // A long list opens at the episode that is on and scrolls in place, so another one can stand behind the line above it.
        let typed = textFields["playback-episode-number"]
        if typed.exists {
            let top = bar.frame.maxY + 22, bottom = typed.frame.minY - 12, middle = coordinate(withNormalizedOffset: .zero)
            for _ in 0..<8 {
                let y = choice.frame.midY
                if y > top + 6, y < bottom - 6 { break }
                let from = middle.withOffset(CGVector(dx: bar.frame.midX, dy: (top + bottom) / 2))
                from.press(forDuration: 0.05, thenDragTo: from.withOffset(CGVector(dx: 0, dy: y <= top + 6 ? 90 : -90)), withVelocity: .slow, thenHoldForDuration: 0.1)
            }
        }
        choice.tap()
        XCTAssertTrue(choice.waitForNonExistence(timeout: 15), "The list closes after a pick\n" + debugDescription, file: file, line: line)
        assertPlaybackEpisode(number, file: file, line: line)
    }
    /// Picks from one of the small menus over the streams, or from the three dots on top.
    @MainActor func chooseInStreamMenu(_ menu: String, _ option: String, file: StaticString = #filePath, line: UInt = #line) {
        let opener = buttons[menu]
        XCTAssertTrue(opener.waitForExistence(timeout: 30), "\(menu) is there\n" + debugDescription, file: file, line: line)
        if menu != "stream-picker-options" { revealInContent(opener) }
        opener.tap()
        let choice = buttons[option].firstMatch
        XCTAssertTrue(choice.waitForExistence(timeout: 15), "\(option) is in \(menu)\n" + debugDescription, file: file, line: line)
        choice.tap()
        XCTAssertTrue(choice.waitForNonExistence(timeout: 15), "The menu closes\n" + debugDescription, file: file, line: line)
    }

    /// Saves from the category sheet, uncategorized unless categories were ticked.
    @MainActor func confirmSave() {
        let confirm = buttons["save-series-confirm"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 15), "Saving asks for categories\n" + debugDescription)
        confirm.tap()
        XCTAssertTrue(confirm.waitForNonExistence(timeout: 10))
    }
    /// Where the person stopped, as the series bar's Read button says it.
    @MainActor func readingPlace(file: StaticString = #filePath, line: UInt = #line) -> String {
        let read = buttons["manga-read"]
        let known = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == true AND value CONTAINS 'Chapter'"), object: read)
        XCTAssertEqual(XCTWaiter.wait(for: [known], timeout: 15), .completed, "No reading place\n" + debugDescription, file: file, line: line)
        return read.value as? String ?? ""
    }
    /// One tap on a series' source control opens the sources sheet.
    @MainActor func openSourcesSheet() {
        let menu = buttons["manga-source-menu"]
        XCTAssertTrue(menu.waitForExistence(timeout: 10), debugDescription); menu.tap()
        XCTAssertTrue(navigationBars["Sources"].waitForExistence(timeout: 10), "One tap opens the sources sheet\n" + debugDescription)
    }
    /// The sources sheet opens half height; its lower rows are a swipe away.
    @MainActor @discardableResult func revealSourcesRow(_ id: String) -> XCUIElement {
        let row = buttons[id].firstMatch, sheet = navigationBars["Sources"]
        for _ in 0..<6 where !(row.exists && row.isHittable) {
            let start = sheet.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).withOffset(CGVector(dx: 0, dy: 260))
            start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -240)))
        }
        XCTAssertTrue(row.waitForExistence(timeout: 5), "Missing \(id)\n" + debugDescription)
        return row
    }
    /// Enlarges a series cover. It answers once its artwork is there.
    @MainActor func enlargeCover() {
        let cover = buttons["expand-anime-cover"]
        XCTAssertTrue(cover.waitForExistence(timeout: 35), debugDescription)
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == true AND hittable == true"), object: cover)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 20), .completed, debugDescription)
        cover.tap()
        XCTAssertTrue(buttons["Close enlarged image"].waitForExistence(timeout: 15), debugDescription)
    }
    /// Flips a labelled switch. The whole row is the switch, but only its thumb
    /// answers a tap, and on iPad the middle of the row does nothing.
    @MainActor func flip(_ toggle: XCUIElement, to value: String) {
        XCTAssertTrue(toggle.waitForExistence(timeout: 10), debugDescription)
        for attempt in 0..<3 where toggle.exists && toggle.value as? String != value {
            let thumb = toggle.switches.firstMatch
            if thumb.exists && thumb.isHittable { thumb.tap() }
            else if attempt == 0 { toggle.tap() }
            else { toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.94, dy: 0.5)).tap() }
            let done = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in toggle.exists && toggle.value as? String == value }, object: nil)
            if XCTWaiter.wait(for: [done], timeout: 5) == .completed { return }
        }
        XCTAssertTrue(toggle.exists && toggle.value as? String == value, "\(toggle) did not change to \(value)\n" + debugDescription)
    }
    /// Types into a field and waits until it holds the text: a slow Mac's
    /// keyboard can drop keys while it is still coming up.
    @MainActor func enter(_ text: String, into field: XCUIElement) {
        for _ in 0..<3 {
            field.tap()
            _ = keyboards.firstMatch.waitForExistence(timeout: 10)
            let old = field.value as? String ?? ""
            if !old.isEmpty, old != field.placeholderValue {
                field.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
                field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: old.count))
            }
            field.typeText(text)
            let typed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", text), object: field)
            if XCTWaiter.wait(for: [typed], timeout: 15) == .completed { return }
        }
        XCTAssertEqual(field.value as? String, text)
    }
    @MainActor func revealInContent(_ element: XCUIElement, upward: Bool = true) {
        // Finding the page and its bars takes up to half a minute on a busy Mac, and they don't change while it scrolls.
        var surface = contentSurface
        let bars = navigationBars.allElementsBoundByIndex.map(\.frame)
        // Edit Home and Explore's options have a title and Done of their own over their rows.
        let header: CGFloat = surface.exists && surface.identifier.hasSuffix("edit-sheet") ? 80 : 12
        for _ in 0..<24 {
            if !surface.exists { surface = contentSurface }
            let bounds = surface.frame
            let frame = element.exists ? element.frame : .zero
            // A row under a bar can't be tapped, and asking whether it can is an error too.
            let middle = CGPoint(x: frame.midX, y: frame.midY)
            let covered = frame.height > 0 && bars.contains { $0.contains(middle) } && !navigationBars.descendants(matching: .any)[element.identifier].exists
            // Asking whether something past the edge can be tapped is an error.
            if frame.midX > bounds.minX, frame.midX < bounds.maxX, frame.midY > bounds.minY + header,
               frame.midY < bounds.maxY - 35, !covered, element.isHittable { return }
            // The end of a row that scrolls sideways, such as Home's shortcuts.
            if element.exists, element.frame.height > 0, element.frame.midX >= bounds.maxX - 20,
               element.frame.midY > bounds.minY + 60, element.frame.midY < bounds.maxY - 60 {
                let y = element.frame.midY - bounds.minY, row = surface.coordinate(withNormalizedOffset: .zero)
                row.withOffset(CGVector(dx: bounds.width * 0.8, dy: y))
                    .press(forDuration: 0.05, thenDragTo: row.withOffset(CGVector(dx: bounds.width * 0.25, dy: y)), withVelocity: .slow, thenHoldForDuration: 0.05)
                continue
            }
            let backwards = element.exists && element.frame.height > 0 ? element.frame.midY < bounds.midY : !upward
            // A keyboard covers the lower half, where a drag would never reach the page.
            let typing = keyboards.firstMatch.exists
            let start = surface.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: backwards ? (typing ? 0.2 : 0.35) : (typing ? 0.42 : 0.75)))
            let end = surface.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: backwards ? (typing ? 0.42 : 0.70) : (typing ? 0.18 : 0.40)))
            start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.05)
        }
        // Asking something that isn't there for its identifier would hide the screen's own report.
        guard element.exists else { XCTFail("Could not find \(element)\n" + debugDescription); return }
        XCTAssertTrue(element.isHittable, "Could not reveal \(element.identifier)\n" + debugDescription)
    }
}
