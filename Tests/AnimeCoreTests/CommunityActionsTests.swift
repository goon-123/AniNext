import XCTest
@testable import AnimeCore
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Answers with one body and remembers what was asked.
private actor AskedTransport: HTTPTransport {
    let answer: String
    private(set) var bodies: [String] = []
    private(set) var tokens: [String?] = []
    init(_ answer: String) { self.answer = answer }
    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        bodies.append(String(data: request.httpBody ?? Data(), encoding: .utf8) ?? "")
        tokens.append(request.value(forHTTPHeaderField: "Authorization"))
        return (Data(answer.utf8), HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
    }
}

final class CommunityActionsTests: XCTestCase {
    private func thread(_ id: Int, _ title: String, replies: Int, media: [Int] = [42]) -> CommunityThread {
        CommunityThread(source: .aniList, threadID: id, title: title, author: "ren", activityAt: Date(timeIntervalSince1970: 1_000), commentCount: replies,
            media: media.map { CommunityMedia(id: $0, type: "ANIME", title: AnimeTitle(english: "Show"), isAdult: false) },
            url: URL(string: "https://anilist.co/forum/thread/\(id)")!, body: "<p>Long text</p>")
    }
    func testLikesAreSentWithTheAccountAndAnswerHowItIsNow() async throws {
        let transport = AskedTransport(#"{"data":{"ToggleLikeV2":{"likeCount":5,"isLiked":true}}}"#)
        let client = AniListClient(transport: transport, minimumRequestInterval: 0)
        let likes = try await client.toggleLike(.comment(9), token: "abc")
        XCTAssertEqual(likes, CommunityLikes(count: 5, isLiked: true))
        let body = await transport.bodies[0], token = await transport.tokens[0]
        XCTAssertTrue(body.contains("THREAD_COMMENT")); XCTAssertEqual(token, "Bearer abc")
        _ = try await client.toggleLike(.comment(9), token: "abc")
        let count = await transport.bodies.count
        XCTAssertEqual(count, 2, "A like is never answered from memory")
    }
    func testAReplyNamesTheConversationAndTheCommentItAnswers() async throws {
        let transport = AskedTransport(#"{"data":{"SaveThreadComment":{"id":12,"comment":"<p>Agreed</p>","createdAt":100,"likeCount":0,"isLiked":false,"user":{"name":"me"}}}}"#)
        let client = AniListClient(transport: transport, minimumRequestInterval: 0)
        let comment = try await client.reply(threadID: 7, to: 3, text: "  Agreed \n", token: "abc")
        XCTAssertEqual(comment.id, 12); XCTAssertEqual(comment.author, "me")
        let sent = try JSONSerialization.jsonObject(with: Data(await transport.bodies[0].utf8)) as? [String: Any]
        let variables = sent?["variables"] as? [String: Any]
        XCTAssertEqual(variables?["thread"] as? Int, 7); XCTAssertEqual(variables?["parent"] as? Int, 3); XCTAssertEqual(variables?["comment"] as? String, "Agreed")
        do { _ = try await client.reply(threadID: 7, text: "  ", token: "abc"); XCTFail("An empty reply was sent") } catch {}
        let count = await transport.bodies.count
        XCTAssertEqual(count, 1)
    }
    func testAConversationStartsInTheAnimeCategoryAboutItsShow() async throws {
        let transport = AskedTransport(#"{"data":{"SaveThread":{"id":88,"title":"Where to start","body":"<p>Hi</p>","replyCount":0,"createdAt":100,"user":{"name":"me"},"mediaCategories":[{"id":42,"type":"ANIME"}]}}}"#)
        let client = AniListClient(transport: transport, minimumRequestInterval: 0)
        let made = try await client.startThread(title: "Where to start", body: "Hi", mediaIDs: [42], token: "abc")
        XCTAssertEqual(made.threadID, 88)
        let sent = try JSONSerialization.jsonObject(with: Data(await transport.bodies[0].utf8)) as? [String: Any]
        let variables = sent?["variables"] as? [String: Any]
        XCTAssertEqual(variables?["categories"] as? [Int], [1]); XCTAssertEqual(variables?["media"] as? [Int], [42])
        do { _ = try await client.startThread(title: "Only a title", body: " ", mediaIDs: [], token: "abc"); XCTFail("An empty conversation was sent") } catch {}
    }
    func testMostLikedReadsTwoPagesTogetherAndOrdersThem() async throws {
        let transport = AskedTransport(#"""
        {"data":{"Thread":{"id":7,"title":"Talk","body":"","replyCount":4,"likeCount":2,"isLiked":true,"isLocked":true,"mediaCategories":[]},
        "Page":{"pageInfo":{"hasNextPage":true},"threadComments":[{"id":1,"comment":"a","likeCount":1},{"id":2,"comment":"b","likeCount":9,"isLiked":true}]},
        "Next":{"pageInfo":{"hasNextPage":false},"threadComments":[{"id":2,"comment":"b","likeCount":9},{"id":3,"comment":"c","likeCount":4},{"id":4,"comment":"d","likeCount":1}]}}}
        """#)
        let page = try await AniListClient(transport: transport, minimumRequestInterval: 0).communityComments(threadID: 7, sort: .top, token: "abc")
        XCTAssertEqual(page.comments.map(\.id), [2, 3, 1, 4]); XCTAssertTrue(page.comments[0].isLiked)
        XCTAssertFalse(page.hasNextPage); XCTAssertTrue(page.isLocked); XCTAssertEqual(page.likes, CommunityLikes(count: 2, isLiked: true)); XCTAssertEqual(page.replyCount, 4)
    }
    func testTheBestCommentNeverHoldsASpoiler() async throws {
        let transport = AskedTransport(#"""
        {"data":{"t7":{"threadComments":[{"id":1,"comment":"He was the ~!villain!~ all along","likeCount":50},{"id":2,"comment":"The rain scene was lovely","likeCount":9},{"id":3,"comment":"ok","likeCount":30}]},"t8":{"threadComments":[]}}}
        """#)
        let best = try await AniListClient(transport: transport, minimumRequestInterval: 0).communityHighlights(threadIDs: [7, 8])
        XCTAssertEqual(best[7]?.id, 2); XCTAssertNil(best[8])
    }
    func testNewRepliesCountFromTheLastTimeItWasOpen() {
        var reading = CommunityReading()
        XCTAssertEqual(reading.newReplies(thread(1, "Talk", replies: 9)), 0, "Never opened, so nothing is new")
        reading.toggleSaved(thread(1, "Talk", replies: 9))
        XCTAssertNil(reading.saved[0].body)
        reading.update([thread(1, "Talk", replies: 12)])
        XCTAssertEqual(reading.newReplies(reading.saved[0]), 3)
        reading = CommunityReading(saved: reading.text)
        reading.markSeen(reading.saved[0], replies: 14)
        XCTAssertEqual(reading.saved[0].commentCount, 14); XCTAssertEqual(reading.newReplies(reading.saved[0]), 0)
        reading.toggleSaved(thread(1, "Talk", replies: 14)); XCTAssertTrue(reading.saved.isEmpty)
        XCTAssertEqual(CommunityReading(saved: "nonsense"), CommunityReading())
    }
    func testConversationsOpenOnceTheEpisodeIsWatched() {
        let threads = [thread(1, "Show Episode 5 Discussion", replies: 1), thread(2, "Best song?", replies: 1)]
        let before = CommunityFeedParts(threads, progress: [42: 3]), after = CommunityFeedParts(threads, progress: [42: 5])
        XCTAssertEqual(before.ready.map(\.threadID), [2]); XCTAssertEqual(before.watchFirst.map(\.threadID), [1])
        XCTAssertEqual(threads[0].episodesToWatch(progress: [42: 3]), 2); XCTAssertNil(threads[1].episodesToWatch(progress: [:]))
        XCTAssertEqual(after.ready.count, 2); XCTAssertTrue(after.watchFirst.isEmpty)
    }
}
