import XCTest
@testable import AnimeCore

final class SourcePageAidsTests: XCTestCase {
    func testScriptsFromMemoryAreAddedToAPagesRules() {
        XCTAssertEqual(SourcePageAids.makingRoom(in: "default-src 'self'; script-src 'self' 'unsafe-inline'; img-src *"),
                       "default-src 'self'; script-src 'self' 'unsafe-inline' blob:; img-src *")
        XCTAssertEqual(SourcePageAids.makingRoom(in: "default-src 'self'"), "default-src 'self' blob:")
        XCTAssertEqual(SourcePageAids.makingRoom(in: "script-src 'self', Script-Src-Elem 'nonce-a';"), "script-src 'self' blob:, Script-Src-Elem 'nonce-a' blob:;")
    }
    func testRulesThatNeedNoRoomStayAsTheyAre() {
        for rules in ["", "img-src 'self'", "script-src 'none'", "script-src 'self' blob:", "frame-ancestors 'none'; upgrade-insecure-requests"] {
            XCTAssertEqual(SourcePageAids.makingRoom(in: rules), rules)
        }
    }
}
