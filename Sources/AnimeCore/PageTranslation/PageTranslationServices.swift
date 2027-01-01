import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

// Who translates the words found on a page, and what is sent to them: the words, never
// the picture. The wording for AI services and the reading of their answers are adapted
// from Yorin (https://github.com/yorinapp/yorin), Apache License 2.0; see
// App/PageTranslationLicenses.txt.

public enum PageTranslationEngine: String, CaseIterable, Codable, Identifiable, Sendable {
    case google, device, claude, chatGPT, gemini
    /// The language model that comes with Apple Intelligence.
    case intelligence
    /// A model the person downloaded (`PageLocalModel`).
    case local
    public var id: String { rawValue }
    /// The person pays for it with a key of their own.
    public var needsKey: Bool { self == .claude || self == .chatGPT || self == .gemini }
    public var title: String {
        switch self {
        case .google: return L("Google (free)")
        case .device: return L("On this device")
        case .intelligence: return "Apple Intelligence"
        case .local: return L("Downloaded model")
        case .claude: return "Claude"
        case .chatGPT: return "ChatGPT"
        case .gemini: return "Gemini"
        }
    }
    /// Where its keys are made.
    public var keyPage: URL? {
        switch self {
        case .claude: return URL(string: "https://platform.claude.com/settings/keys")
        case .chatGPT: return URL(string: "https://platform.openai.com/api-keys")
        case .gemini: return URL(string: "https://aistudio.google.com/apikey")
        case .google, .device, .intelligence, .local: return nil
        }
    }
    /// Where its account is topped up.
    public var billingPage: URL? {
        switch self {
        case .claude: return URL(string: "https://platform.claude.com/settings/billing")
        case .chatGPT: return URL(string: "https://platform.openai.com/settings/organization/billing")
        case .gemini, .google, .device, .intelligence, .local: return nil
        }
    }
}

/// Languages a page can be read in and translated into. The codes are Apple's.
public enum PageTranslationLanguage {
    /// What the person can say a page is in; nil is found out by itself.
    public static let sources = ["ja", "ko", "zh-Hans", "zh-Hant", "en", "es", "fr", "de", "it", "pt", "ru", "id", "vi", "th", "tr"]
    public static let targets = ["en", "es", "fr", "de", "it", "pt", "ru", "pl", "nl", "tr", "id", "vi", "ar", "hi", "ja", "ko", "zh-Hans", "zh-Hant"]
    private static let english = ["en": "English", "es": "Spanish", "fr": "French", "de": "German", "it": "Italian", "pt": "Brazilian Portuguese",
        "ru": "Russian", "pl": "Polish", "nl": "Dutch", "tr": "Turkish", "id": "Indonesian", "vi": "Vietnamese", "th": "Thai", "ar": "Arabic", "hi": "Hindi",
        "ja": "Japanese", "ko": "Korean", "zh-Hans": "Simplified Chinese", "zh-Hant": "Traditional Chinese"]
    /// Its name in instructions to an AI service.
    public static func promptName(_ code: String?) -> String { code.flatMap { english[$0] } ?? "the source language" }
    /// Its name for the person, in the app's language.
    public static func title(_ code: String, locale: Locale = .current) -> String {
        guard let name = locale.localizedString(forIdentifier: code) ?? english[code] else { return code }
        return name.prefix(1).uppercased() + name.dropFirst()
    }
    static func googleCode(_ code: String?) -> String {
        switch code {
        case nil: return "auto"
        case "zh-Hans": return "zh-CN"
        case "zh-Hant": return "zh-TW"
        case let code?: return code
        }
    }
    /// A manga source's own language, such as "ja", "zh-hk" or "all", as one of `sources`.
    public static func source(_ declared: String) -> String? {
        let parts = declared.lowercased().replacingOccurrences(of: "_", with: "-").split(separator: "-").map(String.init)
        guard let first = parts.first else { return nil }
        if first == "zh" {
            return parts.dropFirst().contains { ["hant", "tw", "hk", "mo"].contains($0) } ? "zh-Hant" : "zh-Hans"
        }
        return sources.contains(first) ? first : nil
    }
    /// What the app's own language makes the likely choice.
    public static func preferredTarget(_ identifier: String) -> String {
        let code = source(identifier) ?? String(identifier.prefix(2)).lowercased()
        return targets.contains(code) ? code : "en"
    }
    /// Written without the Latin alphabet, so other words on the page (a website's name, "OK") can be told apart.
    static func ownScript(_ code: String?) -> ((Unicode.Scalar) -> Bool)? {
        switch code {
        case "ja", "zh-Hans", "zh-Hant": return isHanOrKana
        case "ko": return isHangul
        case "ru": return { (0x0400...0x04FF).contains($0.value) }
        case "th": return { (0x0E00...0x0E7F).contains($0.value) }
        default: return nil
        }
    }
    static func isHanOrKana(_ c: Unicode.Scalar) -> Bool {
        switch c.value {
        case 0x3041...0x30FA, 0x30FC...0x30FF, 0x3400...0x4DBF, 0x4E00...0x9FFF, 0xF900...0xFAFF, 0xFF66...0xFF9D: return true
        default: return false
        }
    }
    static func isHangul(_ c: Unicode.Scalar) -> Bool {
        switch c.value {
        case 0x1100...0x11FF, 0x3130...0x318F, 0xAC00...0xD7AF: return true
        default: return false
        }
    }
}

public struct PageTranslationJob: Equatable, Sendable {
    public var texts: [String]
    /// The words just before these, to understand them by. Only AI services get them.
    public var context: [String]
    /// nil: to be found out.
    public var source: String?
    public var target: String
    public init(texts: [String], context: [String] = [], source: String?, target: String) {
        self.texts = texts; self.context = context; self.source = source; self.target = target
    }
}

/// Why a page wasn't translated, in words for the person. Never holds a key.
public enum PageTranslationError: LocalizedError, Equatable, Sendable {
    /// Refused for now, with the service's own words or the number of its answer.
    case busy(String, String)
    /// As many requests as one day allows.
    case dayLimit(String)
    /// The key is right, but nothing is left to pay with.
    case noCredit(String)
    case badKey(String)
    case noKey(String)
    case declined(String)
    case refused(String, String)
    case unreadable(String)
    case offline(String)
    case unavailable(String)
    public var errorDescription: String? {
        switch self {
        case .busy("Google", let answer): return L("Google is refusing requests from your connection right now (\(answer)). Turn off any VPN or iCloud Private Relay, switch between Wi-Fi and cellular, or choose another translator.")
        case .busy(let name, let reason):
            let text = L("\(name) is getting too many requests. Try again in a minute.")
            return reason.isEmpty ? text : text + "\n" + reason
        case .dayLimit("Gemini"): return L("You've reached Gemini's limit for today. It starts again at midnight in California. Until then, choose another model or translator.")
        case .dayLimit(let name): return L("You've reached \(name)'s limit for today. Until tomorrow, choose another model or translator.")
        case .noCredit(let name): return L("Your \(name) key works, but its account has no credit left. Add credit on \(name)'s website, or choose another translator.")
        case .badKey(let name): return L("\(name) didn't accept your key. Check it in Translate pages.")
        case .noKey(let name): return L("Add your \(name) key first.")
        case .declined(let name): return L("\(name) declined to translate this page.")
        case .refused(let name, let reason): return reason.isEmpty ? L("\(name) couldn't translate this page.") : "\(name): \(reason)"
        case .unreadable(let name): return L("\(name) sent an answer AniNext couldn't read.")
        case .offline(let name): return L("\(name) couldn't be reached. Check your connection.")
        case .unavailable(let reason): return reason
        }
    }
    var isGarbled: Bool { if case .unreadable = self { true } else { false } }
    /// Trying the same page again by itself can help: how long to wait before each new
    /// try, in pauses. A service that counts requests
    /// per minute is given some time.
    var waits: [Int] {
        switch self {
        case .unreadable, .offline: return [1]
        case .busy("Google", _): return [4]
        case .busy: return [4, 16]
        default: return []
        }
    }
}

public protocol PageTranslator: Sendable {
    /// Part of what a saved translation is found by: another service or model translates anew.
    var name: String { get }
    /// For people.
    var title: String { get }
    /// One translation for each text, in order.
    func translate(_ job: PageTranslationJob) async throws -> [String]
}

/// Sends one request. Tests answer without a network.
public typealias PageTranslationSender = @Sendable (URLRequest) async throws -> (Data, Int)

public enum PageTranslationNetwork {
    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 90
        configuration.urlCache = nil
        let session = URLSession(configuration: configuration)
        AppNetworkSessions.shared.register(session)
        return session
    }()
    public static let send: PageTranslationSender = { request in
        let (data, response) = try await session.data(for: request)
        return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
    }
}

private func reply(to request: URLRequest, from name: String, send: PageTranslationSender) async throws -> Data {
    let data: Data, status: Int
    do { (data, status) = try await send(request) }
    catch is CancellationError { throw CancellationError() }
    catch let error as URLError where error.code == .cancelled { throw CancellationError() }
    catch { throw PageTranslationError.offline(name) }
    if (200..<300).contains(status) { return data }
    let reason = serviceMessage(data)
    switch status {
    case 401, 403 where name != "Google": throw PageTranslationError.badKey(name)
    case 402: throw PageTranslationError.noCredit(name)
    case _ where isOutOfCredit(data, reason): throw PageTranslationError.noCredit(name)
    // Gemini names the limit that was reached, OpenAI writes it out.
    case 429 where String(decoding: data, as: UTF8.self).contains("PerDay") || reason.contains("per day"): throw PageTranslationError.dayLimit(name)
    case 403, 429, 503, 529: throw PageTranslationError.busy(name, name == "Google" ? String(status) : reason)
    // Gemini answers a wrong key with 400.
    case 400 where reason.localizedCaseInsensitiveContains("api key"): throw PageTranslationError.badKey(name)
    default: throw PageTranslationError.refused(name, reason)
    }
}
/// OpenAI answers 429 and Claude 400 when an account has nothing left. Gemini says "quota"
/// for its limit per minute too, so that stays a matter of waiting.
private func isOutOfCredit(_ data: Data, _ reason: String) -> Bool {
    let error = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["error"] as? [String: Any]
    if [error?["code"], error?["type"]].contains(where: { ["insufficient_quota", "billing_error", "billing_hard_limit_reached"].contains($0 as? String ?? "") }) { return true }
    return reason.localizedCaseInsensitiveContains("credit balance") || reason.localizedCaseInsensitiveContains("check your plan and billing") && error?["status"] == nil
}
/// The service's own words about an error, cut to a line.
private func serviceMessage(_ data: Data) -> String {
    guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return "" }
    let text = (object["error"] as? [String: Any])?["message"] as? String ?? object["error"] as? String ?? object["message"] as? String ?? ""
    let line = text.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
    return line.count > 160 ? String(line.prefix(160)) + "…" : line
}

public extension PageTranslator {
    var title: String { name }
}

// MARK: Google, without a key

public struct GooglePageTranslator: PageTranslator {
    public let name = "google"
    public let title = "Google"
    static let separator = "\n|||\n"
    /// Longer pages are sent in parts.
    static let limit = 4_500
    private let send: PageTranslationSender
    public init(send: @escaping PageTranslationSender = PageTranslationNetwork.send) { self.send = send }

    public func translate(_ job: PageTranslationJob) async throws -> [String] {
        // Line breaks would come back as sentences of their own.
        let texts = job.texts.map { $0.replacingOccurrences(of: "\n", with: " ") }
        var result: [String] = []
        for part in Self.parts(texts) {
            do { result += try await translate(part, job) }
            catch PageTranslationError.unreadable where part.count > 1 {
                // It sometimes swallows a separator. One by one, each text is its own answer.
                for text in part { result += try await translate([text], job) }
            }
        }
        return result
    }
    static func parts(_ texts: [String]) -> [[String]] {
        var parts: [[String]] = [], length = 0
        for text in texts {
            let added = text.count + separator.count
            if parts.isEmpty || length + added > limit { parts.append([]); length = 0 }
            parts[parts.count - 1].append(text); length += added
        }
        return parts
    }
    private func translate(_ texts: [String], _ job: PageTranslationJob) async throws -> [String] {
        let data = try await reply(to: Self.request(texts, source: job.source, target: job.target), from: "Google", send: send)
        guard let found = Self.read(data, count: texts.count) else { throw PageTranslationError.unreadable("Google") }
        return found
    }
    static func request(_ texts: [String], source: String?, target: String) -> URLRequest {
        var address = URLComponents(string: "https://translate.googleapis.com/translate_a/single")!
        address.queryItems = [.init(name: "client", value: "gtx"), .init(name: "sl", value: PageTranslationLanguage.googleCode(source)),
                              .init(name: "tl", value: PageTranslationLanguage.googleCode(target)), .init(name: "dt", value: "t")]
        var request = URLRequest(url: address.url!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded;charset=UTF-8", forHTTPHeaderField: "Content-Type")
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        let words = texts.joined(separator: separator).addingPercentEncoding(withAllowedCharacters: allowed) ?? ""
        request.httpBody = Data(("q=" + words).utf8)
        return request
    }
    static func read(_ data: Data, count: Int) -> [String]? {
        guard let answer = try? JSONSerialization.jsonObject(with: data) as? [Any], let pieces = answer.first as? [Any] else { return nil }
        let text = pieces.compactMap { ($0 as? [Any])?.first as? String }.joined()
        // The bars come back with spaces between them now and then.
        let marked = text.replacingOccurrences(of: #"\|\s*\|\s*\|"#, with: "\u{1F}", options: .regularExpression)
        let parts = marked.components(separatedBy: "\u{1F}").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        return parts.count == count ? parts : nil
    }
}

// MARK: AI services, with the person's key

public struct AIPageTranslator: PageTranslator {
    public let engine: PageTranslationEngine
    public let model: String
    private let key: String
    private let send: PageTranslationSender
    public var name: String { engine.rawValue + ":" + model }
    public var title: String { engine.title }
    public init(engine: PageTranslationEngine, model: String, key: String, send: @escaping PageTranslationSender = PageTranslationNetwork.send) {
        self.engine = engine; self.model = model; self.key = key; self.send = send
    }

    public func translate(_ job: PageTranslationJob) async throws -> [String] {
        guard !key.isEmpty, !model.isEmpty else { throw PageTranslationError.noKey(engine.title) }
        guard !job.texts.isEmpty else { return [] }
        var found = try await ask(job)
        let left = job.texts.indices.filter { found[$0] == nil }
        if !left.isEmpty {
            // Now and then one balloon is left out. Only that one is asked for again, and
            // the page isn't lost over it.
            var rest = job
            rest.texts = left.map { job.texts[$0] }
            do { for (index, text) in try await ask(rest) { found[left[index]] = text } }
            catch is CancellationError { throw CancellationError() }
            catch {}
        }
        // Empty: not translated. The page keeps its own words there.
        return job.texts.indices.map { index in found[index].map { $0.isEmpty ? job.texts[index] : $0 } ?? "" }
    }
    /// The translations by their place in the job; some may be missing, but not all.
    private func ask(_ job: PageTranslationJob) async throws -> [Int: String] {
        let request = try Self.request(engine: engine, model: model, key: key, instructions: Self.instructions(job), message: Self.message(job))
        let data = try await reply(to: request, from: engine.title, send: send)
        let found = Self.read(try Self.answer(in: data, engine: engine), count: job.texts.count)
        guard !found.isEmpty else { throw PageTranslationError.unreadable(engine.title) }
        return found
    }

    static func instructions(_ job: PageTranslationJob) -> String {
        let source = PageTranslationLanguage.promptName(job.source), target = PageTranslationLanguage.promptName(job.target)
        return """
        You translate speech balloons and captions from a comic page, in reading order, from \(source) into \(target).
        Reply with JSON only, in exactly this form: {"t":[{"id":1,"text":"..."}]}, with one entry for every id you were given, in the same order, and nothing else.
        Rules:
        - Write natural, idiomatic \(target), the way a professional comic translator would: keep the tone, and restructure sentences instead of translating word for word.
        - Keep it about as short as the original, so it fits its balloon.
        - The words were read from a picture and can contain misread characters: translate what was meant.
        - Keep names of people and places, written as is usual in \(target).
        - Leave nothing in \(source) except names. Don't add notes, explanations or romanisation, and don't merge or split entries.
        - "context" holds what was said just before, for reference only: don't translate or return it.
        """
    }
    static func message(_ job: PageTranslationJob) -> String {
        var value: [String: Any] = ["t": job.texts.enumerated().map { ["id": $0.offset + 1, "text": $0.element] as [String: Any] }]
        if !job.context.isEmpty { value["context"] = job.context }
        let data = (try? JSONSerialization.data(withJSONObject: value, options: [.sortedKeys, .withoutEscapingSlashes])) ?? Data()
        return String(decoding: data, as: UTF8.self)
    }

    /// Only fields every current model of a service takes. How random an answer may be
    /// (`temperature`) is left out on purpose: newer models refuse the whole request for it.
    static func request(engine: PageTranslationEngine, model: String, key: String, instructions: String, message: String) throws -> URLRequest {
        var request = try authorized(engine, key: key, path: engine == .claude ? "/messages" : engine == .chatGPT ? "/chat/completions" : "/models/\(model):generateContent")
        let body: [String: Any]
        switch engine {
        case .claude:
            // Current models think before they answer, and that counts as part of the answer.
            var value: [String: Any] = ["model": model, "max_tokens": 16_000, "system": instructions, "messages": [["role": "user", "content": message]]]
            if PageTranslationModels.takesEffort(model) { value["output_config"] = ["effort": "low"] }
            body = value
        case .chatGPT:
            body = ["model": model, "messages": [["role": "system", "content": instructions], ["role": "user", "content": message]]]
        case .gemini:
            body = ["systemInstruction": ["parts": [["text": instructions]]], "contents": [["role": "user", "parts": [["text": message]]]],
                    "generationConfig": ["responseMimeType": "application/json"]]
        case .google, .device, .intelligence, .local: throw PageTranslationError.unavailable("")
        }
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body, options: [.sortedKeys, .withoutEscapingSlashes])
        return request
    }
    static func authorized(_ engine: PageTranslationEngine, key: String, path: String, query: [URLQueryItem] = []) throws -> URLRequest {
        let base: String
        switch engine {
        case .claude: base = "https://api.anthropic.com/v1"
        case .chatGPT: base = "https://api.openai.com/v1"
        case .gemini: base = "https://generativelanguage.googleapis.com/v1beta"
        case .google, .device, .intelligence, .local: throw PageTranslationError.unavailable("")
        }
        guard var address = URLComponents(string: base + path) else { throw PageTranslationError.unavailable("") }
        if !query.isEmpty { address.queryItems = query }
        guard let url = address.url else { throw PageTranslationError.unavailable("") }
        var request = URLRequest(url: url)
        switch engine {
        case .claude:
            request.setValue(key, forHTTPHeaderField: "x-api-key")
            request.setValue("2026-10-21", forHTTPHeaderField: "anthropic-version")
        case .chatGPT: request.setValue("Bearer " + key, forHTTPHeaderField: "Authorization")
        default: request.setValue(key, forHTTPHeaderField: "x-goog-api-key")
        }
        return request
    }

    /// The words of the answer, or why there are none.
    static func answer(in data: Data, engine: PageTranslationEngine) throws -> String {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw PageTranslationError.unreadable(engine.title) }
        var text: String?
        switch engine {
        case .claude:
            if object["stop_reason"] as? String == "refusal" { throw PageTranslationError.declined(engine.title) }
            let blocks = object["content"] as? [[String: Any]] ?? []
            text = blocks.filter { $0["type"] as? String == "text" }.compactMap { $0["text"] as? String }.joined()
        case .chatGPT:
            let choice = (object["choices"] as? [[String: Any]])?.first, message = choice?["message"] as? [String: Any]
            if message?["refusal"] is String || choice?["finish_reason"] as? String == "content_filter" { throw PageTranslationError.declined(engine.title) }
            text = message?["content"] as? String
        case .gemini:
            let candidate = (object["candidates"] as? [[String: Any]])?.first
            let parts = (candidate?["content"] as? [String: Any])?["parts"] as? [[String: Any]] ?? []
            // Parts marked `thought` are its notes to itself.
            text = parts.filter { $0["thought"] as? Bool != true }.compactMap { $0["text"] as? String }.joined()
            let blocked = (object["promptFeedback"] as? [String: Any])?["blockReason"] != nil
            let stopped = ["SAFETY", "PROHIBITED_CONTENT", "BLOCKLIST", "RECITATION"].contains(candidate?["finishReason"] as? String ?? "")
            if text?.isEmpty != false, blocked || stopped { throw PageTranslationError.declined(engine.title) }
        case .google, .device, .intelligence, .local: break
        }
        guard let text, !text.isEmpty else { throw PageTranslationError.unreadable(engine.title) }
        return text
    }

    /// Every translation that can be made out, by its place. It doesn't matter what is
    /// around them: other words, a list without its name, or an answer that was cut off.
    static func read(_ text: String, count: Int) -> [Int: String] {
        struct Entry: Decodable {
            let id: Int, text: String
            enum CodingKeys: CodingKey { case id, text }
            init(from decoder: Decoder) throws {
                let values = try decoder.container(keyedBy: CodingKeys.self)
                text = try values.decode(String.self, forKey: .text)
                if let number = try? values.decode(Int.self, forKey: .id) { id = number }
                else if let number = Int(try values.decode(String.self, forKey: .id)) { id = number }
                else { throw DecodingError.dataCorruptedError(forKey: .id, in: values, debugDescription: "") }
            }
        }
        var found: [Int: String] = [:], twice = Set<Int>(), start = text.startIndex
        while let open = text[start...].firstIndex(of: "{") {
            start = text.index(after: open)
            guard let close = matchingBrace(in: text, from: open),
                  let entry = try? JSONDecoder().decode(Entry.self, from: Data(text[open...close].utf8)) else { continue }
            start = text.index(after: close)
            // Counted from nought, every text would land in its neighbour's balloon.
            if entry.id == 0 { return [:] }
            guard (1...max(1, count)).contains(entry.id) else { continue }
            if found[entry.id - 1] != nil { twice.insert(entry.id - 1) }
            found[entry.id - 1] = entry.text.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        // Two answers for one balloon: there's no telling which is meant.
        return found.filter { !twice.contains($0.key) }
    }
    private static func matchingBrace(in text: String, from open: String.Index) -> String.Index? {
        var depth = 0, quoted = false, escaped = false, index = open
        while index < text.endIndex {
            let c = text[index]
            if quoted {
                if escaped { escaped = false } else if c == "\\" { escaped = true } else if c == "\"" { quoted = false }
            } else if c == "\"" { quoted = true } else if c == "{" { depth += 1 } else if c == "}" {
                depth -= 1
                if depth == 0 { return index }
            }
            index = text.index(after: index)
        }
        return nil
    }
}

// MARK: Models

/// The models a key can use. Names change every few months, so the service is asked for
/// them, and the one to start with is found by its size: the small, cheap one is good at this.
public enum PageTranslationModels {
    public static func list(_ engine: PageTranslationEngine, key: String, send: PageTranslationSender = PageTranslationNetwork.send) async throws -> [String] {
        let query: [URLQueryItem]
        switch engine {
        case .claude: query = [.init(name: "limit", value: "100")]
        case .gemini: query = [.init(name: "pageSize", value: "200")]
        default: query = []
        }
        let data = try await reply(to: AIPageTranslator.authorized(engine, key: key, path: "/models", query: query), from: engine.title, send: send)
        let found = names(in: data, engine: engine)
        guard !found.isEmpty else { throw PageTranslationError.unreadable(engine.title) }
        return found
    }
    /// Those that write text, newest first.
    static func names(in data: Data, engine: PageTranslationEngine) -> [String] {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [] }
        var names: [String] = []
        for entry in object["data"] as? [[String: Any]] ?? object["models"] as? [[String: Any]] ?? [] {
            if let methods = entry["supportedGenerationMethods"] as? [String], !methods.contains("generateContent") { continue }
            guard var name = entry["id"] as? String ?? entry["name"] as? String else { continue }
            if name.hasPrefix("models/") { name.removeFirst(7) }
            if writesText(name, engine: engine), !names.contains(name) { names.append(name) }
        }
        return names.sorted { left, right in
            let a = version(left), b = version(right)
            return a == b ? left < right : b.lexicographicallyPrecedes(a)
        }
    }
    private static func writesText(_ name: String, engine: PageTranslationEngine) -> Bool {
        let family = engine == .claude ? "claude-" : engine == .chatGPT ? "gpt-" : "gemini-"
        guard name.hasPrefix(family) else { return false }
        return !["audio", "realtime", "transcribe", "tts", "image", "search", "codex", "instruct", "live", "embedding", "vision", "robotics", "computer", "native"]
            .contains { name.contains($0) }
    }
    /// The cheap, quick one of the newest generation.
    public static func recommended(_ names: [String], engine: PageTranslationEngine) -> String? {
        let sizes: [String]
        switch engine {
        case .claude: sizes = ["haiku", "sonnet", "opus"]
        case .chatGPT: sizes = ["luna", "mini", "nano"]
        case .gemini: sizes = ["flash-lite", "flash", "pro"]
        case .google, .device, .intelligence, .local: return nil
        }
        // Without the ones that are a trial, or pinned to a day.
        let steady = names.filter { !$0.contains("preview") && !$0.contains("exp") && !$0.contains("latest") && !hasDate($0) }
        for names in [steady, names] {
            for size in sizes {
                if let best = names.filter({ $0.contains(size) }).max(by: { version($0).lexicographicallyPrecedes(version($1)) }) { return best }
            }
        }
        return steady.first ?? names.first
    }
    /// "claude-haiku-5-5" is [5, 5] and "gpt-5.4-mini" is [5, 4]; a date isn't part of it.
    static func version(_ name: String) -> [Int] {
        name.split { !$0.isNumber }.filter { $0.count <= 2 }.prefix(2).compactMap { Int($0) }
    }
    private static func hasDate(_ name: String) -> Bool { name.range(of: #"-(\d{8}|\d{4}-\d{2}-\d{2}|\d{3,4})$"#, options: .regularExpression) != nil }
    /// Claude models before 4.6 refuse a request that says how much effort to spend.
    static func takesEffort(_ model: String) -> Bool {
        let number = version(model)
        return !number.lexicographicallyPrecedes([4, 6]) && !model.hasPrefix("claude-3")
    }
}
