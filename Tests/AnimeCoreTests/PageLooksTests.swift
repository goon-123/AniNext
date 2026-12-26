import XCTest
@testable import AnimeCore

final class PageLooksTests: XCTestCase {
    func testPagesStartWithTheNewDesignsAndKeepAChoice() {
        XCTAssertEqual(SourcePageLook(saved: nil), .header); XCTAssertEqual(SourcePageLook(saved: "junk"), .header)
        for look in SourcePageLook.allCases { XCTAssertEqual(SourcePageLook(saved: look.rawValue), look) }
        XCTAssertEqual(SeasonTilesLook(saved: nil), .colors); XCTAssertEqual(SeasonTilesLook(saved: "hidden"), .hidden)
        XCTAssertEqual(HomePictureLook(saved: nil), .cover); XCTAssertEqual(HomePictureLook(saved: "full"), .full)
        XCTAssertEqual(LibraryMarksLook(saved: nil), .cover); XCTAssertEqual(LibraryMarksLook(saved: "words"), .words)
        for key in [LibraryMarksLook.storageKey, SourcePageLook.storageKey, SeasonTilesLook.storageKey, SeasonTilesLook.shownKey, HomePictureLook.storageKey] {
            XCTAssertFalse(DeviceSyncPreferences.keys.contains(key), key)
        }
    }

    func testRetiredValuesAreNoLongerSyncedAndNoneIsStillInUse() {
        let used = DeviceSyncPreferences.keys.union(DeviceSyncPreferences.deviceKeys)
        for key in DeviceSyncPreferences.retiredKeys { XCTAssertFalse(used.contains(key), key) }
    }

    func testAnOldBackupWithRetiredSettingsRestoresWithoutAWarning() throws {
        let value = try DeviceSyncCoding.encode(DeviceSyncPreference.string("2"))
        let old = DeviceSyncBackup(values: ["preference.library.columns": value, "preference.appearance.scheme.v1": value])
        let read = try DeviceSyncBackup.read(DeviceSyncCoding.encode(old))
        XCTAssertEqual(Array(read.values.keys), ["preference.appearance.scheme.v1"]); XCTAssertEqual(read.skipped, 0)
    }

    func testSeasonTilesShowTheSeasonThatIsOnTheNextOneAndTheTwoBefore() {
        let fall = SeasonTile.around(SeasonSelection(season: .fall, year: 2026))
        XCTAssertEqual(fall.map(\.selection.label), ["Winter 2027", "Spring 2026", "Summer 2026", "Fall 2026"])
        XCTAssertEqual(fall.map(\.detail), ["2027 · soon", "2026", "2026", "2026 · on now"])
        let winter = SeasonTile.around(SeasonSelection(season: .winter, year: 2027))
        XCTAssertEqual(winter.map(\.detail), ["2027 · on now", "2027 · soon", "2026", "2026"])
        XCTAssertEqual(winter.map(\.id), ["winter", "spring", "summer", "fall"])
    }
}
