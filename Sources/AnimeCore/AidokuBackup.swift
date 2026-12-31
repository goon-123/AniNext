import Foundation

/// Aidoku's `.aib` backup: a property list, or JSON in old versions.
///
/// It can also hold Aidoku's settings and sign-ins. Those aren't declared here,
/// so they are never decoded, and never written.
struct AidokuBackup: Codable {
    struct Manga: Codable {
        var id: String
        var sourceId: String
        var title: String
        var author: String?
        var artist: String?
        var desc: String?
        var tags: [String]?
        var cover: String?
        var url: String?
        // Aidoku needs these three to open a backup.
        var status: Int
        var nsfw: Int
        var viewer: Int
    }
    struct Library: Codable {
        var lastOpened: Date
        var lastUpdated: Date
        var lastRead: Date?
        var dateAdded: Date
        var categories: [String]?
        var mangaId: String
        var sourceId: String
    }
    struct History: Codable {
        var dateRead: Date
        var sourceId: String
        var chapterId: String
        var mangaId: String
        /// The page it stopped at, counting from 1; -1 or 0 for none.
        var progress: Int?
        var total: Int?
        var completed: Bool
    }
    struct Chapter: Codable {
        var sourceId: String
        var mangaId: String
        var id: String
        var title: String?
        var lang: String
        var chapter: Float?
        var volume: Float?
        /// 0 is the newest.
        var sourceOrder: Int
    }
    /// A name, or since version 0.8 also an object with its place in the list.
    struct Category: Codable {
        var title: String?
        var sort: Int?
        init(title: String, sort: Int) { self.title = title; self.sort = sort }
        init(from decoder: Decoder) throws {
            if let name = try? decoder.singleValueContainer().decode(String.self) { title = name; return }
            let c = try decoder.container(keyedBy: CodingKeys.self)
            title = try? c.decodeIfPresent(String.self, forKey: .title)
            sort = try? c.decodeIfPresent(Int.self, forKey: .sort)
        }
        /// The plain name opens in every version of Aidoku.
        func encode(to encoder: Encoder) throws {
            var c = encoder.singleValueContainer()
            try c.encode(title ?? "")
        }
        private enum CodingKeys: String, CodingKey { case title, sort }
    }

    var library: [Library]?
    var history: [History]?
    var manga: [Manga]?
    var chapters: [Chapter]?
    var categories: [Category]?
    var sources: [String]?
    var date: Date
    var name: String?

    private enum CodingKeys: String, CodingKey { case library, history, manga, chapters, categories, sources, date, name }
    init(date: Date) { self.date = date }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func list<T: Decodable>(_ type: T.Type, _ key: CodingKeys) throws -> [T]? {
            try c.decodeIfPresent([Lossy<T>].self, forKey: key)?.compactMap(\.value)
        }
        library = try list(Library.self, .library); history = try list(History.self, .history)
        manga = try list(Manga.self, .manga); chapters = try list(Chapter.self, .chapters)
        categories = try list(Category.self, .categories)
        date = try c.decodeIfPresent(Date.self, forKey: .date) ?? Date(timeIntervalSince1970: 0)
        name = try? c.decodeIfPresent(String.self, forKey: .name)
    }

    /// One damaged entry doesn't cost the whole library.
    struct Lossy<Value: Decodable>: Decodable {
        let value: Value?
        init(from decoder: Decoder) throws { value = try? Value(from: decoder) }
    }

    // MARK: Reading

    /// A JSON file that is an Aidoku backup, not a list of titles.
    static func looksRight(_ text: String) -> Bool {
        text.contains("\"mangaId\"") && text.contains("\"sourceId\"")
    }

    static func read(_ data: Data) throws -> LibraryBackup {
        let backup: AidokuBackup
        if data.starts(with: Data("bplist".utf8)) || data.first == 0x3C {
            guard let value = try? PropertyListDecoder().decode(AidokuBackup.self, from: data) else { throw LibraryBackupError.damaged("Aidoku library") }
            backup = value
        } else {
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .secondsSince1970
            guard let value = try? decoder.decode(AidokuBackup.self, from: data) else { throw LibraryBackupError.damaged("Aidoku library") }
            backup = value
        }
        return try backup.converted()
    }

    private struct Key: Hashable { let source: String; let manga: String }

    private func converted() throws -> LibraryBackup {
        let saved = Dictionary((library ?? []).map { (Key(source: $0.sourceId, manga: $0.mangaId), $0) }, uniquingKeysWith: { first, _ in first })
        let read = Dictionary(grouping: history ?? []) { Key(source: $0.sourceId, manga: $0.mangaId) }
        let listed = Dictionary(grouping: chapters ?? []) { Key(source: $0.sourceId, manga: $0.mangaId) }
        var seen = Set<Key>()
        var series: [LibraryBackup.Series] = []
        for manga in manga ?? [] {
            let key = Key(source: manga.sourceId, manga: manga.id)
            // Aidoku also keeps titles that were only looked at.
            guard !manga.id.isEmpty, saved[key] != nil || read[key] != nil, seen.insert(key).inserted else { continue }
            series.append(Self.series(manga, saved: saved[key], history: read[key] ?? [], chapters: listed[key] ?? []))
        }
        guard !series.isEmpty else { throw LibraryBackupError.empty }
        let names = (categories ?? []).enumerated().sorted { ($0.element.sort ?? $0.offset, $0.offset) < ($1.element.sort ?? $1.offset, $1.offset) }
            .compactMap(\.element.title).filter { !$0.isEmpty }
        let sources = Set(series.map(\.sourceID)).sorted().map { id -> LibraryBackup.Source in
            let parts = id.split(separator: ".").map(String.init)
            let name = LibrarySourceBridge.returning(id) != nil ? parts[parts.count - 2] : parts.last ?? id
            let language = parts.count > 1 ? parts[LibrarySourceBridge.returning(id) != nil ? 1 : 0] : nil
            return .init(id: id, name: name.prefix(1).uppercased() + name.dropFirst(), language: language == "multi" ? "all" : language)
        }
        return LibraryBackup(format: .aidoku, createdAt: Self.known(date), sources: sources,
                             categories: LibraryBackupReader.unique(names).enumerated().map { .init(name: $0.element, order: $0.offset) }, series: series)
    }

    private static func series(_ manga: Manga, saved: Library?, history: [History], chapters: [Chapter]) -> LibraryBackup.Series {
        // Newest first in Aidoku; oldest first here.
        let ordered = chapters.sorted { $0.sourceOrder > $1.sourceOrder }
        let byID = Dictionary(ordered.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var read: [LibraryBackup.Chapter] = []
        for entry in history where !entry.chapterId.isEmpty {
            let chapter = byID[entry.chapterId]
            let number = chapter?.chapter.map { LibraryChapterName.number($0) }
            read.append(.init(url: entry.chapterId, name: LibraryChapterName.name(number: number, volume: chapter?.volume.map(Double.init), title: chapter?.title),
                              read: entry.completed, lastPageRead: entry.completed ? 0 : max(0, (entry.progress ?? 0) - 1), pageCount: entry.total,
                              lastReadAt: known(entry.dateRead), number: number))
        }
        let latest = read.filter { $0.lastReadAt != nil }.max { ($0.lastReadAt ?? .distantPast) < ($1.lastReadAt ?? .distantPast) }
        var series = LibraryBackup.Series(sourceID: manga.sourceId, url: manga.id, title: manga.title.isEmpty ? manga.id : manga.title,
            author: manga.author ?? "", artist: manga.artist ?? "", description: manga.desc ?? "", genres: manga.tags ?? [],
            status: [1: 1, 2: 2, 3: 5, 4: 6][manga.status] ?? 0, thumbnailURL: manga.cover ?? "",
            addedAt: saved.flatMap { known($0.dateAdded) }, inLibrary: saved != nil, categories: saved?.categories ?? [], chapters: read,
            lastReadAt: latest?.lastReadAt ?? saved?.lastRead.flatMap { known($0) }, lastChapterURL: latest?.url)
        if !ordered.isEmpty {
            series.chapterURLs = ordered.map(\.id)
            series.chapterNumbers = ordered.map { $0.chapter.map { LibraryChapterName.number($0) } ?? -1 }
            series.language = Dictionary(grouping: ordered.map(\.lang)) { $0 }.max { ($0.value.count, $1.key) < ($1.value.count, $0.key) }?.key
        }
        series.adult = manga.nsfw == 2
        return series
    }

    /// Nil for the dates that stand for "never".
    private static func known(_ date: Date) -> Date? { date.timeIntervalSince1970 > 86_400 ? date : nil }

    // MARK: Writing

    static func write(_ backup: LibraryBackup, now: Date) throws -> Data {
        var file = AidokuBackup(date: now)
        file.name = "From AniNext"
        file.sources = backup.sources.map(\.id)
        file.categories = backup.categories.map { Category(title: $0.name, sort: $0.order) }
        // Aidoku keeps these numbers in 16 bits, and stops on a larger one.
        func small(_ value: Int) -> Int { min(Int(Int16.max), max(-1, value)) }
        var manga: [Manga] = [], library: [Library] = [], history: [History] = [], chapters: [Chapter] = []
        for series in backup.series {
            manga.append(Manga(id: series.url, sourceId: series.sourceID, title: series.title, author: series.author.isEmpty ? nil : series.author,
                               artist: series.artist.isEmpty ? nil : series.artist, desc: series.description.isEmpty ? nil : series.description,
                               tags: series.genres.isEmpty ? nil : series.genres, cover: series.thumbnailURL.isEmpty ? nil : series.thumbnailURL,
                               url: nil, status: [1: 1, 2: 2, 3: 1, 4: 2, 5: 3, 6: 4][series.status] ?? 0, nsfw: series.adult ? 2 : 0, viewer: 0))
            if series.inLibrary {
                let added = series.addedAt ?? now
                library.append(Library(lastOpened: series.lastReadAt ?? added, lastUpdated: added, lastRead: series.lastReadAt, dateAdded: added,
                                       categories: series.categories, mangaId: series.url, sourceId: series.sourceID))
            }
            let listed = series.listedChapters
            let language = series.language.flatMap { $0 == "all" ? nil : $0 } ?? "en"
            for (index, chapter) in listed.enumerated() {
                chapters.append(Chapter(sourceId: series.sourceID, mangaId: series.url, id: chapter.url, title: chapter.name.isEmpty ? nil : chapter.name,
                                        lang: language, chapter: chapter.number.map { Float($0) }, volume: nil, sourceOrder: small(listed.count - 1 - index)))
                guard chapter.read || chapter.lastPageRead > 0 || chapter.lastReadAt != nil else { continue }
                history.append(History(dateRead: chapter.lastReadAt ?? Date(timeIntervalSince1970: 0), sourceId: series.sourceID, chapterId: chapter.url,
                                       mangaId: series.url, progress: chapter.read ? -1 : small(chapter.lastPageRead + 1),
                                       total: small(chapter.pageCount ?? 0), completed: chapter.read))
            }
        }
        file.manga = manga; file.library = library; file.history = history; file.chapters = chapters
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        return try encoder.encode(file)
    }
}

/// Chapter names for apps that keep the number apart from the title.
enum LibraryChapterName {
    /// 10.1 as a 32-bit number is 10.1000003.
    static func number(_ value: Float) -> Double { Double(String(value)) ?? Double(value) }

    static func name(number: Double?, volume: Double?, title: String?) -> String {
        let title = title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard let number, number >= 0 else {
            guard let volume, volume > 0 else { return title }
            let name = "Volume " + MangaReadingRecord.chapterName(volume).dropFirst("Chapter ".count)
            return title.isEmpty ? name : name + ": " + title
        }
        // The title already says which chapter it is.
        if MangaChapterSequence.number(SourceMangaChapter(url: "", name: title)) == number { return title }
        let name = MangaReadingRecord.chapterName(number)
        return title.isEmpty ? name : name + ": " + title
    }
}
