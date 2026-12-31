import XCTest
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import AnimeCore

final class PageTranslationTests: XCTestCase {
    // MARK: Lines to balloons

    private func line(_ x: Double, _ y: Double, _ w: Double, _ h: Double, _ text: String, _ confidence: Double = 1) -> PageTextLine {
        PageTextLine(x: x / 1000, y: y / 1500, w: w / 1000, h: h / 1500, text: text, confidence: confidence)
    }
    private func page(_ lines: [PageTextLine]) -> PageTextPage { PageTextPage(width: 1000, height: 1500, lines: lines) }

    func testJapaneseColumnsAreReadRightToLeftAndUnclearSpecksAreSkipped() {
        let found = PageTextLayout.balloons(page([
            line(800, 75, 30, 300, "おい、"), line(760, 75, 30, 225, "待てよ！"),
            line(200, 120, 30, 270, "なんだ"), line(160, 120, 30, 150, "よ"),
            line(500, 450, 20, 30, "ﾞ", 0.2)
        ]), mode: .manga)
        XCTAssertEqual(found.map(\.text), ["おい、待てよ！", "なんだよ"])
        XCTAssertEqual(found.map(\.id), [1, 2])
        XCTAssertTrue(found.allSatisfy(\.vertical))
    }
    func testKoreanLinesOfOneBalloonJoinWithSpaces() {
        let found = PageTextLayout.balloons(page([
            line(300, 100, 260, 40, "정말로 괜찮은"), line(340, 150, 180, 40, "거예요?"), line(320, 700, 200, 40, "네, 물론이죠.")
        ]), mode: .webtoon)
        XCTAssertEqual(found.map(\.text), ["정말로 괜찮은 거예요?", "네, 물론이죠."])
    }
    func testALineReadApartJoinsItsBalloonButNotTheNextOne() {
        let lines = page([line(140, 270, 150, 32, "I'm back in"), line(150, 310, 130, 32, "this town."), line(600, 330, 140, 32, "Who?")])
        let parts = [0, 1, 2].map { index in PageTextLayout.block([(i: index, l: lines.lines[index])], pw: 1000, ph: 1500) }
        let merged = PageTextLayout.mergeBlocks(PageTextLayout.inReadingOrder(parts, mode: .comic), page: lines, regions: [:], mode: .comic)
        XCTAssertEqual(merged.map(\.text), ["I'm back in this town.", "Who?"])
    }
    func testATranslationShrinksUntilItFitsItsBalloon() {
        let measure: (String, Double) -> Double = { Double($0.count) * $1 * 0.5 }
        let fit = PageTextLayout.fitBlock("Are you really sure about this?", width: 120, height: 90, lineHeight: 40, measure: measure)
        XCTAssertFalse(fit.overflow)
        XCTAssertLessThan(fit.size, 40)
        XCTAssertEqual(fit.lines.joined(separator: " "), "Are you really sure about this?")
        XCTAssertTrue(fit.lines.allSatisfy { measure($0, fit.size) <= 120 })
    }

    // MARK: What is worth translating

    func testThePagesLanguageIsToldByItsLetters() {
        XCTAssertEqual(PageTextLayout.language(of: [line(0, 0, 10, 10, "待てよ！"), line(0, 0, 10, 10, "scans.example.com")]), "ja")
        XCTAssertEqual(PageTextLayout.language(of: [line(0, 0, 10, 10, "네, 물론이죠.")]), "ko")
        XCTAssertEqual(PageTextLayout.language(of: [line(0, 0, 10, 10, "你在做什么")]), "zh-Hans")
        XCTAssertNil(PageTextLayout.language(of: [line(0, 0, 10, 10, "¿Dónde estás?")]))
        XCTAssertNil(PageTextLayout.language(of: []))
    }
    func testAddressesAndPageNumbersStayAsTheyAre() {
        func block(_ text: String) -> PageTextBlock { PageTextBlock(id: 1, x: 0, y: 0, w: 0.1, h: 0.1, lines: [0], text: text, vertical: false) }
        let blocks = [block("네, 물론이죠."), block("WWW.EXAMPLE.COM"), block("12"), block("!!")]
        XCTAssertEqual(PageTextLayout.translatable(blocks, source: "ko").map(\.text), ["네, 물론이죠."])
        XCTAssertEqual(PageTextLayout.translatable([block("Bonjour !"), block("www.example.com"), block("12")], source: nil).map(\.text), ["Bonjour !"])
    }
    func testASourcesLanguageBecomesOneThePageCanBeReadIn() {
        XCTAssertEqual(PageTranslationLanguage.source("ja"), "ja")
        XCTAssertEqual(PageTranslationLanguage.source("zh-Hk"), "zh-Hant")
        XCTAssertEqual(PageTranslationLanguage.source("zh"), "zh-Hans")
        XCTAssertEqual(PageTranslationLanguage.source("pt-BR"), "pt")
        XCTAssertNil(PageTranslationLanguage.source("all"))
        XCTAssertEqual(PageTranslationLanguage.preferredTarget("es-MX"), "es")
        XCTAssertEqual(PageTranslationLanguage.preferredTarget("sw"), "en")
    }
    func testStripsAreReadDownwards() {
        XCTAssertEqual(PageTextLayout.readingOrder(source: "ja", width: 1000, height: 1500), .manga)
        XCTAssertEqual(PageTextLayout.readingOrder(source: "ja", width: 800, height: 6000), .webtoon)
        XCTAssertEqual(PageTextLayout.readingOrder(source: "zh-Hans", width: 1000, height: 1500), .comic)
    }

    // MARK: Google

    func testGoogleGetsOnlyTheWordsAndItsAnswerIsSplitAgain() async throws {
        let sent = Requests(answers: [(200, #"[[["Hey, wait! ","おい、",null],["\n| ||\nWhat?","なんだよ",null]],null,"ja"]"#)])
        let translator = GooglePageTranslator(send: sent.send)
        let answer = try await translator.translate(.init(texts: ["おい、\n待てよ！", "なんだよ"], context: ["前"], source: "ja", target: "en"))
        XCTAssertEqual(answer, ["Hey, wait!", "What?"])
        let request = try XCTUnwrap(sent.all.first)
        XCTAssertEqual(request.url?.query, "client=gtx&sl=ja&tl=en&dt=t")
        XCTAssertEqual(String(decoding: request.httpBody ?? Data(), as: UTF8.self).removingPercentEncoding, "q=おい、 待てよ！\n|||\nなんだよ")
    }
    func testWhenGoogleLosesASeparatorEachTextIsSentAlone() async throws {
        let sent = Requests(answers: [(200, #"[[["Hey What",null]]]"#), (200, #"[[["Hey",null]]]"#), (200, #"[[["What?",null]]]"#)])
        let answer = try await GooglePageTranslator(send: sent.send).translate(.init(texts: ["おい", "なに"], source: nil, target: "en"))
        XCTAssertEqual(answer, ["Hey", "What?"])
        XCTAssertEqual(sent.all.count, 3)
    }
    func testLongPagesAreSentToGoogleInParts() {
        let parts = GooglePageTranslator.parts(Array(repeating: String(repeating: "あ", count: 1_000), count: 10))
        XCTAssertEqual(parts.map(\.count), [4, 4, 2])
    }
    func testTooManyRequestsSaysSo() async {
        let sent = Requests(answers: [(429, "")])
        do {
            _ = try await GooglePageTranslator(send: sent.send).translate(.init(texts: ["おい"], source: "ja", target: "en"))
            XCTFail("Google refused")
        } catch { XCTAssertEqual(error as? PageTranslationError, .busy("Google", "429")) }
    }

    // MARK: AI services

    private func body(_ request: URLRequest?) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: try XCTUnwrap(request?.httpBody)) as? [String: Any])
    }
    private let job = PageTranslationJob(texts: ["おい、\"待て\"よ！", "なんだよ"], context: ["前"], source: "ja", target: "en")

    func testClaudeGetsAMinimalRequestAndItsThinkingIsLeftOut() async throws {
        let answer = #"{"stop_reason":"end_turn","content":[{"type":"thinking","thinking":""},{"type":"text","text":"```json\n{\"t\":[{\"id\":2,\"text\":\"What?\"},{\"id\":1,\"text\":\"Hey, {wait}!\"}]}\n```"}]}"#
        let sent = Requests(answers: [(200, answer)])
        let translator = AIPageTranslator(engine: .claude, model: "claude-haiku-5-5", key: "made-up", send: sent.send)
        let texts = try await translator.translate(job)
        XCTAssertEqual(texts, ["Hey, {wait}!", "What?"])
        let request = try XCTUnwrap(sent.all.first), value = try body(request)
        XCTAssertEqual(request.url?.absoluteString, "https://api.anthropic.com/v1/messages")
        XCTAssertEqual(request.value(forHTTPHeaderField: "x-api-key"), "made-up")
        XCTAssertEqual(request.value(forHTTPHeaderField: "anthropic-version"), "2026-10-21")
        // Newer models refuse a request that sets how random the answer is.
        XCTAssertEqual(Set(value.keys), ["model", "max_tokens", "system", "messages", "output_config"])
        let message = try XCTUnwrap((value["messages"] as? [[String: Any]])?.first?["content"] as? String)
        let words = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(message.utf8)) as? [String: Any])
        XCTAssertEqual((words["t"] as? [[String: Any]])?.compactMap { $0["text"] as? String }, job.texts)
        XCTAssertEqual(words["context"] as? [String], ["前"])
        XCTAssertTrue((value["system"] as? String)?.contains("from Japanese into English") == true)
        XCTAssertFalse(translator.name.contains("made-up"), "A key must never be part of a saved name")
    }
    func testChatGPTAndGeminiRequestsAndAnswers() async throws {
        let words = #"{\"t\":[{\"id\":1,\"text\":\"Hey!\"},{\"id\":2,\"text\":\"What?\"}]}"#
        let sent = Requests(answers: [(200, #"{"choices":[{"finish_reason":"stop","message":{"content":"\#(words)"}}]}"#),
                                      (200, #"{"candidates":[{"content":{"parts":[{"text":"hmm {","thought":true},{"text":"\#(words)"}]}}]}"#)])
        let first = try await AIPageTranslator(engine: .chatGPT, model: "gpt-x-mini", key: "k", send: sent.send).translate(job)
        let second = try await AIPageTranslator(engine: .gemini, model: "gemini-x-flash", key: "k", send: sent.send).translate(job)
        XCTAssertEqual(first, ["Hey!", "What?"]); XCTAssertEqual(second, first)
        XCTAssertEqual(sent.all[0].url?.absoluteString, "https://api.openai.com/v1/chat/completions")
        XCTAssertEqual(sent.all[0].value(forHTTPHeaderField: "Authorization"), "Bearer k")
        XCTAssertEqual(Set(try body(sent.all[0]).keys), ["model", "messages"])
        XCTAssertEqual(sent.all[1].url?.absoluteString, "https://generativelanguage.googleapis.com/v1beta/models/gemini-x-flash:generateContent")
        XCTAssertEqual(sent.all[1].value(forHTTPHeaderField: "x-goog-api-key"), "k")
        XCTAssertEqual(Set(try body(sent.all[1]).keys), ["systemInstruction", "contents"])
    }
    func testAnAnswerMissingATextIsNotUsed() {
        XCTAssertNil(AIPageTranslator.read(#"{"t":[{"id":1,"text":"Hey!"}]}"#, count: 2))
        XCTAssertNil(AIPageTranslator.read(#"{"t":[{"id":1,"text":"a"},{"id":1,"text":"b"}]}"#, count: 2))
        XCTAssertNil(AIPageTranslator.read("I can't help with that.", count: 1))
        XCTAssertEqual(AIPageTranslator.read(#"Here {it} is: {"t":[{"id":1,"text":"a } b"}]} Enjoy"#, count: 1), ["a } b"])
    }
    func testWhyAnAIServiceDidNotTranslate() async {
        func outcome(_ engine: PageTranslationEngine, _ status: Int, _ answer: String) async -> PageTranslationError? {
            let sent = Requests(answers: [(status, answer)])
            do { _ = try await AIPageTranslator(engine: engine, model: "m", key: "k", send: sent.send).translate(job); return nil }
            catch { return error as? PageTranslationError }
        }
        var found = await outcome(.claude, 401, #"{"error":{"message":"invalid x-api-key"}}"#); XCTAssertEqual(found, .badKey("Claude"))
        found = await outcome(.gemini, 400, #"{"error":{"message":"API key not valid."}}"#); XCTAssertEqual(found, .badKey("Gemini"))
        found = await outcome(.chatGPT, 429, #"{"error":{"message":"Rate limit reached","code":"rate_limit_exceeded"}}"#); XCTAssertEqual(found, .busy("ChatGPT", "Rate limit reached"))
        found = await outcome(.chatGPT, 429, #"{"error":{"message":"You exceeded your current quota, please check your plan and billing details.","type":"insufficient_quota","code":"insufficient_quota"}}"#)
        XCTAssertEqual(found, .noCredit("ChatGPT"))
        found = await outcome(.claude, 400, #"{"type":"error","error":{"type":"invalid_request_error","message":"Your credit balance is too low to access the API."}}"#)
        XCTAssertEqual(found, .noCredit("Claude"))
        // Gemini's words are the same for its limit per minute.
        found = await outcome(.gemini, 429, #"{"error":{"code":429,"message":"You exceeded your current quota, please check your plan and billing details.","status":"RESOURCE_EXHAUSTED"}}"#)
        XCTAssertEqual(found?.waits, [4, 16])
        found = await outcome(.chatGPT, 404, #"{"error":{"message":"The model does not exist\nsecond line"}}"#); XCTAssertEqual(found, .refused("ChatGPT", "The model does not exist"))
        found = await outcome(.claude, 200, #"{"stop_reason":"refusal","content":[]}"#); XCTAssertEqual(found, .declined("Claude"))
        found = await outcome(.gemini, 200, #"{"promptFeedback":{"blockReason":"SAFETY"}}"#); XCTAssertEqual(found, .declined("Gemini"))
        found = await outcome(.claude, 200, #"{"stop_reason":"max_tokens","content":[{"type":"thinking","thinking":""}]}"#); XCTAssertEqual(found, .unreadable("Claude"))
    }

    // MARK: Models

    func testTheSmallModelOfTheNewestGenerationIsSuggested() {
        func pick(_ names: [String], _ engine: PageTranslationEngine) -> String? { PageTranslationModels.recommended(names, engine: engine) }
        XCTAssertEqual(pick(["claude-opus-5-6", "claude-haiku-4-5-20251001", "claude-haiku-5-5", "claude-sonnet-5-6"], .claude), "claude-haiku-5-5")
        XCTAssertEqual(pick(["gpt-5.4-mini", "gpt-5.4-mini-2026-03-01", "gpt-4.1-mini", "gpt-5.4-nano", "gpt-5.4"], .chatGPT), "gpt-5.4-mini")
        XCTAssertEqual(pick(["gemini-2.5-flash-lite", "gemini-3.5-flash-lite", "gemini-4-flash-preview", "gemini-3.5-flash"], .gemini), "gemini-3.5-flash-lite")
        XCTAssertEqual(pick(["gpt-9"], .chatGPT), "gpt-9")
        XCTAssertNil(pick([], .claude))
    }
    func testOnlyModelsThatWriteAreListedNewestFirst() async throws {
        let sent = Requests(answers: [(200, #"{"data":[{"id":"gpt-4.1-mini"},{"id":"gpt-5.4"},{"id":"gpt-4o-audio"},{"id":"dall-e-3"},{"id":"gpt-image-2"}]}"#),
            (200, #"{"models":[{"name":"models/gemini-3.5-flash","supportedGenerationMethods":["generateContent"]},{"name":"models/gemini-embedding-1","supportedGenerationMethods":["embedContent"]}]}"#)])
        let first = try await PageTranslationModels.list(.chatGPT, key: "k", send: sent.send)
        let second = try await PageTranslationModels.list(.gemini, key: "k", send: sent.send)
        XCTAssertEqual(first, ["gpt-5.4", "gpt-4.1-mini"]); XCTAssertEqual(second, ["gemini-3.5-flash"])
        XCTAssertEqual(sent.all.map { $0.url?.path }, ["/v1/models", "/v1beta/models"])
    }
    func testOnlyModelsThatKnowEffortAreToldIt() {
        XCTAssertTrue(PageTranslationModels.takesEffort("claude-haiku-5-5"))
        XCTAssertTrue(PageTranslationModels.takesEffort("claude-opus-4-6"))
        XCTAssertFalse(PageTranslationModels.takesEffort("claude-haiku-4-5-20251001"))
        XCTAssertFalse(PageTranslationModels.takesEffort("claude-3-5-haiku-20241022"))
    }

    // MARK: Saved answers

    func testASavedPageIsNotSentAgainAndAGarbledAnswerIsAskedForOnceMore() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("page-translation-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let archive = PageTranslationArchive(folder: folder)
        let sent = Requests(answers: [(200, "garbled"), (200, #"[[["Hey",null]]]"#)])
        let translator = GooglePageTranslator(send: sent.send), job = PageTranslationJob(texts: ["おい"], source: "ja", target: "en")
        for _ in 0..<2 {
            let answer = try await translator.translate(job, key: "a", archive: archive, pause: .milliseconds(1))
            XCTAssertEqual(answer, ["Hey"])
        }
        XCTAssertEqual(sent.all.count, 2)
        let size = await archive.size(); XCTAssertGreaterThan(size, 0)
        await archive.clear()
        let empty = await archive.size(); XCTAssertEqual(empty, 0)
    }
    func testOldAnswersMakeRoom() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("page-translation-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let archive = PageTranslationArchive(folder: folder, limit: 1_000)
        for index in 0..<20 { await archive.store([String(repeating: "a", count: 96)], for: "\(index)") }
        await archive.trim()
        let size = await archive.size(); XCTAssertLessThanOrEqual(size, 750); XCTAssertGreaterThan(size, 0)
    }
}

/// Answers in order, and what was asked.
private final class Requests: @unchecked Sendable {
    private let lock = NSLock()
    private var answers: [(Int, String)]
    private var requests: [URLRequest] = []
    init(answers: [(Int, String)]) { self.answers = answers }
    var all: [URLRequest] { lock.withLock { requests } }
    var send: PageTranslationSender {
        { [self] request in
            try lock.withLock {
                requests.append(request)
                guard !answers.isEmpty else { throw URLError(.notConnectedToInternet) }
                let (status, body) = answers.removeFirst()
                return (Data(body.utf8), status)
            }
        }
    }
}
