import Foundation

/// Words found on pages and their translations, kept so a page read again costs nothing.
/// Lives in the caches folder: never in a backup or sync, and iOS may clear it.
public actor PageTranslationArchive {
    private let folder: URL
    private let limit: Int
    private let files = FileManager.default
    private var written = 0

    public init(folder: URL, limit: Int = 60_000_000) { self.folder = folder; self.limit = limit }
    private func place(_ key: String) -> URL { folder.appendingPathComponent(key + ".json") }

    public func value<T: Decodable>(_ type: T.Type, for key: String) -> T? {
        guard let data = try? Data(contentsOf: place(key)) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }
    public func store<T: Encodable>(_ value: T, for key: String) {
        guard let data = try? JSONEncoder().encode(value) else { return }
        try? files.createDirectory(at: folder, withIntermediateDirectories: true)
        try? data.write(to: place(key), options: .atomic)
        written += 1
        if written % 200 == 0 { trim() }
    }
    public func size() -> Int { entries().reduce(0) { $0 + $1.size } }
    public func clear() { try? files.removeItem(at: folder) }

    private func entries() -> [(url: URL, size: Int, date: Date)] {
        let keys: Set<URLResourceKey> = [.fileSizeKey, .contentModificationDateKey]
        return ((try? files.contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(keys))) ?? []).compactMap { url in
            guard let values = try? url.resourceValues(forKeys: keys) else { return nil }
            return (url, values.fileSize ?? 0, values.contentModificationDate ?? .distantPast)
        }
    }
    /// Oldest first, down to three quarters of the limit.
    func trim() {
        var all = entries(), total = all.reduce(0) { $0 + $1.size }
        guard total > limit else { return }
        all.sort { $0.date < $1.date }
        for entry in all where total > limit * 3 / 4 {
            try? files.removeItem(at: entry.url); total -= entry.size
        }
    }
}

public extension PageTextLayout {
    /// The language of a page whose source doesn't say, told by its letters. nil when it's
    /// written in the Latin alphabet, which many languages share.
    static func language(of lines: [PageTextLine]) -> String? {
        var hangul = 0, kana = 0, han = 0, cyrillic = 0, thai = 0, other = 0
        for scalar in lines.lazy.flatMap(\.text.unicodeScalars) {
            switch scalar.value {
            case 0xAC00...0xD7AF, 0x3130...0x318F: hangul += 1
            case 0x3041...0x3096, 0x30A1...0x30FA: kana += 1
            case 0x3400...0x4DBF, 0x4E00...0x9FFF: han += 1
            case 0x0400...0x04FF: cyrillic += 1
            case 0x0E00...0x0E7F: thai += 1
            default: if scalar.properties.isAlphabetic { other += 1 }
            }
        }
        let found = [("ko", hangul), ("ja", kana > 0 ? kana + han : 0), ("zh-Hans", kana > 0 ? 0 : han), ("ru", cyrillic), ("th", thai)]
            .max { $0.1 < $1.1 }
        // A website's address on the page has more letters than a short balloon.
        guard let found, found.1 >= 2, found.1 * 6 >= other else { return nil }
        return found.0
    }
    /// The blocks worth translating: with letters, and in the language being read. A
    /// website's name or a page number stays as it is.
    static func translatable(_ blocks: [PageTextBlock], source: String?) -> [PageTextBlock] {
        let own = PageTranslationLanguage.ownScript(source)
        return blocks.filter { block in
            let letters = block.text.unicodeScalars.filter(\.properties.isAlphabetic)
            guard !letters.isEmpty else { return false }
            guard let own else { return letters.count > 1 && !looksLikeAddress(block.text) }
            return letters.contains(where: own)
        }
    }
    private static func looksLikeAddress(_ text: String) -> Bool {
        text.range(of: #"^\S*(www\.|https?:|\.(com|net|org|io|me|to|cc)\b)\S*$"#, options: [.regularExpression, .caseInsensitive]) != nil
    }
    /// Japanese pages are read right to left. A page much taller than wide is a strip, read downwards.
    static func readingOrder(source: String?, width: Double, height: Double) -> PageReadingOrder {
        if height > width * 2.2 { return .webtoon }
        return source == "ja" ? .manga : .comic
    }
}

public extension PageTranslator {
    /// The saved answer for `key`, or a new one, asked for again when the first was cut
    /// off or garbled, or the service wanted a moment. Without patience a service that
    /// wants a moment isn't waited for: someone else is ready.
    func translate(_ job: PageTranslationJob, key: String, archive: PageTranslationArchive, pause: Duration = .seconds(1), patient: Bool = true) async throws -> [String] {
        if let saved = await archive.value([String].self, for: key), saved.count == job.texts.count { return saved }
        var answer: [String] = [], tries = 0
        while true {
            do { answer = try await translate(job); break }
            catch let error as PageTranslationError where tries < error.waits.count && (patient || error.isGarbled) {
                try await Task.sleep(for: pause * error.waits[tries])
                tries += 1
            }
        }
        guard answer.count == job.texts.count else { throw PageTranslationError.unreadable(name) }
        // A single empty answer isn't worth losing the page for, but it's asked for again
        // the next time the page is read.
        let whole = !answer.contains(where: \.isEmpty)
        for index in answer.indices where answer[index].isEmpty { answer[index] = job.texts[index] }
        if whole { await archive.store(answer, for: key) }
        return answer
    }
}
