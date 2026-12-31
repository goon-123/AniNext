import Foundation

// Who translates when the chosen translator can't: the next free one, until the first is
// back. A paid one is never used unless the person chose it.

public extension PageTranslationEngine {
    /// The free ones, best first. This is also the order they stand in for each other.
    static let free: [PageTranslationEngine] = [.gemini, .google, .local, .intelligence, .device]
    static let paid: [PageTranslationEngine] = [.chatGPT, .claude]
    /// Sends nothing anywhere.
    var isLocal: Bool { self == .device || self == .intelligence || self == .local }
    /// Who is asked, in order. Words that were to stay on this device stay there.
    static func turns(startingWith chosen: PageTranslationEngine, switching: Bool, ready: (PageTranslationEngine) -> Bool) -> [PageTranslationEngine] {
        guard switching else { return [chosen] }
        return [chosen] + free.filter { $0 != chosen && (!chosen.isLocal || $0.isLocal) && ready($0) }
    }
}

public extension PageTranslationError {
    /// Why someone else is translating, in a few words.
    var brief: String {
        switch self {
        case .busy(let name, _): return L("\(name) is busy.")
        case .dayLimit(let name): return L("\(name)'s limit for today is reached.")
        case .noCredit(let name): return L("Your \(name) account has no credit left.")
        case .declined(let name): return L("\(name) declined to translate this page.")
        case .unreadable(let name): return L("\(name) sent an answer AniNext couldn't read.")
        case .offline(let name): return L("\(name) couldn't be reached.")
        case .refused(let name, _): return L("\(name) couldn't translate this page.")
        case .badKey, .noKey, .unavailable: return errorDescription ?? ""
        }
    }
    /// How long to leave a translator alone; nil when only this page was the trouble.
    func rest(from now: Date = Date()) -> Date? {
        switch self {
        case .busy, .offline: return now.addingTimeInterval(60)
        case .noCredit: return now.addingTimeInterval(3600)
        case .refused: return now.addingTimeInterval(600)
        case .dayLimit("Gemini"):
            // Google counts a day by the clock in California.
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TimeZone(identifier: "America/Los_Angeles") ?? .current
            return calendar.nextDate(after: now, matching: DateComponents(hour: 0, minute: 0), matchingPolicy: .nextTime) ?? now.addingTimeInterval(3600)
        case .dayLimit: return now.addingTimeInterval(3600)
        case .declined, .unreadable, .unavailable, .badKey, .noKey: return nil
        }
    }
}

/// Which translators are left alone for now, and why.
public final class PageTranslationRests: @unchecked Sendable {
    public struct Rest: Equatable, Sendable { public let until: Date; public let reason: PageTranslationError }
    private let lock = NSLock()
    private var all: [String: Rest] = [:]
    public init() {}
    public func rest(_ name: String, now: Date = Date()) -> Rest? { lock.withLock { all[name].flatMap { $0.until > now ? $0 : nil } } }
    public func add(_ name: String, _ reason: PageTranslationError, now: Date = Date()) {
        if let until = reason.rest(from: now) { lock.withLock { all[name] = Rest(until: until, reason: reason) } }
    }
    public func clear() { lock.withLock { all.removeAll() } }
}

/// For small models on the device: one balloon at a time, and a look at what came back.
/// The wording and the checks follow Yorin's trials (docs/translation-small-models.md in
/// https://github.com/yorinapp/yorin, Apache License 2.0).
public enum PlainPageTranslation {
    public static func instructions(_ job: PageTranslationJob) -> String {
        "You translate comic dialogue from \(PageTranslationLanguage.promptName(job.source)) to \(PageTranslationLanguage.promptName(job.target)). Reply with the translation only."
    }
    /// The translation in a reply, or nil when it isn't one.
    public static func clean(_ reply: String, of original: String, _ job: PageTranslationJob) -> String? {
        // What it thought before answering, also when that's all there is.
        let said = reply.replacingOccurrences(of: #"<think>[\s\S]*?(</think>|$)"#, with: "", options: .regularExpression)
        var text = said.trimmingCharacters(in: .whitespacesAndNewlines)
        if let gap = text.range(of: "\n\n") { text = String(text[..<gap.lowerBound]) }
        text = text.replacingOccurrences(of: "\n", with: " ")
        for (open, close) in [("\"", "\""), ("“", "”"), ("「", "」")] where text.count > 2 && text.hasPrefix(open) && text.hasSuffix(close) && !original.hasPrefix(open) {
            text = String(text.dropFirst().dropLast())
        }
        guard !text.isEmpty, text.count <= original.count * 6 + 40 else { return nil }
        // Still in the language of the page, or in another one it wasn't asked for.
        if PageTranslationLanguage.ownScript(job.target) == nil,
           ["ja", "ko", "ru", "th"].compactMap(PageTranslationLanguage.ownScript).contains(where: { text.unicodeScalars.contains(where: $0) }) { return nil }
        return text
    }
}

/// Translators that stand in for each other.
public struct PageTranslationTurns: Sendable {
    public struct Answer: Equatable, Sendable {
        public let texts: [String]
        /// Who translated in place of the chosen one, and why; nil when nobody had to.
        public var standIn: String?
        public var reason: PageTranslationError?
    }
    public let translators: [any PageTranslator]
    public let rests: PageTranslationRests
    public init(_ translators: [any PageTranslator], rests: PageTranslationRests = .init()) { self.translators = translators; self.rests = rests }

    /// `key` names the saved answer of one translator.
    public func translate(_ job: PageTranslationJob, key: (String) -> String, archive: PageTranslationArchive, pause: Duration = .seconds(1)) async throws -> Answer {
        var reason: PageTranslationError?
        for (index, translator) in translators.enumerated() {
            let key = key(translator.name)
            func answer(_ texts: [String]) -> Answer { .init(texts: texts, standIn: index == 0 ? nil : translator.title, reason: index == 0 ? nil : reason) }
            if let saved = await archive.value([String].self, for: key), saved.count == job.texts.count { return answer(saved) }
            // With nobody else to ask, it's asked anyway.
            if translators.count > 1, let rest = rests.rest(translator.name) { reason = reason ?? rest.reason; continue }
            do {
                return answer(try await translator.translate(job, key: key, archive: archive, pause: pause, patient: translators.count == 1))
            } catch let error as PageTranslationError {
                // A wrong key is the person's to put right.
                switch error { case .badKey, .noKey: if index == 0 { throw error }; default: break }
                rests.add(translator.name, error)
                reason = reason ?? error
            }
        }
        throw reason ?? PageTranslationError.unavailable("")
    }
}
