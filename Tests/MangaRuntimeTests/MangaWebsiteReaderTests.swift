import XCTest
import WebKit
import AnimeCore
@testable import AnimeCompanion

/// Made-up pages only; nothing is asked of a website.
@MainActor
final class MangaWebsiteReaderTests: XCTestCase {
    private func open(_ html: String, stub: String? = nil) async throws -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        if let stub {
            configuration.userContentController.addUserScript(WKUserScript(source: stub, injectionTime: .atDocumentStart, forMainFrameOnly: true, in: .defaultClient))
        }
        let web = WKWebView(frame: .init(x: 0, y: 0, width: 320, height: 480), configuration: configuration)
        web.loadSimulatedRequest(URLRequest(url: URL(string: "https://owned.example/comics")!), responseHTML: html)
        for _ in 0..<100 {
            if await MangaWebsiteReader.standing(web, host: "owned.example") != .loading { break }
            try await Task.sleep(for: .milliseconds(100))
        }
        return web
    }
    func testWhereAPageStands() async throws {
        for (html, state) in [
            ("<title>Comics</title><p>One</p>", MangaWebsiteCheckState.clear),
            ("<title>Attention Required! | Cloudflare</title><h1>Sorry, you have been blocked</h1>", .blocked),
            ("<title>Just a moment...</title>", .challenge),
        ] {
            let web = try await open(html)
            let found = await MangaWebsiteReader.standing(web, host: "owned.example")
            XCTAssertEqual(found, state, html)
            let elsewhere = await MangaWebsiteReader.standing(web, host: "other.example")
            XCTAssertEqual(elsewhere, .loading, "Another website's page says nothing about this one")
        }
    }
    func testTheAnswerIsTheWebsitesOwnBytes() async throws {
        let web = try await open("<title>Comics</title>", stub: """
        window.fetch = async (address, options) => {
          const bytes = Uint8Array.from({length: 70000}, (_, i) => i % 256);
          const answer = new Response(bytes, {status: 404, headers: {'content-type': 'image/png', 'x-sent': JSON.stringify(options.headers), 'x-mode': options.mode}});
          Object.defineProperty(answer, 'url', {value: address + '#end'});
          return answer;
        };
        """)
        let url = try XCTUnwrap(URL(string: "https://owned.example/api/pages?id=1"))
        let (data, response) = try await MangaWebsiteReader.fetch(url, headers: [["User-Agent", "Other"], ["Referer", "https://owned.example/"], ["Accept", "image/*"],
                                                                                  ["Sec-Fetch-Mode", "navigate"], ["X-Key", "1"]], in: web, seconds: 10)
        XCTAssertEqual(data, Data((0..<70_000).map { UInt8($0 % 256) }))
        XCTAssertEqual(response.statusCode, 404)
        XCTAssertEqual(response.url?.absoluteString, url.absoluteString + "#end")
        XCTAssertEqual(response.value(forHTTPHeaderField: "x-mode"), "same-origin")
        let sent = try JSONDecoder().decode([String: String].self, from: Data(try XCTUnwrap(response.value(forHTTPHeaderField: "x-sent")).utf8))
        XCTAssertEqual(sent, ["accept": "image/*", "x-key": "1"], "Who it is stays the browser's to say")
    }
    func testARequestThatFailsThereFails() async throws {
        let web = try await open("<title>Comics</title>", stub: "window.fetch = async () => { throw new TypeError('no'); };")
        do {
            _ = try await MangaWebsiteReader.fetch(URL(string: "https://owned.example/comics")!, headers: [], in: web, seconds: 10)
            XCTFail("It has to fail")
        } catch { XCTAssertEqual((error as? URLError)?.code, .networkConnectionLost) }
    }
    func testWhichPageIsOpenedAndWhichWebsitesAreLeftAlone() {
        for (address, page) in [
            ("https://owned.example/comics?sort=views", "https://owned.example/comics?sort=views"),
            ("https://owned.example/api/chapter-images?id=1", "https://owned.example/"),
            ("https://owned.example/covers/one.webp", "https://owned.example/"),
        ] { XCTAssertEqual(MangaWebsiteReader.entrance(URL(string: address)!).absoluteString, page) }
        let source = "owned-" + UUID().uuidString, url = URL(string: "https://owned.example/comics")!
        XCTAssertFalse(MangaWebsiteReader.isNeeded(source: source, url: url))
        MangaWebsiteReader.wasBlocked(source: source, url: url)
        XCTAssertTrue(MangaWebsiteReader.isNeeded(source: source, url: url))
        XCTAssertFalse(MangaWebsiteReader.isNeeded(source: source + "2", url: url))
        XCTAssertTrue(MangaWebsiteReader.mayTry(source: source, url: url))
        MangaWebsiteReader.pageWasBlocked(source: source, url: url)
        XCTAssertFalse(MangaWebsiteReader.mayTry(source: source, url: url))
        XCTAssertFalse(MangaWebsiteReader.isNeeded(source: source, url: url))
    }
}
