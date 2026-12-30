import XCTest
@testable import AnimeCore

final class OutsideScriptsTests: XCTestCase {
    private let page = """
    <html><head><script src="/_next/static/a.js" async></script>
    <script async type="text/javascript" src="https://ads.one.test.com/tag.js?id=1" onerror="wall()"></script>
    <script src='//cdn.two.net/lib.js'></script><script src="https://site.example/own.js"></script></head>
    <body><img src="https://pictures.three.org/cover.webp"><a href="/comic/one">One</a>
    <script>self.__next_f.push([1,"{\\"src\\":\\"https:\\/\\/late.four.io\\/pop.js\\"}"])</script></body></html>
    """

    func testEveryOtherWebsiteIsAskedAboutOnce() {
        let scripts = OutsideScripts(page: page + page, site: "site.example")
        XCTAssertEqual(scripts.asked.compactMap(\.host), ["scripts.example.com", "ads.one.test.com", "cdn.two.net", "late.four.io"])
        XCTAssertEqual(scripts.asked[1].absoluteString, "https://ads.one.test.com/tag.js?id=1")
        XCTAssertEqual(scripts.asked[3].absoluteString, "https://late.four.io/pop.js")
        XCTAssertTrue(scripts.isEmpty)
        XCTAssertNil(scripts.script)
        XCTAssertEqual(scripts.quieted(page), page)
    }

    func testRefusedScriptsStayOutAndEverythingElseIsUntouched() throws {
        var scripts = OutsideScripts(page: page, site: "site.example")
        scripts.refuse(try XCTUnwrap(URL(string: "https://ads.one.test.com/tag.js?id=1")))
        XCTAssertTrue(scripts.keepsOut("ads.one.test.com"))
        XCTAssertFalse(scripts.keepsOut("cdn.two.net"))
        XCTAssertFalse(scripts.keepsOut("unknown.example.org"))
        let quiet = scripts.quieted(page)
        XCTAssertTrue(quiet.contains(#"<script type="text/plain" async data-aninext-src="https://ads.one.test.com/tag.js?id=1" onerror="wall()"></script>"#), quiet)
        XCTAssertTrue(quiet.contains("<script src='//cdn.two.net/lib.js'></script>"))
        XCTAssertTrue(quiet.contains(#"<script src="/_next/static/a.js" async></script>"#))
        XCTAssertTrue(try XCTUnwrap(scripts.script).contains("strangers = false"))
    }

    func testASourceThatRefusesStrangersLetsOnlyKnownOnesIn() {
        var scripts = OutsideScripts(page: page, site: "site.example")
        for url in scripts.asked { scripts.refuse(url) }
        XCTAssertTrue(scripts.refusesStrangers)
        XCTAssertTrue(scripts.keepsOut("anything.example.org"))
        XCTAssertFalse(scripts.keepsOut("challenges.cloudflare.com"))
        XCTAssertFalse(scripts.keepsOut("js.hcaptcha.com"))
        scripts.refuse(URL(string: "https://challenges.cloudflare.com/turnstile/v0/api.js")!)
        XCTAssertTrue(scripts.keepsOut("challenges.cloudflare.com"), "The source said so of this one")
        XCTAssertFalse(scripts.keepsOut("site.example"))
        XCTAssertTrue(scripts.quieted(page).contains(#"data-aninext-src='//cdn.two.net/lib.js'"#))
        XCTAssertTrue(scripts.quieted(page).contains(#"<script src="https://site.example/own.js"></script>"#))
    }

    func testAPageCannotFillTheListWithoutEnd() {
        let many = (0..<200).map { "<script src=\"https://h\($0).example.net/a.js\"></script>" }.joined()
        XCTAssertEqual(OutsideScripts(page: many, site: "site.example").asked.count, OutsideScripts.limit)
    }
}
