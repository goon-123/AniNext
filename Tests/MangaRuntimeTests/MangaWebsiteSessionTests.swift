import XCTest
import WebKit
import AnimeCore
@testable import AnimeCompanion

final class MangaWebsiteSessionTests: XCTestCase {
    func testJSONCaptchaAnswersOpenAPageAPersonCanComplete() throws {
        let api = try XCTUnwrap(URL(string: "https://owned.example/api/v1/manga/abc12?_=key"))
        func reply(_ type: String?) -> HTTPURLResponse {
            HTTPURLResponse(url: api, statusCode: 403, httpVersion: nil, headerFields: type.map { ["Content-Type": $0] } ?? [:])!
        }
        // Comix names its check page.
        let named = Data(#"{"error":"captcha_required","challenge":"/@waf/challenge"}"#.utf8)
        XCTAssertTrue(MangaWebsiteCheck.isChallenge(reply("application/json"), body: named))
        XCTAssertEqual(MangaWebsiteCheck.verificationPage(for: api, response: reply("application/json"), body: named).absoluteString,
                       "https://owned.example/@waf/challenge")
        XCTAssertEqual(MangaWebsiteCheck.verificationPage(for: api, response: reply(nil), body: named).absoluteString,
                       "https://owned.example/@waf/challenge")
        // No page named, or one on another host: the site's front page.
        let bare = Data(#"{"code":"captcha_required"}"#.utf8)
        XCTAssertEqual(MangaWebsiteCheck.verificationPage(for: api, response: reply("application/json"), body: bare).absoluteString,
                       "https://owned.example/")
        let elsewhere = Data(#"{"error":"captcha_required","challenge":"https://other.example/check"}"#.utf8)
        XCTAssertEqual(MangaWebsiteCheck.verificationPage(for: api, response: reply("application/json"), body: elsewhere).absoluteString,
                       "https://owned.example/")
        // An HTML challenge page opens where it happened.
        let page = try XCTUnwrap(URL(string: "https://owned.example/search?q=one"))
        let html = HTTPURLResponse(url: page, statusCode: 403, httpVersion: nil, headerFields: ["Content-Type": "text/html"])!
        XCTAssertEqual(MangaWebsiteCheck.verificationPage(for: page, response: html, body: Data("<title>Just a moment...</title>".utf8)), page)
    }
    func testABlockPageIsNotACheck() throws {
        let page = try XCTUnwrap(URL(string: "https://owned.example/comics?sort=views"))
        func reply(_ status: Int = 403, _ extra: [String: String] = [:]) -> HTTPURLResponse {
            HTTPURLResponse(url: page, statusCode: status, httpVersion: nil,
                            headerFields: ["Content-Type": "text/html", "Server": "cloudflare"].merging(extra) { $1 })!
        }
        // The bot script Cloudflare adds to any page doesn't make it a check.
        let blocked = Data("""
        <title>Attention Required! | Cloudflare</title><div id="cf-error-details"><h1 data-translate="block_headline">Sorry, you have been blocked</h1></div>
        <script src="/cdn-cgi/challenge-platform/scripts/jsd/main.js"></script>
        """.utf8)
        XCTAssertTrue(MangaWebsiteCheck.isBlock(reply(), body: blocked))
        XCTAssertFalse(MangaWebsiteCheck.isBlock(reply(200), body: blocked))
        // Real checks stay checks, also under the title the two share.
        XCTAssertFalse(MangaWebsiteCheck.isBlock(reply(403, ["cf-mitigated": "challenge"]), body: blocked))
        for check in ["<title>Just a moment...</title>", "<title>Attention Required! | Cloudflare</title><form id='challenge-form'></form>"] {
            XCTAssertFalse(MangaWebsiteCheck.isBlock(reply(), body: Data(check.utf8)))
            XCTAssertTrue(MangaWebsiteCheck.isChallenge(reply(), body: Data(check.utf8)))
        }
    }
    @MainActor
    func testChangingAWebsiteSessionInvalidatesOnlyThatSourcesImageIdentity() {
        let store = MangaExtensionStore()
        let one = MangaSourceReference(extensionID: "owned-one", sourceID: "1", name: "One", language: "en", homeURL: "https://owned.example", adult: false)
        let two = MangaSourceReference(extensionID: "owned-two", sourceID: "2", name: "Two", language: "en", homeURL: "https://owned.example", adult: false)
        let first = store.imageVersion(one), second = store.imageVersion(two)
        store.sourceSessionChanged(one)
        XCTAssertNotEqual(store.imageVersion(one), first)
        XCTAssertEqual(store.imageVersion(two), second)
    }
    @MainActor
    func testSourceProfilesArePrivateAndCookiesDoNotCrossSources() async throws {
        let one = "owned-one-" + UUID().uuidString, two = "owned-two-" + UUID().uuidString
        let first = MangaWebsiteProfiles.store(one), second = MangaWebsiteProfiles.store(two)
        defer { MangaWebsiteProfiles.stores[one] = nil; MangaWebsiteProfiles.stores[two] = nil }
        XCTAssertFalse(first.isPersistent)
        XCTAssertFalse(second.isPersistent)
        XCTAssertFalse(first === second)
        XCTAssertFalse(first === WKWebsiteDataStore.default())
        XCTAssertTrue(first === MangaWebsiteProfiles.store(one))
        let cookie = try XCTUnwrap(HTTPCookie(properties: [.name: "owned_session", .value: "one", .domain: "owned.example", .path: "/", .secure: "TRUE"]))
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            first.httpCookieStore.setCookie(cookie) { continuation.resume() }
        }
        let firstCookies = await withCheckedContinuation { continuation in
            first.httpCookieStore.getAllCookies { continuation.resume(returning: $0) }
        }
        let secondCookies = await withCheckedContinuation { continuation in
            second.httpCookieStore.getAllCookies { continuation.resume(returning: $0) }
        }
        XCTAssertEqual(firstCookies.first(where: { $0.name == "owned_session" })?.value, "one")
        XCTAssertFalse(secondCookies.contains(where: { $0.name == "owned_session" }))
    }
}
