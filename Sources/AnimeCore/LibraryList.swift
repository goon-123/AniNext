import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif

/// A library without sources: titles as text or JSON, or a list from a tracker.
public enum LibraryList {
    static let sourceID = "titles"

    /// One title of a list.
    struct Title {
        var name: String
        var author = ""
        var cover = ""
        var description = ""
        var readThrough: Double?
        var categories: [String] = []
        var adult = false
    }

    static func text(_ data: Data) -> String? {
        guard data.count <= 32 << 20, !data.contains(0), let text = String(data: data, encoding: .utf8) else { return nil }
        return text.hasPrefix("\u{FEFF}") ? String(text.dropFirst()) : text
    }

    /// Titles, one per line, or JSON, or MyAnimeList's export.
    public static func read(_ text: String) throws -> LibraryBackup {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("<"), trimmed.contains("<myanimelist>") { return try myAnimeList(Data(trimmed.utf8)) }
        if trimmed.hasPrefix("[") || trimmed.hasPrefix("{") {
            // A title can start with a bracket too.
            if let value = try? JSONSerialization.jsonObject(with: Data(trimmed.utf8)) { return try backup(.list, titles(in: value)) }
            if trimmed.hasPrefix("{") { throw LibraryBackupError.damaged("JSON") }
        }
        return try backup(.list, lines(trimmed))
    }

    static func backup(_ format: LibraryBackup.Format, _ titles: [Title]) throws -> LibraryBackup {
        var seen = Set<String>(), categories: [String] = []
        var series: [LibraryBackup.Series] = []
        for title in titles.prefix(5000) {
            let name = String(title.name.split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(300))
            let key = SavedIdentity.normalize(name)
            guard !name.isEmpty, seen.insert(key.isEmpty ? name : key).inserted else { continue }
            var item = LibraryBackup.Series(sourceID: sourceID, url: "title:" + (key.isEmpty ? name : key), title: name, author: title.author,
                                            description: title.description, thumbnailURL: title.cover, categories: title.categories)
            item.readThrough = title.readThrough.flatMap { $0.isFinite && $0 > 0 && $0 < 1_000_000 ? $0 : nil }
            item.adult = title.adult
            categories += title.categories
            series.append(item)
        }
        guard !series.isEmpty else { throw LibraryBackupError.empty }
        let names = LibraryBackupReader.unique(categories)
        return LibraryBackup(format: format, sources: [.init(id: sourceID, name: tr("No source yet (a title)", or: "No source yet"))],
                             categories: names.enumerated().map { .init(name: $0.element, order: $0.offset) }, series: series)
    }

    // MARK: Text

    /// "Title" or "Title | 45", which means read up to chapter 45.
    static func lines(_ text: String) -> [Title] {
        var lines = text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        for bullet in ["- ", "* ", "• "] where lines.allSatisfy({ $0.hasPrefix(bullet) }) { lines = lines.map { String($0.dropFirst(2)) } }
        // "1. One Piece" is a numbered list only when every line counts on.
        let numbered = lines.enumerated().compactMap { index, line -> String? in
            for mark in [". ", ") "] where line.hasPrefix("\(index + 1)" + mark) { return String(line.dropFirst("\(index + 1)".count + 2)) }
            return nil
        }
        if lines.count > 1, numbered.count == lines.count { lines = numbered }
        return lines.map { line in
            guard let bar = line.lastIndex(where: { $0 == "|" || $0 == "\t" }) else { return Title(name: line) }
            let tail = line[line.index(after: bar)...].filter { $0.isNumber || $0 == "." }.drop { $0 == "." }
            guard let number = Double(String(tail)) else { return Title(name: line) }
            var title = Title(name: line[..<bar].trimmingCharacters(in: .whitespaces))
            title.readThrough = number
            return title
        }
    }

    // MARK: JSON

    /// Titles as text or objects, in a list or under any name in an object.
    static func titles(in value: Any) -> [Title] {
        if let list = value as? [Any] {
            return list.compactMap { item in
                if let name = item as? String { return Title(name: name) }
                return (item as? [String: Any]).flatMap(title)
            }
        }
        guard let object = value as? [String: Any] else { return [] }
        let known = ["series", "library", "manga", "titles", "items", "entries", "data", "list"]
        let keys = known.filter { object[$0] != nil } + object.keys.filter { !known.contains($0) }.sorted()
        for key in keys { if let list = object[key] as? [Any] { let found = titles(in: list); if !found.isEmpty { return found } } }
        return title(object).map { [$0] } ?? []
    }

    private static func title(_ object: [String: Any]) -> Title? {
        func text(_ keys: String...) -> String? {
            for key in keys {
                if let value = object[key] as? String, !value.isEmpty { return value }
                // A title in several languages.
                if let value = object[key] as? [String: Any] {
                    for name in ["english", "en", "userPreferred", "romaji"] { if let text = value[name] as? String, !text.isEmpty { return text } }
                }
                if let value = (object[key] as? [Any])?.first as? String, !value.isEmpty { return value }
            }
            return nil
        }
        func number(_ keys: String...) -> Double? {
            for key in keys {
                if let value = object[key] as? Double { return value }
                if let value = object[key] as? Int { return Double(value) }
                if let value = object[key] as? String, let parsed = Double(value) { return parsed }
            }
            return nil
        }
        guard let name = text("title", "name", "titles") else { return nil }
        var title = Title(name: name)
        title.author = text("author", "authors") ?? ""
        title.cover = text("cover", "coverURL", "thumbnail", "thumbnailUrl", "image").flatMap { $0.lowercased().hasPrefix("http") ? $0 : nil } ?? ""
        title.description = text("description") ?? ""
        title.readThrough = number("lastChapterRead", "readThrough", "progress", "chaptersRead", "chapter")
        title.categories = object["categories"] as? [String] ?? []
        title.adult = object["adult"] as? Bool ?? false
        return title
    }

    // MARK: MyAnimeList

    /// The file from myanimelist.net's export page, for its manga list.
    static func myAnimeList(_ data: Data) throws -> LibraryBackup {
        let reader = MyAnimeListReader()
        let parser = XMLParser(data: data)
        parser.shouldResolveExternalEntities = false
        parser.delegate = reader
        guard parser.parse() || !reader.titles.isEmpty else { throw LibraryBackupError.damaged("MyAnimeList export") }
        return try backup(.myAnimeList, reader.titles)
    }
}

private final class MyAnimeListReader: NSObject, XMLParserDelegate {
    var titles: [LibraryList.Title] = []
    private var fields: [String: String]?
    private var text = ""

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String] = [:]) {
        text = ""
        if name == "manga" { fields = [:] }
    }
    func parser(_ parser: XMLParser, foundCharacters string: String) { text += string }
    func parser(_ parser: XMLParser, foundCDATA block: Data) { text += String(decoding: block, as: UTF8.self) }
    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        guard var current = fields else { return }
        if name == "manga" {
            var title = LibraryList.Title(name: current["manga_title"] ?? "")
            title.readThrough = current["my_read_chapters"].flatMap(Double.init)
            title.categories = [current["my_status"].map(Self.status)].compactMap { $0 }.filter { !$0.isEmpty }
            titles.append(title)
            fields = nil
        } else {
            current[name] = text.trimmingCharacters(in: .whitespacesAndNewlines)
            fields = current
        }
    }
    /// The same names as AniList's. They become the person's own categories, so in their language.
    private static func status(_ text: String) -> String {
        tr(["plan to read": "Planning", "on-hold": "Paused"][text.lowercased()] ?? text)
    }
}

// MARK: AniList

/// A person's manga list on AniList, by its public name.
enum AniListMangaList {
    static let query = """
    query ($name: String) {
      MediaListCollection(userName: $name, type: MANGA) {
        lists { isCustomList entries { status progress media { format isAdult title { english romaji userPreferred } coverImage { large } } } }
      }
    }
    """
    struct Response: Decodable, Sendable {
        struct Collection: Decodable, Sendable { let lists: [List]? }
        struct List: Decodable, Sendable { let entries: [Entry]? }
        struct Entry: Decodable, Sendable { let status: String?; let progress: Int?; let media: Media? }
        struct Media: Decodable, Sendable { let format: String?; let isAdult: Bool?; let title: Title?; let coverImage: Cover? }
        struct Title: Decodable, Sendable { let english: String?; let romaji: String?; let userPreferred: String? }
        struct Cover: Decodable, Sendable { let large: String? }
        let MediaListCollection: Collection?
    }

    static func backup(_ response: Response) throws -> LibraryBackup {
        let names = ["CURRENT": "Reading", "REPEATING": "Reading", "PLANNING": "Planning", "COMPLETED": "Completed", "DROPPED": "Dropped", "PAUSED": "Paused"]
        let entries = (response.MediaListCollection?.lists ?? []).flatMap { $0.entries ?? [] }
        let titles = entries.compactMap { entry -> LibraryList.Title? in
            // AniList keeps novels in the same list; manga sources don't have them.
            guard let media = entry.media, media.format != "NOVEL",
                  let name = [media.title?.english, media.title?.userPreferred, media.title?.romaji].compactMap({ $0 }).first(where: { !$0.isEmpty }) else { return nil }
            var title = LibraryList.Title(name: name)
            title.cover = media.coverImage?.large ?? ""
            title.readThrough = entry.progress.map(Double.init)
            title.categories = [entry.status.flatMap { names[$0] }].compactMap { $0.map(tr) }
            title.adult = media.isAdult ?? false
            return title
        }
        return try LibraryList.backup(.aniList, titles)
    }
}
