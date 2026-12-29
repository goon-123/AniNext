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
    func testTheChoiceReachesTheOtherDevice() { XCTAssertTrue(DeviceSyncPreferences.keys.contains(AdultContentSwitch.storageKey)) }
    func testFourQuickTapsCountAndSlowOnesDoNot() {
        var taps = QuickTaps(4)
        XCTAssertEqual([0, 0.2, 0.4, 0.6, 0.8].map { taps.tap(at: $0) }, [false, false, false, true, false])
        taps.reset()
        XCTAssertEqual([10, 10.2, 11.5, 11.7, 11.9].map { taps.tap(at: $0) }, [false, false, false, false, false])
        XCTAssertTrue(taps.tap(at: 12.1))
    }
}
