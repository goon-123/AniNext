import XCTest
@testable import AnimeCore

/// The lookup covers use answers exactly like the whole lists, for every show.
final class DubLookupTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 100_000)

    private func decode<T: Decodable>(_ type: T.Type, _ value: Any) throws -> T {
        try JSONDecoder().decode(type, from: JSONSerialization.data(withJSONObject: value))
    }
    func testAnswersMatchTheWholeListsForEveryShow() throws {
        var random = SeededNumbers(seed: 7)
        // Few numbers, so AniList and MyAnimeList IDs meet, clash and are missing.
        func id() -> Int { Int.random(in: 1...40, using: &random) }
        func mal() -> Any { Bool.random(using: &random) ? id() : NSNull() }
        var history: [[String: Any]] = [], upcoming: [[String: Any]] = []
        for _ in 0..<45 {
            let episode: [String: Any] = ["aired": Int.random(in: 0...14, using: &random), "airedAt": Int.random(in: 1_000...150_000, using: &random)]
            history.append(["id": id(), "idMal": mal(), "episode": episode])
        }
        for _ in 0..<30 {
            let media: [String: Any] = ["id": id(), "idMal": mal()]
            var item: [String: Any] = ["media": ["media": media]]
            item["episodeNumber"] = Int.random(in: 1...14, using: &random)
            item["episodeDate"] = Int.random(in: 50_000...900_000, using: &random)
            item["verified"] = Bool.random(using: &random)
            item["delayedIndefinitely"] = Int.random(in: 0...9, using: &random) == 0
            upcoming.append(item)
        }
        let snapshot = DubSnapshot(upcoming: try decode([RawDubItem].self, upcoming), history: try decode([RawDubFeedItem].self, history))
        let index = DubIndex(dubbed: Set((1...40).filter { $0 % 3 == 0 }), partial: Set((1...40).filter { $0 % 7 == 0 }), sourceCounts: [5: 2, 11: 1])
        let lookup = DubLookup(snapshot: snapshot, index: index)
        var reported = 0
        for _ in 0..<600 {
            let status = ["RELEASING", "FINISHED", "NOT_YET_RELEASED"].randomElement(using: &random)!
            let episodes: Any = Bool.random(using: &random) ? 12 : NSNull()
            let show: [String: Any] = ["id": id(), "idMal": mal(), "episodes": episodes, "status": status]
            let anime = try decode(Anime.self, show)
            let whole = LibraryDubProgress(anime: anime, snapshot: snapshot, index: index, now: now)
            XCTAssertEqual(lookup.progress(for: anime, now: now), whole, "\(anime.id) \(String(describing: anime.idMal))")
            if whole.released != nil { reported += 1 }
        }
        XCTAssertGreaterThan(reported, 100, "The lists have something to find")
        XCTAssertLessThan(reported, 550, "and shows they don't have")
    }
    func testWithoutListsOnlyTheIndexSpeaks() throws {
        let anime = try decode(Anime.self, ["id": 1, "idMal": 20, "status": "RELEASING"] as [String: Any]), index = DubIndex(dubbed: [20], partial: [])
        XCTAssertEqual(DubLookup(snapshot: nil, index: index).progress(for: anime, now: now), LibraryDubProgress(anime: anime, snapshot: nil, index: index, now: now))
        XCTAssertEqual(DubLookup(snapshot: nil, index: nil).progress(for: anime, now: now), LibraryDubProgress(anime: anime, snapshot: nil, index: nil, now: now))
    }
    /// One answer costs about the same however long the lists are.
    func testAnAnswerDoesNotGoThroughTheWholeList() throws {
        var history: [[String: Any]] = []
        for number in 0..<8_000 {
            let show = number / 8, episode: [String: Int] = ["aired": number % 8 + 1, "airedAt": 1_000 + number]
            history.append(["id": show, "idMal": show + 50_000, "episode": episode])
        }
        let snapshot = DubSnapshot(upcoming: [], history: try decode([RawDubFeedItem].self, history))
        var shows: [Anime] = []
        for number in 0..<200 {
            let show: [String: Any] = ["id": number * 5, "idMal": number * 5 + 50_000, "status": "RELEASING"]
            shows.append(try decode(Anime.self, show))
        }
        let lookup = DubLookup(snapshot: snapshot, index: nil), clock = ContinuousClock()
        let quick = clock.measure { for show in shows { XCTAssertEqual(lookup.progress(for: show, now: now).released, 8) } }
        let whole = clock.measure { for show in shows { XCTAssertEqual(LibraryDubProgress(anime: show, snapshot: snapshot, index: nil, now: now).released, 8) } }
        print("200 covers' dub marks: \(quick) with the lookup, \(whole) through the whole list")
        XCTAssertLessThan(quick * 4, whole)
    }
}
private struct SeededNumbers: RandomNumberGenerator {
    var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var value = state
        value = (value ^ (value >> 30)) &* 0xBF58_476D_1CE4_E5B9; value = (value ^ (value >> 27)) &* 0x94D0_49BB_1331_11EB
        return value ^ (value >> 31)
    }
}
