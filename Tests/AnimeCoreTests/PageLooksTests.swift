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

    func testGridPutsTwoCoversInARowOnAPhoneAndFourOnAnIPad() {
        for width in [320.0, 375, 393, 430, 440] { XCTAssertEqual(LibraryGridLook.automatic(width: width), 2, "\(width)") }
        for width in [744.0, 820, 834] { XCTAssertEqual(LibraryGridLook.automatic(width: width), 4, "\(width)") }
        XCTAssertEqual(LibraryGridLook.automatic(width: 1194), 6); XCTAssertEqual(LibraryGridLook.automatic(width: .nan), 2)
        XCTAssertEqual(LibraryGridLook.columns(width: 430, preferred: 0), 2); XCTAssertEqual(LibraryGridLook.columns(width: 430, preferred: 3), 3)
        // A choice made in a wide window still fits a narrow one.
        XCTAssertEqual(LibraryGridLook.columns(width: 430, preferred: 7), 4); XCTAssertEqual(LibraryGridLook.columns(width: 834, preferred: 2), 3)
        XCTAssertEqual(LibraryGridLook.coverWidth(width: 430, columns: 2), 196)
        XCTAssertEqual(LibraryGridLook.pinched(from: 3, magnification: 1.4, width: 430), 2); XCTAssertEqual(LibraryGridLook.pinched(from: 3, magnification: 0.7, width: 430), 4)
        XCTAssertNil(LibraryGridLook.pinched(from: 2, magnification: 1.4, width: 430)); XCTAssertNil(LibraryGridLook.pinched(from: 3, magnification: 1, width: 430))
    }
}
