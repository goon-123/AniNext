import XCTest
@testable import AnimeCore

final class TextEntitiesTests: XCTestCase {
    func testNewsTextHasNoCodesLeft() {
        XCTAssertEqual(TextSanitizer.plain("<p>That makes me aware&hellip;</p>"), "That makes me aware\u{2026}")
        XCTAssertEqual(TextSanitizer.plain("Season 2 &#8211; It&#8217;s back &#x2764;"), "Season 2 \u{2013} It\u{2019}s back \u{2764}")
        XCTAssertEqual(TextSanitizer.plain("Pok&eacute;mon &amp; Caf&#233;&nbsp;Au Lait"), "Pok\u{E9}mon & Caf\u{E9} Au Lait")
    }
    func testTextEscapedTwiceIsReadTwiceAndNoMore() {
        XCTAssertEqual(TextSanitizer.entities("aware&amp;hellip;"), "aware\u{2026}")
        XCTAssertEqual(TextSanitizer.entities("&amp;amp;amp;"), "&amp;")
    }
    func testWhatIsNoEntityStaysAsWritten() {
        for text in ["Q&A; more", "Tom & Jerry", "&unknownname;", "&#0;", "&#xD800;", "&;", "R&D", ""] {
            XCTAssertEqual(TextSanitizer.entities(text), text)
        }
    }
}
