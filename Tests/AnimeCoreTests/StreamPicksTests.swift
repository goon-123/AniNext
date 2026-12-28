import XCTest
@testable import AnimeCore

final class StreamPicksTests: XCTestCase {
    private let addon = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
    private func direct(_ index: Int, _ text: String, from addonName: String = "Alpha", playable: Bool = true) throws -> StreamPick {
        var fields: [String: Any] = ["name": text]
        if playable { fields["url"] = "https://video.example/\(index).mkv" } else { fields["infoHash"] = "test" }
        let stream = try JSONDecoder().decode(StremioStream.self, from: JSONSerialization.data(withJSONObject: fields))
        return StreamPick(source: AddonStreamSource(id: .init(addonID: addon, index: index), addonName: addonName, stream: stream), index: index)
    }
    private func torrent(_ index: Int, _ name: String, seeders: Int? = nil, batch: Bool = false) throws -> StreamPick {
        var fields: [String: Any] = ["name": name, "isBatch": batch, "formattedSize": "1 GB"]
        if let seeders { fields["seeders"] = seeders }
        let torrent = try JSONDecoder().decode(SeanimeTorrent.self, from: JSONSerialization.data(withJSONObject: fields))
        return StreamPick(torrent: torrent, provider: "Provider", id: "t\(index)", index: index)
    }
    private func order(_ list: StreamPickList) -> [String] { list.groups.map { "\($0.quality.label): \($0.picks.map(\.name).joined(separator: ", "))" } }

    func testQualityIsReadFromWordsAndPictureSizes() throws {
        XCTAssertEqual(StreamQuality("1080p").height, 1080); XCTAssertEqual(StreamQuality("4K").height, 2160); XCTAssertEqual(StreamQuality(nil).height, 0)
        XCTAssertEqual(try direct(0, "Show 2160p EN").quality.label, "4K")
        XCTAssertEqual(try direct(0, "Show 1920x1080 EN").quality.label, "1080p")
        XCTAssertEqual(try direct(0, "Show 1280 × 720 EN").quality.label, "720p")
        XCTAssertEqual(try direct(0, "Show EN").quality.label, "Quality not listed")
        XCTAssertEqual(try torrent(0, "[Group] Show - 09 (1080p) [HEVC]").quality.height, 1080)
    }

    func testTheRestIsGroupedByQualityStartingWithTheBestOnes() throws {
        let picks = try [direct(0, "A 720p EN"), direct(1, "B 1080p EN"), direct(2, "C 1080p JA"), direct(3, "D 2160p JA"), direct(4, "E EN"),
                         torrent(0, "F 1080p Audio: en", seeders: 5), torrent(1, "G 1080p Audio: ja", seeders: 50), torrent(2, "H 1080p Audio: en", seeders: 90)]
        let remembered = RememberedStream(picks[1]), list = StreamPickList(picks, remembered: remembered)
        XCTAssertEqual(list.best?.name, "B 1080p EN"); XCTAssertEqual(list.others, 7)
        XCTAssertEqual(order(list), ["1080p: H 1080p Audio: en, F 1080p Audio: en, C 1080p JA, G 1080p Audio: ja", "4K: D 2160p JA", "720p: A 720p EN",
                                     "Quality not listed: E EN"])
    }

    func testWithoutAnythingRememberedTheFirstEnglishStreamIsTheBest() throws {
        let picks = try [direct(0, "A 1080p JA"), direct(1, "B 480p EN"), direct(2, "C 2160p EN")]
        XCTAssertEqual(StreamPickList(picks).best?.name, "B 480p EN")
        XCTAssertEqual(try StreamPickList([direct(0, "A 1080p JA"), direct(1, "B 720p JA")]).best?.name, "A 1080p JA")
    }

    func testTheBestOneFollowsTheLanguageThenTheQualityThenTheAddon() throws {
        let played = try direct(0, "A 1080p HEVC JA", from: "Beta"), remembered = RememberedStream(played)
        let picks = try [direct(1, "B 1080p HEVC EN", from: "Beta"), direct(2, "C 480p JA", from: "Beta"), direct(3, "D 1080p JA"),
                         direct(4, "E 1080p H.264 JA", from: "Beta"), direct(5, "F 1080p HEVC JA", from: "Beta")]
        XCTAssertEqual(StreamPickList(picks, remembered: remembered).best?.name, "F 1080p HEVC JA")
        XCTAssertEqual(StreamPickList(Array(picks.dropLast()), remembered: remembered).best?.name, "E 1080p H.264 JA")
        XCTAssertEqual(StreamPickList(Array(picks.prefix(3)), remembered: remembered).best?.name, "D 1080p JA")
        XCTAssertEqual(StreamPickList(Array(picks.prefix(2)), remembered: remembered).best?.name, "C 480p JA")
        XCTAssertEqual(StreamPickList(Array(picks.prefix(1)), remembered: remembered).best?.name, "B 1080p HEVC EN")
    }

    func testTheNearestQualityWinsWhenTheSameOneIsMissing() throws {
        let remembered = try RememberedStream(direct(0, "A 1080p EN"))
        XCTAssertEqual(try StreamPickList([direct(1, "B 480p EN"), direct(2, "C EN"), direct(3, "D 720p EN")], remembered: remembered).best?.name, "D 720p EN")
    }

    func testTheBestOneStaysUntilACloserOneArrives() throws {
        let remembered = try RememberedStream(direct(9, "Z 1080p EN", from: "Gamma"))
        let first = try direct(3, "A 720p EN"), equal = try direct(1, "B 720p EN"), closer = try direct(2, "C 1080p EN")
        XCTAssertEqual(StreamPickList([equal, first], remembered: remembered).best?.name, "B 720p EN")
        XCTAssertEqual(StreamPickList([equal, first], remembered: remembered, keeping: first.id).best?.name, "A 720p EN")
        XCTAssertEqual(StreamPickList([equal, closer, first], remembered: remembered, keeping: first.id).best?.name, "C 1080p EN")
    }

    func testTorrentsAndStreamsThatCannotPlayAreNeverTheBest() throws {
        let picks = try [direct(0, "A 1080p EN", playable: false), torrent(0, "B 1080p Audio: en", seeders: 3)]
        XCTAssertNil(StreamPickList(picks).best); XCTAssertEqual(StreamPickList(picks).others, 1)
        let all = StreamPickList(picks, filters: .init(playableOnly: false))
        XCTAssertNil(all.best); XCTAssertEqual(all.others, 2)
        XCTAssertEqual(picks[0].detail, "Torrent-only source · needs a streaming service")
    }

    func testFiltersAndSearch() throws {
        let picks = try [direct(0, "Alpha 1080p EN"), direct(1, "Gamma 1080p JA", from: "Beta"), torrent(0, "Release 1080p Audio: ja", seeders: 3, batch: true)]
        func names(_ filters: StreamPickList.Filters) -> [String] {
            let list = StreamPickList(picks, filters: filters)
            return [list.best].compactMap { $0?.name } + list.groups.flatMap(\.picks).map(\.name)
        }
        XCTAssertEqual(names(.init(kind: .torrents)), ["Release 1080p Audio: ja"]); XCTAssertEqual(names(.init(kind: .streaming)), ["Alpha 1080p EN", "Gamma 1080p JA"])
        XCTAssertEqual(names(.init(audio: .japanese)), ["Gamma 1080p JA", "Release 1080p Audio: ja"])
        XCTAssertEqual(names(.init(search: " beta ")), ["Gamma 1080p JA"]); XCTAssertTrue(StreamPickList(picks, filters: .init(search: "nothing")).isEmpty)
        XCTAssertEqual(picks[2].detail, "1 GB · Batch · 3 seeders · Provider"); XCTAssertEqual(picks[1].title, "Japanese")
        let list = StreamPickList(picks, offersBest: false)
        XCTAssertNil(list.best); XCTAssertEqual(list.others, 3)
    }

    func testALongListIsBuiltInSteps() throws {
        var picks: [StreamPick] = []
        for index in 0..<30 { picks.append(try direct(index, index < 20 ? "A 1080p JA" : "B 720p JA")) }
        let groups = StreamPickList(picks, offersBest: false).groups
        XCTAssertEqual(groups.map(\.picks.count), [20, 10])
        XCTAssertEqual(StreamPickList.first(15, of: groups).map(\.picks.count), [15])
        XCTAssertEqual(StreamPickList.first(20, of: groups).map(\.picks.count), [20])
        XCTAssertEqual(StreamPickList.first(23, of: groups).map(\.picks.count), [20, 3])
        XCTAssertEqual(StreamPickList.first(23, of: groups).last?.picks.map(\.id), groups.last?.picks.prefix(3).map(\.id))
        XCTAssertEqual(StreamPickList.first(40, of: groups), groups); XCTAssertTrue(StreamPickList.first(0, of: groups).isEmpty)
    }

    func testEachShowRemembersItsOwnStreamAndANewShowTakesTheLastOne() throws {
        var streams = RememberedStreams()
        XCTAssertNil(streams.stream(for: 1))
        streams.remember(try direct(0, "A 1080p JA"), animeID: 1); streams.remember(try direct(0, "B 720p EN"), animeID: 2)
        XCTAssertEqual(streams.stream(for: 1)?.quality.height, 1080); XCTAssertEqual(streams.stream(for: 2)?.quality.height, 720)
        XCTAssertEqual(streams.stream(for: 3)?.quality.height, 720)
        streams.remember(try direct(0, "C 480p EN"), animeID: 1)
        XCTAssertEqual(streams.stream(for: 1)?.quality.height, 480); XCTAssertEqual(streams.stream(for: 3)?.quality.height, 480)
        let read = RememberedStreams(data: streams.data)
        XCTAssertEqual(read, streams); XCTAssertEqual(RememberedStreams(data: Data("no".utf8)), RememberedStreams())
        for id in 10..<(10 + RememberedStreams.maximumShows) { streams.remember(try direct(0, "D 2160p EN"), animeID: id) }
        XCTAssertEqual(streams.stream(for: 1)?.quality.height, 2160)
        XCTAssertTrue(DeviceSyncPreferences.deviceKeys.contains(RememberedStreams.storageKey))
    }
}
