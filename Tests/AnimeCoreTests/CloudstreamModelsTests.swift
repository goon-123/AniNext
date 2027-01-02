import XCTest
@testable import AnimeCore

final class CloudstreamModelsTests: XCTestCase {
    private func read<Value: Decodable>(_ type: Value.Type, _ json: String) throws -> Value { try JSONDecoder().decode(type, from: Data(json.utf8)) }

    func testAListNamesItsFilesAndLeavesOutUnsafeOnes() throws {
        let list = try read(CloudstreamRepository.self, #"{"name":"Harbor list","manifestVersion":1,"pluginLists":["https://lists.example/plugins.json","http://lists.example/old.json","file:///etc/hosts"]}"#)
        XCTAssertEqual(list.name, "Harbor list")
        XCTAssertEqual(list.pluginLists.map(\.absoluteString), ["https://lists.example/plugins.json"])
        XCTAssertThrowsError(try read(CloudstreamRepository.self, #"{"name":"No files"}"#))
    }

    func testExtensionsOfAListKeepTheirChecksumAndStayInTheirFolder() throws {
        let hash = String(repeating: "ab", count: 32)
        let plugins = try CloudstreamPlugin.list(Data(#"""
        [{"name":"Harbor","internalName":"HarborProvider","url":"https://lists.example/Harbor.cs3","version":3,"fileHash":"sha256-\#(hash.uppercased())","status":1,"tvTypes":["Movie"],"description":"Films"},
         {"name":"No address","internalName":"Broken"},
         {"name":"Off","internalName":"Off","url":"https://lists.example/Off.cs3","status":0},
         {"internalName":"../../Library/é","url":"https://lists.example/x.cs3","fileHash":"sha256-short"}]
        """#.utf8))
        XCTAssertEqual(plugins.map(\.internalName), ["HarborProvider", "../../Library/é"])
        XCTAssertEqual(plugins[0].sha256, hash)
        XCTAssertEqual(plugins[0].fileName, "HarborProvider.cs3")
        XCTAssertNil(plugins[1].sha256)
        XCTAssertEqual(plugins[1].name, "../../Library/é")
        XCTAssertEqual(plugins[1].fileName, "______Library__.cs3")
    }

    func testAnswersAreReadAndFailuresThrown() throws {
        let loaded = try CloudstreamExchange.answer(CloudstreamLoaded.self, in: #"{"id":4,"result":{"plugin":"Harbor","providers":[{"name":"Harbor","lang":"en","hasMainPage":true,"sections":["New","Popular"]},{"error":"no name"}],"ms":812}}"#)
        XCTAssertEqual(loaded.providers.map(\.name), ["Harbor"])
        XCTAssertEqual(loaded.providers[0].sections, ["New", "Popular"])
        XCTAssertEqual(loaded.ms, 812)
        XCTAssertThrowsError(try CloudstreamExchange.answer(CloudstreamLoaded.self, in: #"{"id":5,"error":{"type":"java.io.IOException","message":"timeout","trace":"at x"}}"#)) {
            XCTAssertEqual($0 as? CloudstreamFailure, CloudstreamFailure(type: "java.io.IOException", message: "timeout"))
        }
        XCTAssertThrowsError(try CloudstreamExchange.answer(CloudstreamLoaded.self, in: #"{"id":5,"result":null}"#))
    }

    func testRowsShowWhatCanBeReadOnce() throws {
        let home = try CloudstreamExchange.answer(CloudstreamHome.self, in: #"""
        {"id":1,"result":{"ms":9,"sections":[{"name":"New","items":[{"name":"Lantern","url":"https://harbor.example/1","type":"Movie","posterUrl":null,"year":1931},{"name":"Lantern","url":"https://harbor.example/1"},{"url":"nameless"}],"hasNext":true},{"name":"Popular","error":"HTTP 503"}]}}
        """#)
        XCTAssertEqual(home.sections.map(\.name), ["New", "Popular"])
        XCTAssertEqual(home.sections[0].items.map(\.name), ["Lantern"])
        XCTAssertEqual(home.sections[0].items[0].year, 1931)
        XCTAssertNil(home.sections[0].items[0].poster)
        XCTAssertEqual(home.sections[1].error, "HTTP 503")
    }

    func testAFilmAndASeries() throws {
        let film = try read(CloudstreamTitle.self, #"{"name":"Lantern","url":"u","type":"Movie","dataUrl":"d1","syncIds":{"anilist":"12"}}"#)
        XCTAssertEqual(film.filmData, "d1"); XCTAssertTrue(film.episodes.isEmpty); XCTAssertEqual(film.ids["anilist"], "12")
        let series = try read(CloudstreamTitle.self, #"{"name":"Harbor","episodes":[{"data":"a","season":1,"episode":1,"name":"Tide"},{"data":"a","season":1,"episode":2},{"name":"no data"}]}"#)
        XCTAssertNil(series.filmData)
        XCTAssertEqual(series.episodes.map(\.number), [1, 2])
        XCTAssertEqual(Set(series.episodes.map(\.id)).count, 2)
    }

    func testLinksSayWhatTheyAreAndWhatTheirServerWants() throws {
        let found = try read(CloudstreamLinks.self, #"""
        {"links":[{"name":"Server 1","source":"Harbor","url":"https://v.example/a.m3u8","type":"M3U8","quality":1080,"referer":"https://harbor.example/","headers":{"Origin":"https://harbor.example"}},
                  {"name":"","source":"Harbor","url":"https://v.example/b.mkv","type":"VIDEO","quality":400,"referer":"","headers":{}},
                  {"name":"Server 1","source":"Harbor","url":"https://v.example/a.m3u8","type":"M3U8","quality":1080},
                  {"name":"Locked","url":"https://v.example/c.mpd","type":"DASH","quality":720,"drm":{"kid":"1"}},
                  {"name":"Own referer","url":"https://v.example/d.mp4","type":"VIDEO","quality":480,"referer":"https://x.example/","headers":{"referer":"https://y.example/"}}],
         "subtitles":[],"completed":true,"error":null}
        """#)
        XCTAssertEqual(found.links.map(\.name), ["Server 1", "Harbor", "Locked", "Own referer"])
        XCTAssertEqual(found.links.map(\.height), [1080, nil, 720, 480])
        XCTAssertEqual(found.links[0].headers, ["Origin": "https://harbor.example", "Referer": "https://harbor.example/"])
        XCTAssertEqual(found.links[3].headers, ["referer": "https://y.example/"])
        XCTAssertEqual(found.links.map(\.opensInApplePlayer), [true, false, false, true])
        XCTAssertEqual(found.links.map(\.isProtected), [false, false, true, false])
        XCTAssertNil(found.error)
    }

    func testQuestionsAboutWebsitesAreTold() {
        XCTAssertEqual(CloudstreamExchange.question(in: #"{"event":"webRequest","rid":7,"op":"solve","url":"https://harbor.example/list"}"#),
                       .init(request: 7, kind: "solve", site: "harbor.example"))
        XCTAssertNil(CloudstreamExchange.question(in: #"{"event":"toast","text":"Hello"}"#))
        XCTAssertNil(CloudstreamExchange.question(in: "not json"))
    }

    func testARequestIsOneLineOfJSON() throws {
        let text = try CloudstreamExchange.request("search", ["query": "a \"b\" 🎬"], id: 3)
        let values = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
        XCTAssertEqual(values["id"] as? Int, 3); XCTAssertEqual(values["method"] as? String, "search")
        XCTAssertEqual((values["params"] as? [String: String])?["query"], "a \"b\" 🎬")
    }
}
