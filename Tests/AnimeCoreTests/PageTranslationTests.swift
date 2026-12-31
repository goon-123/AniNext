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
        XCTAssertEqual(Set(try body(sent.all[1]).keys), ["systemInstruction", "contents", "generationConfig"])
    }
    func testWhatCanBeMadeOutOfAnAnswer() {
        func read(_ text: String, _ count: Int) -> [Int: String] { AIPageTranslator.read(text, count: count) }
        XCTAssertEqual(read(#"{"t":[{"id":1,"text":"Hey!"}]}"#, 2), [0: "Hey!"])
        XCTAssertEqual(read(#"{"t":[{"id":1,"text":"a"},{"id":1,"text":"b"},{"id":2,"text":"c"}]}"#, 2), [1: "c"], "Two for one balloon: neither")
        XCTAssertEqual(read(#"{"t":[{"id":0,"text":"a"},{"id":1,"text":"b"}]}"#, 2), [:], "Every text would be one balloon off")
        XCTAssertEqual(read("I can't help with that.", 1), [:])
        XCTAssertEqual(read(#"Here {it} is: {"t":[{"id":1,"text":"a } b"}]} Enjoy"#, 1), [0: "a } b"])
        XCTAssertEqual(read(#"```json [{"id":"1","text":"a"},{"id":"2","text":"b"}]```"#, 2), [0: "a", 1: "b"], "A bare list, numbers in quotes")
        XCTAssertEqual(read(#"{"t":[{"id":1,"text":"a"},{"id":2,"te"#, 2), [0: "a"], "Cut off")
        XCTAssertEqual(read(#"{"t":[{"id":1,"text":"a"},{"id":2,"text":"b"},{"id":3,"text":"c"}]}"#, 2), [0: "a", 1: "b"], "One too many")
    }
    func testOnlyTheBalloonLeftOutIsAskedForAgain() async throws {
        func gemini(_ words: String) -> (Int, String) { (200, #"{"candidates":[{"content":{"parts":[{"text":"\#(words)"}]}}]}"#) }
        let one = #"{\"t\":[{\"id\":1,\"text\":\"Hey!\"}]}"#
        var sent = Requests(answers: [gemini(one), gemini(#"{\"t\":[{\"id\":1,\"text\":\"What?\"}]}"#)])
        var answer = try await AIPageTranslator(engine: .gemini, model: "m", key: "k", send: sent.send).translate(job)
        XCTAssertEqual(answer, ["Hey!", "What?"]); XCTAssertEqual(sent.all.count, 2)
        let parts = try XCTUnwrap((body(sent.all[1])["contents"] as? [[String: Any]])?.first?["parts"] as? [[String: Any]])
        let again = try XCTUnwrap(parts.first?["text"] as? String)
        XCTAssertTrue(again.contains(job.texts[1])); XCTAssertFalse(again.contains(job.texts[0]), "What was translated isn't sent again")

        // Still missing: the page is shown, but not kept as finished.
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("page-translation-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let archive = PageTranslationArchive(folder: folder)
        sent = Requests(answers: [gemini(one), gemini("nothing")])
        answer = try await AIPageTranslator(engine: .gemini, model: "m", key: "k", send: sent.send).translate(job, key: "a", archive: archive)
        XCTAssertEqual(answer, ["Hey!", job.texts[1]])
        let size = await archive.size(); XCTAssertEqual(size, 0)
    }

    // MARK: Taking turns

    func testFreeTranslatorsStandInAndPaidOnesNeverDo() {
        func turns(_ chosen: PageTranslationEngine, _ switching: Bool = true, without: Set<PageTranslationEngine> = []) -> [PageTranslationEngine] {
            PageTranslationEngine.turns(startingWith: chosen, switching: switching) { !without.contains($0) }
        }
        XCTAssertEqual(turns(.gemini), [.gemini, .google, .local, .intelligence, .device])
        XCTAssertEqual(turns(.google, without: [.gemini, .local, .intelligence]), [.google, .device])
        XCTAssertEqual(turns(.chatGPT), [.chatGPT, .gemini, .google, .local, .intelligence, .device])
        XCTAssertEqual(turns(.device), [.device, .local, .intelligence], "Words that stay on the device stay there")
        XCTAssertEqual(turns(.local), [.local, .intelligence, .device])
        XCTAssertEqual(turns(.gemini, false), [.gemini])
        XCTAssertEqual(Set(PageTranslationEngine.free + PageTranslationEngine.paid), Set(PageTranslationEngine.allCases))
    }
    func testTheNextOneTranslatesUntilTheFirstIsBack() async throws {
        struct Fixed: PageTranslator {
            let name: String, asked: Requests
            var error: PageTranslationError?
            func translate(_ job: PageTranslationJob) async throws -> [String] {
                asked.note(name)
                if let error { throw error }
                return job.texts.map { name + " " + $0 }
            }
        }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("page-translation-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let archive = PageTranslationArchive(folder: folder), asked = Requests(answers: []), rests = PageTranslationRests()
        func turn(_ page: String, _ error: PageTranslationError?) async throws -> PageTranslationTurns.Answer {
            try await PageTranslationTurns([Fixed(name: "a", asked: asked, error: error), Fixed(name: "b", asked: asked)], rests: rests)
                .translate(.init(texts: ["x"], source: "ja", target: "en"), key: { page + $0 }, archive: archive, pause: .milliseconds(1))
        }
        var answer = try await turn("1", .dayLimit("Gemini"))
        XCTAssertEqual(answer, .init(texts: ["b x"], standIn: "b", reason: .dayLimit("Gemini")))
        answer = try await turn("2", nil)
        XCTAssertEqual(answer.standIn, "b", "It isn't asked again before its limit starts over")
        XCTAssertEqual(asked.notes, ["a", "b", "b"])
        rests.clear()
        answer = try await turn("2", nil)
        XCTAssertEqual(answer, .init(texts: ["a x"]), "The chosen one again, also for a page someone else did")
        answer = try await turn("3", .declined("a")); XCTAssertEqual(answer.standIn, "b")
        answer = try await turn("4", nil); XCTAssertNil(answer.standIn, "One page declined says nothing about the next")
        do { _ = try await turn("5", .badKey("a")); XCTFail("A wrong key must be said") } catch { XCTAssertEqual(error as? PageTranslationError, .badKey("a")) }
    }
    func testWhatASmallModelMayAnswer() {
        let job = PageTranslationJob(texts: [], source: "ko", target: "en")
        func clean(_ reply: String) -> String? { PlainPageTranslation.clean(reply, of: "다정해라~", job) }
        XCTAssertEqual(clean(" “How sweet~”\n"), "How sweet~")
        XCTAssertEqual(clean("How\nsweet~\n\nNote: 다정하다 means kind."), "How sweet~")
        XCTAssertEqual(clean("<think>\n\n</think>\n\nHow sweet~"), "How sweet~"); XCTAssertNil(clean("<think>The user wants"))
        XCTAssertNil(clean("다정해라~")); XCTAssertNil(clean("服をする。"), "Not the page's language, nor the one asked for"); XCTAssertNil(clean(" ")); XCTAssertNil(clean(String(repeating: "so ", count: 60)))
        XCTAssertTrue(PlainPageTranslation.instructions(job).contains("from Korean to English"))
    }
    func testDownloadableModels() {
        let all = PageLocalModel.all, job = PageTranslationJob(texts: [], source: "ko", target: "en")
        XCTAssertEqual(Set(all.map(\.id)).count, all.count)
        for model in all {
            XCTAssertEqual(model.url.scheme, "https"); XCTAssertEqual(model.sha256.count, 64)
            XCTAssertNotNil(model.id.range(of: "^[a-z0-9.-]+$", options: .regularExpression), "It names a file")
            XCTAssertGreaterThan(model.memory, UInt64(model.bytes) * 2, "The reader needs room too")
            XCTAssertTrue(model.prompt("네", job, again: false).contains("네<"))
        }
        XCTAssertTrue(all[0].runs(on: 5_900_000_000)); XCTAssertFalse(all[0].runs(on: 3_900_000_000)); XCTAssertNil(PageLocalModel.find(nil))
        XCTAssertEqual(all[0].prompt("<|x|>네", job, again: false), "<｜hy_begin▁of▁sentence｜><｜hy_User｜>Translate the following text into English. Note that you should only output the translated result without any additional explanation:\n\nx|>네<｜hy_Assistant｜>", "As its makers write it")
    }
    func testGeminisDayStartsOverAtMidnightInCalifornia() throws {
        let format = ISO8601DateFormatter()
        let now = try XCTUnwrap(format.date(from: "2026-12-31T23:30:00Z"))
        XCTAssertEqual(PageTranslationError.dayLimit("Gemini").rest(from: now), format.date(from: "2027-01-01T08:00:00Z"))
        XCTAssertNil(PageTranslationError.declined("Gemini").rest(from: now))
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
        found = await outcome(.gemini, 429, #"{"error":{"message":"quota","details":[{"violations":[{"quotaId":"GenerateRequestsPerDayPerProjectPerModel-FreeTier"}]}]}}"#)
        XCTAssertEqual(found, .dayLimit("Gemini"))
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
    private var names: [String] = []
    init(answers: [(Int, String)]) { self.answers = answers }
    var notes: [String] { lock.withLock { names } }
    func note(_ name: String) { lock.withLock { names.append(name) } }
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
