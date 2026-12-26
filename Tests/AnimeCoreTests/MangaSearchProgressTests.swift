import XCTest
@testable import AnimeCore
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

final class MangaSearchProgressTests: XCTestCase {
    private func title(source: String = "owned") -> MangaTitleReference {
        .init(source: .init(extensionID: source, sourceID: "en", name: "Owned", language: "en", homeURL: "https://owned.example"), manga: .init(url: "/story", title: "Owned story"))
    }
    private func link(account: String = "account-one", source: String = "owned", date: Double = 100) -> MangaSourceLink {
        .init(library: .init(accountID: account, seriesID: 81, title: "Owned story", searchTitles: ["Owned story"]), title: title(source: source), updatedAt: Date(timeIntervalSince1970: date))
    }
    func testAutomaticNumbersRequireClearWholeChaptersAndRejectMismatches() {
        for name in ["Chapter 18", "Ch. 18: Story", "Chapter #18"] {
            XCTAssertEqual(MangaProgressPolicy.automaticChapter(.init(url: "/18", name: name)), 18)
        }
        XCTAssertEqual(MangaProgressPolicy.automaticChapter(.init(url: "/18", name: "A new beginning", chapterNumber: 18)), 18)
        for chapter in [SourceMangaChapter(url: "/x", name: "Extra 18", chapterNumber: 18),
                        .init(url: "/x", name: "Chapter 18.5", chapterNumber: 18.5),
                        .init(url: "/x", name: "Chapter 17", chapterNumber: 18),
                        .init(url: "/x", name: "Unnumbered chapter"),
                        .init(url: "/x", name: "Volume 18", chapterNumber: 18),
                        .init(url: "/x", name: "Chapter 18 Part 1", chapterNumber: 18),
                        .init(url: "/x", name: "Chapter 10001"),
                        .init(url: "/x", name: "Chapter 0")] {
            XCTAssertNil(MangaProgressPolicy.automaticChapter(chapter))
        }
    }
    func testProgressOnlyMovesForwardAndAcceptsManualFractionalChapters() throws {
        XCTAssertTrue(MangaProgressPolicy.shouldAdvance(current: 17, proposed: 18))
        XCTAssertTrue(MangaProgressPolicy.shouldAdvance(current: nil, proposed: 1))
        XCTAssertFalse(MangaProgressPolicy.shouldAdvance(current: 20, proposed: 18))
        XCTAssertFalse(MangaProgressPolicy.shouldAdvance(current: 18, proposed: 18))
        XCTAssertFalse(MangaProgressPolicy.shouldAdvance(current: 0, proposed: .infinity))
        let patch = try MangaBakaProgressUpdate(chapter: 18.5)
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(patch)) as? [String: Double])
        XCTAssertEqual(body, ["progress_chapter": 18.5])
        for invalid in [0.0, -1, .nan, .infinity, 10001] { XCTAssertThrowsError(try MangaBakaProgressUpdate(chapter: invalid)) }
    }
    func testConsentIsScopedToAccountSourceAndLinkRevisionAndSurvivesRelaunch() throws {
        let original = link()
        let restored = try JSONDecoder().decode(MangaSourceLink.self, from: JSONEncoder().encode(original))
        XCTAssertEqual(MangaProgressPolicy.consentKey(for: original), MangaProgressPolicy.consentKey(for: restored))
        for different in [link(account: "account-two"), link(source: "other"), link(date: 101)] {
            XCTAssertNotEqual(MangaProgressPolicy.consentKey(for: original), MangaProgressPolicy.consentKey(for: different))
        }
        XCTAssertFalse(DeviceSyncPreferences.keys.contains(MangaProgressPolicy.consentKey(for: original)))
    }
    func testSourceMatchingNeverChoosesAnotherAccountsLink() {
        let one = link(), two = link(account: "account-two", date: 200)
        XCTAssertEqual(MangaProgressPolicy.link(for: title().id, accountID: "account-one", links: [one, two]), one)
        XCTAssertNil(MangaProgressPolicy.link(for: title().id, accountID: nil, links: [one, two]))
        XCTAssertNil(MangaProgressPolicy.link(for: title(source: "other").id, accountID: "account-one", links: [one, two]))
    }
    func testEachSearchKnowsWhatItNeeds() {
        XCTAssertTrue(StorySearchScope.sources.needsInstalledSources)
        XCTAssertFalse(StorySearchScope.sources.needsAnime || StorySearchScope.sources.needsReading)
        XCTAssertFalse(StorySearchScope.anime.needsInstalledSources || StorySearchScope.novels.needsInstalledSources)
    }
    func testLinkingIsEnoughForAutomaticUpdatesUnlessSwitchedOff() {
        let one = link(), otherAccount = link(account: "account-two")
        let two = MangaSourceLink(library: .init(accountID: "account-one", seriesID: 82, title: "Other edition", searchTitles: []), title: title(), updatedAt: Date(timeIntervalSince1970: 200))
        func target(_ links: [MangaSourceLink], _ choices: [String: Bool] = [:], account: String? = "account-one") -> MangaSourceLink? {
            MangaProgressPolicy.automaticLink(for: title().id, accountID: account, links: links) { choices[MangaProgressPolicy.consentKey(for: $0)] }
        }
        let first = MangaProgressPolicy.consentKey(for: one), second = MangaProgressPolicy.consentKey(for: two)
        XCTAssertEqual(target([one, otherAccount]), one, "Nothing to switch on after linking")
        XCTAssertNil(target([one], [first: false]))
        XCTAssertNil(target([one], account: nil))
        XCTAssertEqual(target([one, two]), two, "The newest link")
        XCTAssertEqual(target([one, two], [first: true]), one, "The one switched on")
        XCTAssertEqual(target([one, two], [second: false]), one)
        XCTAssertEqual(target([one, two], [first: true, second: true]), two)
    }
    func testChapterNamesInOtherLanguagesCount() {
        for name in ["Capítulo 12", "Chapitre 12", "Kapitel 12", "Cap. 12"] {
            XCTAssertEqual(MangaProgressPolicy.automaticChapter(.init(url: "/x", name: name)), 12, name)
        }
    }
    func testRevokedAuthorizationStopsProgressAtTheNetworkBoundary() async throws {
        let transport = ProgressTransport()
        let client = MangaBakaClient(transport: transport, directory: nil, minimumRequestInterval: 0)
        do {
            try await client.updateChapterProgress(id: 81, chapter: 18, credential: .init(kind: .apiKey, secret: "owned-test-key"), isAllowed: { false })
            XCTFail("Revoked progress authorization must cancel before transport")
        } catch is CancellationError {} catch { XCTFail("Unexpected error: \(error)") }
        let count = await transport.requests.count
        XCTAssertEqual(count, 0)
    }
    func testProgressHTTPPatchContainsOnlyChapterAndKeepsCredentialAtCorrectHost() async throws {
        let transport = ProgressTransport()
        let client = MangaBakaClient(transport: transport, directory: nil, minimumRequestInterval: 0)
        try await client.updateChapterProgress(id: 81, chapter: 18, credential: .init(kind: .apiKey, secret: "owned-test-key"))
        let requests = await transport.requests
        let request = try XCTUnwrap(requests.first)
        XCTAssertEqual(request.httpMethod, "PATCH")
        XCTAssertEqual(request.url?.absoluteString, "https://api.mangabaka.org/v1/my/library/81")
        XCTAssertEqual(request.value(forHTTPHeaderField: "X-API-Key"), "owned-test-key")
        XCTAssertEqual(try JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Double], ["progress_chapter": 18])
        do { try await client.updateChapterProgress(id: 81, chapter: -1, credential: .init(kind: .apiKey, secret: "owned-test-key")); XCTFail("Invalid progress must not be sent") } catch {}
        let finalCount = await transport.requests.count
        XCTAssertEqual(finalCount, 1)
    }
}

private actor ProgressTransport: HTTPTransport {
    private(set) var requests: [URLRequest] = []
    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        requests.append(request)
        return (Data(#"{"data":true}"#.utf8), HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
    }
}
