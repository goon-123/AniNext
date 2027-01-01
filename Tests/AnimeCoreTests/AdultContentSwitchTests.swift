import XCTest
@testable import AnimeCore

final class AdultContentSwitchTests: XCTestCase {
    func testHidesEverythingAndBringsBackExactlyWhatWasShown() throws {
        let before = MangaBakaContentFilter(ratings: [.safe, .erotica], includeUnrated: true)
        let hidden = try XCTUnwrap(AdultContentSwitch.flipped(anime: true, reading: before, saved: nil))
        XCTAssertFalse(hidden.anime); XCTAssertFalse(hidden.shown)
        XCTAssertEqual(hidden.reading, MangaBakaContentFilter(ratings: [.safe], includeUnrated: false))
        let shown = try XCTUnwrap(AdultContentSwitch.flipped(anime: hidden.anime, reading: hidden.reading, saved: hidden.saved))
        XCTAssertTrue(shown.anime); XCTAssertTrue(shown.shown); XCTAssertNil(shown.saved)
        XCTAssertEqual(shown.reading, before)
    }
    func testKeepsWhatChangedWhileHidden() throws {
        let hidden = try XCTUnwrap(AdultContentSwitch.flipped(anime: false, reading: .init(ratings: [.safe, .pornographic]), saved: nil))
        let shown = try XCTUnwrap(AdultContentSwitch.flipped(anime: false, reading: .init(ratings: [.safe, .suggestive]), saved: hidden.saved))
        XCTAssertFalse(shown.anime)
        XCTAssertEqual(shown.reading, .init(ratings: [.safe, .suggestive, .pornographic]))
    }
    func testNeverTurnsOnWhatWasNeverAllowed() {
        XCTAssertNil(AdultContentSwitch.flipped(anime: false, reading: .init(), saved: nil))
        XCTAssertNil(AdultContentSwitch.flipped(anime: false, reading: .init(ratings: [.safe], includeUnrated: true), saved: "nonsense"))
    }
    func testEachDeviceKeepsItsOwnChoice() throws {
        let keys = ["content.includeAdult", MangaBakaContentFilter.storageKey, AdultContentSwitch.storageKey]
        for key in keys {
            XCTAssertFalse(DeviceSyncPreferences.keys.contains(key), key); XCTAssertTrue(DeviceSyncPreferences.deviceKeys.contains(key), key)
        }
        // What a device on an earlier version still sends is left out, and is no deletion either.
        let shown = try DeviceSyncCoding.encode(DeviceSyncPreference.bool(true)), dub = try DeviceSyncCoding.encode(DeviceSyncPreference.string("list"))
        var document = DeviceSyncDocument()
        document.entries["preference.content.includeAdult"] = DeviceSyncEntry(clock: 5, author: UUID().uuidString, value: shown)
        document.entries["preference.library.layout"] = DeviceSyncEntry(clock: 5, author: UUID().uuidString, value: dub)
        let read = try DeviceSyncDocument.read(DeviceSyncCoding.encode(document))
        XCTAssertEqual(Set(read.entries.keys), ["preference.library.layout"])
    }
    func testAnEarlierBackupGivesTheChoiceBackOnlyToTheSameKindOfDevice() throws {
        let values = ["preference.content.includeAdult": try DeviceSyncCoding.encode(DeviceSyncPreference.bool(true)),
                      "preference.library.layout": try DeviceSyncCoding.encode(DeviceSyncPreference.string("list"))]
        let backup = try DeviceSyncBackup.read(DeviceSyncCoding.encode(DeviceSyncBackup(values: values, device: "iPhone")))
        XCTAssertEqual(Set(backup.values.keys), ["preference.library.layout"]); XCTAssertEqual(backup.skipped, 0)
        XCTAssertEqual(backup.deviceValues, ["content.includeAdult": .bool(true)])
    }
    func testFourQuickTapsCountAndSlowOnesDoNot() {
        var taps = QuickTaps(4)
        XCTAssertEqual([0, 0.2, 0.4, 0.6, 0.8].map { taps.tap(at: $0) }, [false, false, false, true, false])
        taps.reset()
        XCTAssertEqual([10, 10.2, 11.5, 11.7, 11.9].map { taps.tap(at: $0) }, [false, false, false, false, false])
        XCTAssertTrue(taps.tap(at: 12.1))
    }
}
