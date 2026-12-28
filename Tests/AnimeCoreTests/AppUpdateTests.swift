import XCTest
@testable import AnimeCore

final class AppUpdateTests: XCTestCase {
    private func release(_ version: String, extra: String = "", owner: String = "goon-123", file: String? = "AniNext-unsigned.ipa") -> AppRelease? {
        let assets = file.map { #"{"name":"notes.txt","browser_download_url":"https://github.com/\#(owner)/App/releases/download/v1/notes.txt"},{"name":"\#($0)","browser_download_url":"https://github.com/\#(owner)/App/releases/download/v1/\#($0)"}"# } ?? ""
        return AppRelease(answer: Data(#"{"tag_name":"\#(version)","html_url":"https://github.com/\#(owner)/App/releases/tag/v1"\#(extra),"assets":[\#(assets)]}"#.utf8))
    }
    func testReadsAReleaseAndItsFile() throws {
        let found = try XCTUnwrap(release("v0.62.118"))
        XCTAssertEqual(found.version, "0.62.118"); XCTAssertEqual(found.file?.lastPathComponent, "AniNext-unsigned.ipa")
        XCTAssertNil(try XCTUnwrap(release("v1.0.0", file: nil)).file)
        XCTAssertNil(release("v1.0.0", extra: #","draft":true"#)); XCTAssertNil(release("v1.0.0", extra: #","prerelease":true"#))
        XCTAssertNil(release("nightly")); XCTAssertNil(release("v1.0.0", owner: "someone-else")); XCTAssertNil(AppRelease(answer: Data("no".utf8)))
    }
    func testVersionsCompareByNumber() throws {
        let found = try XCTUnwrap(release("v0.62.118"))
        XCTAssertTrue(found.isNewer(than: "0.62.117")); XCTAssertTrue(found.isNewer(than: "0.62.9")); XCTAssertTrue(found.isNewer(than: "0.61.200")); XCTAssertTrue(found.isNewer(than: "0.62"))
        XCTAssertFalse(found.isNewer(than: "0.62.118")); XCTAssertFalse(found.isNewer(than: "0.63.0")); XCTAssertFalse(found.isNewer(than: "")); XCTAssertFalse(found.isNewer(than: "beta"))
        XCTAssertFalse(try XCTUnwrap(release("v1.0")).isNewer(than: "1.0.0"))
    }
    func testAnIgnoredVersionStaysQuietUntilTheNextOne() throws {
        var state = AppUpdateState()
        XCTAssertNil(state.notice(installed: "1.0.0"))
        state.release = release("v1.0.1"); XCTAssertEqual(state.notice(installed: "1.0.0")?.version, "1.0.1")
        state.ignored = "1.0.1"; XCTAssertNil(state.notice(installed: "1.0.0")); XCTAssertEqual(state.available(installed: "1.0.0")?.version, "1.0.1")
        state.release = release("v1.0.2"); XCTAssertEqual(state.notice(installed: "1.0.0")?.version, "1.0.2")
        XCTAssertNil(state.notice(installed: "1.0.2"))
        XCTAssertEqual(try JSONDecoder().decode(AppUpdateState.self, from: JSONEncoder().encode(state)), state)
    }
    func testChecksTwiceADay() {
        var state = AppUpdateState(); let now = Date(timeIntervalSince1970: 1_000_000)
        XCTAssertTrue(state.isDue(at: now)); state.checked = now
        XCTAssertFalse(state.isDue(at: now.addingTimeInterval(3_600))); XCTAssertTrue(state.isDue(at: now.addingTimeInterval(AppUpdateState.interval)))
        XCTAssertTrue(state.isDue(at: now.addingTimeInterval(-60)))
    }
}
