import Foundation

/// Paperback's `.pas4` backup: a zip of five JSON files, each a dictionary by
/// record ID. A library entry points to its main source, that one to the
/// title's details, chapters to their source, and progress to chapters.
/// Dates count from 2001, as Swift writes them.
enum PaperbackBackup {
    static let markers = "__CHAPTER_PROGRESS_MARKER_V4-1", chapters = "__CHAPTER_V4", library = "__LIBRARY_MANGA_V4"
    static let details = "__MANGA_INFO_V4", sources = "__SOURCE_MANGA_V4"

    struct Reference: Codable { var type: String; var id: String }
    struct Tag: Codable { var id: String; var label: String?; var tags: [Tag]? }
    struct Details: Codable {
        var id: String
        var titles: [String]?
        var covers: [String]?
        var image: String?
        var desc: String?
        var author: String?
        var artist: String?
        var hentai: Bool?
        var status: String?
        var tags: [Tag]?
        var additionalInfo: [String: String]?
        private enum CodingKeys: String, CodingKey { case id, titles, covers, image, desc, author, artist, hentai, status, tags, additionalInfo }
        init(id: String) { self.id = id }
        /// Only the ID and the titles have to be right.
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            id = try c.decode(String.self, forKey: .id)
            titles = try c.decodeIfPresent([String].self, forKey: .titles)
            covers = try? c.decodeIfPresent([String].self, forKey: .covers)
            image = try? c.decodeIfPresent(String.self, forKey: .image)
            desc = try? c.decodeIfPresent(String.self, forKey: .desc)
            author = try? c.decodeIfPresent(String.self, forKey: .author)
            artist = try? c.decodeIfPresent(String.self, forKey: .artist)
            hentai = try? c.decodeIfPresent(Bool.self, forKey: .hentai)
            status = try? c.decodeIfPresent(String.self, forKey: .status)
            tags = try? c.decodeIfPresent([Tag].self, forKey: .tags)
        }
    }
    struct Source: Codable { var id: String; var sourceId: String; var mangaId: String; var mangaInfo: Reference }
    struct Chapter: Codable {
        var id: String
        var chapterId: String
        var sourceManga: Reference
        var chapNum: Double?
        var volume: Double?
        var langCode: String?
        var group: String?
        var name: String?
        var time: Date?
        var sortingIndex: Double?
        var isNew: Bool?
    }
    struct Marker: Codable {
        var chapter: Reference
        var completed: Bool?
        /// Counts from 0.
        var lastPage: Int?
        var totalPages: Int?
        var time: Date?
        var hidden: Bool?
    }
    struct Tab: Codable { var id: String; var name: String; var sortOrder: Int? }
    struct Entry: Codable {
        var id: String
        var primarySource: Reference
        var secondarySources: [Reference]?
        var trackedSources: [Reference]?
        var libraryTabs: [Tab]?
        var lastRead: Date?
        var lastUpdated: Date?
        var dateBookmarked: Date?
    }

    // MARK: Reading

    static func looksRight(_ archive: BackupZip) -> Bool {
        archive.entry(library) != nil || archive.entry(details) != nil || archive.entry(sources) != nil
    }

    private static func records<T: Decodable>(_ type: T.Type, _ name: String, in archive: BackupZip) throws -> [T] {
        guard let entry = archive.entry(name) else { return [] }
        let data = try archive.data(entry, limit: LibraryBackupReader.protobufLimit)
        guard let values = try? JSONDecoder().decode([String: AidokuBackup.Lossy<T>].self, from: data) else { throw LibraryBackupError.damaged("Paperback library") }
        return values.sorted { $0.key < $1.key }.compactMap(\.value.value)
    }

    static func read(_ archive: BackupZip) throws -> LibraryBackup {
        let info = Dictionary(try records(Details.self, details, in: archive).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let sourceRecords = try records(Source.self, sources, in: archive)
        let byID = Dictionary(sourceRecords.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let chapterRecords = Dictionary(grouping: try records(Chapter.self, chapters, in: archive), by: \.sourceManga.id)
        let progress = Dictionary(try records(Marker.self, markers, in: archive).map { ($0.chapter.id, $0) }, uniquingKeysWith: { first, _ in first })
        let entries = try records(Entry.self, library, in: archive).sorted { ($0.dateBookmarked ?? .distantPast) < ($1.dateBookmarked ?? .distantPast) }

        var made: [LibraryBackup.Series] = [], seen = Set<String>(), linked: [[String]] = [], tabs: [Tab] = []
        for entry in entries {
            tabs += entry.libraryTabs ?? []
            var members: [String] = []
            for reference in [entry.primarySource] + (entry.secondarySources ?? []) {
                guard let source = byID[reference.id], let title = info[source.mangaInfo.id] ?? byID[entry.primarySource.id].flatMap({ info[$0.mangaInfo.id] }) else { continue }
                let series = make(source, title, entry: entry, chapters: chapterRecords[source.id] ?? [], progress: progress)
                members.append(series.id)
                if seen.insert(series.id).inserted { made.append(series) }
            }
            if members.count > 1 { linked.append(LibraryBackupReader.unique(members)) }
        }
        // Read without being in the library.
        for source in sourceRecords {
            guard let title = info[source.mangaInfo.id], let list = chapterRecords[source.id], list.contains(where: { progress[$0.id] != nil }) else { continue }
            let series = make(source, title, entry: nil, chapters: list, progress: progress)
            if seen.insert(series.id).inserted { made.append(series) }
        }
        guard !made.isEmpty else { throw LibraryBackupError.empty }
        let names = LibraryBackupReader.unique(tabs.sorted { ($0.sortOrder ?? 0, $0.name) < ($1.sortOrder ?? 0, $1.name) }.map(\.name).filter { !$0.isEmpty })
        let used = Set(made.map(\.sourceID)).sorted().map { id -> LibraryBackup.Source in
            let own = LibrarySourceBridge.returning(id).map { _ in id.split(separator: ".").map(String.init) }
            return .init(id: id, name: own.map { $0[$0.count - 2].capitalized } ?? id, language: own?[1])
        }
        var backup = LibraryBackup(format: .paperback, sources: used, categories: names.enumerated().map { .init(name: $0.element, order: $0.offset) }, series: made)
        backup.linked = linked.filter { $0.count > 1 }
        return backup
    }

    private static func make(_ source: Source, _ info: Details, entry: Entry?, chapters: [Chapter], progress: [String: Marker]) -> LibraryBackup.Series {
        let ordered = chapters.sorted { ($0.chapNum ?? 0, $0.sortingIndex ?? 0) < ($1.chapNum ?? 0, $1.sortingIndex ?? 0) }
        var read: [LibraryBackup.Chapter] = []
        for chapter in ordered {
            guard let marker = progress[chapter.id] else { continue }
            let done = marker.completed ?? false
            read.append(.init(url: chapter.chapterId, name: LibraryChapterName.name(number: chapter.chapNum, volume: chapter.volume, title: chapter.name),
                              read: done, lastPageRead: done ? 0 : marker.lastPage ?? 0, pageCount: marker.totalPages,
                              lastReadAt: marker.time.flatMap(known), number: chapter.chapNum))
        }
        let latest = read.filter { $0.lastReadAt != nil }.max { ($0.lastReadAt ?? .distantPast) < ($1.lastReadAt ?? .distantPast) }
        let status = ["ongoing": 1, "completed": 2, "finished": 2, "cancelled": 5, "abandoned": 5, "dropped": 5, "hiatus": 6, "on hiatus": 6]
        let tabs = (entry?.libraryTabs ?? []).sorted { ($0.sortOrder ?? 0) < ($1.sortOrder ?? 0) }.map(\.name)
        var series = LibraryBackup.Series(sourceID: source.sourceId, url: source.mangaId, title: info.titles?.first { !$0.isEmpty } ?? source.mangaId,
            author: info.author ?? "", artist: info.artist ?? "", description: info.desc ?? "",
            genres: LibraryBackupReader.unique((info.tags ?? []).flatMap { ($0.tags ?? []).compactMap(\.label) }),
            status: status[(info.status ?? "").lowercased()] ?? 0, thumbnailURL: info.image ?? "", addedAt: entry?.dateBookmarked.flatMap(known),
            inLibrary: entry != nil, categories: LibraryBackupReader.unique(tabs), chapters: read,
            lastReadAt: latest?.lastReadAt, lastChapterURL: latest?.url)
        if !ordered.isEmpty {
            series.chapterURLs = ordered.map(\.chapterId)
            series.chapterNumbers = ordered.map { $0.chapNum ?? -1 }
            series.language = ordered.lazy.compactMap(\.langCode).first { !$0.isEmpty }
        }
        series.adult = info.hentai ?? false
        return series
    }

    /// Nil for the dates that stand for "never", in both directions.
    private static func known(_ date: Date) -> Date? {
        (86_400...32_503_680_000).contains(date.timeIntervalSince1970) ? date : nil
    }

    // MARK: Writing

    /// Paperback refuses a whole backup over one missing or empty value, so every
    /// field is written, dates included.
    static func write(_ backup: LibraryBackup, now: Date) throws -> Data {
        let unknown = Date(timeIntervalSince1970: 0)
        var infos: [String: Details] = [:], sourceRecords: [String: Source] = [:], chapterRecords: [String: Chapter] = [:]
        var progress: [String: Marker] = [:], entries: [String: Entry] = [:]
        let tabs = Dictionary(backup.categories.enumerated().map { ($0.element.name, Tab(id: UUID().uuidString, name: $0.element.name, sortOrder: $0.offset)) },
                              uniquingKeysWith: { first, _ in first })
        let leader = Dictionary(backup.linked.flatMap { group in group.dropFirst().map { ($0, group[0]) } }, uniquingKeysWith: { first, _ in first })
        var references: [String: Reference] = [:]
        for series in backup.series {
            let infoID = UUID().uuidString, sourceID = UUID().uuidString
            var info = Details(id: infoID)
            info.titles = [series.title]; info.covers = []; info.image = series.thumbnailURL; info.desc = series.description
            info.author = series.author; info.artist = series.artist; info.hentai = series.adult
            info.status = series.status == 2 || series.status == 4 ? "Completed" : "Ongoing"
            let genres = tags(series.genres)
            info.tags = genres.isEmpty ? [] : [Tag(id: "tags", label: "Tags", tags: genres)]
            info.additionalInfo = Dictionary(uniqueKeysWithValues: ["langFlag", "avgRating", "views", "follows", "users", "langName"].map { ($0, "") })
            infos[infoID] = info
            sourceRecords[sourceID] = Source(id: sourceID, sourceId: series.sourceID, mangaId: series.url, mangaInfo: Reference(type: details, id: infoID))
            let reference = Reference(type: sources, id: sourceID)
            references[series.id] = reference
            for (index, chapter) in series.listedChapters.enumerated() {
                let id = UUID().uuidString
                chapterRecords[id] = Chapter(id: id, chapterId: chapter.url, sourceManga: reference, chapNum: chapter.number ?? 0, volume: 0,
                    langCode: series.language ?? "", group: "", name: chapter.name, time: unknown, sortingIndex: Double(index), isNew: false)
                guard chapter.read || chapter.lastPageRead > 0 else { continue }
                progress[id] = Marker(chapter: Reference(type: Self.chapters, id: id), completed: chapter.read,
                    lastPage: chapter.read ? max(0, (chapter.pageCount ?? 1) - 1) : chapter.lastPageRead, totalPages: chapter.pageCount ?? 0,
                    time: chapter.lastReadAt ?? unknown, hidden: false)
            }
        }
        for series in backup.series where series.inLibrary && leader[series.id] == nil {
            guard let primary = references[series.id] else { continue }
            let id = UUID().uuidString, added = series.addedAt ?? now
            let others = backup.linked.first { $0.first == series.id }?.dropFirst().compactMap { references[$0] } ?? []
            entries[id] = Entry(id: id, primarySource: primary, secondarySources: others, trackedSources: [],
                                libraryTabs: series.categories.compactMap { tabs[$0] }, lastRead: series.lastReadAt ?? added,
                                lastUpdated: added, dateBookmarked: added)
        }
        let encoder = JSONEncoder()
        return try BackupZipWriter.archive([(markers, try encoder.encode(progress)), (chapters, try encoder.encode(chapterRecords)),
                                            (library, try encoder.encode(entries)), (details, try encoder.encode(infos)),
                                            (sources, try encoder.encode(sourceRecords))])
    }

    /// Paperback takes only these characters in a tag's ID.
    private static func tags(_ genres: [String]) -> [Tag] {
        var taken = Set<String>()
        return genres.compactMap { genre in
            let id = genre.replacingOccurrences(of: " ", with: "_").filter { $0.isASCII && ($0.isLetter || $0.isNumber || "._-@()[]".contains($0)) }
            return !id.isEmpty && taken.insert(id).inserted ? Tag(id: id, label: genre, tags: []) : nil
        }
    }
}
