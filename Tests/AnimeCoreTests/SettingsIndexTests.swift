import XCTest
@testable import AnimeCore

final class SettingsIndexTests: XCTestCase {
    func testTitlePlacementIsFoundByEveryWordPeopleUseForIt() {
        for query in ["cover", "grid", "card", "title", "Card titles", "overlay", "TITLE placement", "cov"] {
            let found = SettingsIndex.search(query).prefix(4).compactMap(\.anchor)
            XCTAssertTrue(found.contains(.cardTitles), "\(query): \(SettingsIndex.search(query).map(\.title))")
        }
    }

    func testNamesComeBeforeOtherWordsAndEveryWordMustMatch() {
        XCTAssertEqual(SettingsIndex.search("reader").allSatisfy { $0.page == .reader }, true)
        XCTAssertEqual(SettingsIndex.search("dock").first?.page, .navigation)
        XCTAssertEqual(SettingsIndex.search("dark mode").first?.anchor, .theme)
        XCTAssertEqual(SettingsIndex.search("icon").first?.anchor, .appIcon)
        XCTAssertEqual(SettingsIndex.search("torbox").first?.page, .torBox)
        XCTAssertEqual(SettingsIndex.search("nsfw").first?.page, .content)
        XCTAssertEqual(SettingsIndex.search("setup guide").first?.page, .setupGuide)
        XCTAssertEqual(SettingsIndex.search("comments").first?.anchor, .discussions)
        XCTAssertEqual(SettingsIndex.search("offline").first?.anchor, .savedVideos)
        XCTAssertEqual(SettingsIndex.search("discord").first?.anchor, .discord)
        XCTAssertEqual(SettingsIndex.search("update").first?.anchor, .updates)
        XCTAssertTrue(SettingsIndex.search("cover zebra").isEmpty)
        XCTAssertTrue(SettingsIndex.search("  ").isEmpty)
    }

    func testTabletSettingsStayOffPhonesAndEveryPageCanBeFound() {
        XCTAssertFalse(SettingsIndex.search("sidebar").contains { $0.page == .tabletLayout })
        XCTAssertTrue(SettingsIndex.search("sidebar", tablet: true).contains { $0.page == .tabletLayout })
        XCTAssertEqual(Set(SettingsIndex.items.map(\.id)).count, SettingsIndex.items.count)
        let indexed = Set(SettingsIndex.items.map(\.page))
        for page in SettingsPage.allCases where page.category != nil { XCTAssertTrue(indexed.contains(page), page.rawValue) }
        for page in SettingsPage.categories {
            XCTAssertTrue(SettingsIndex.items.contains { $0.page == page || $0.page.category == page }, page.rawValue)
        }
    }
}
