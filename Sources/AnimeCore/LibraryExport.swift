import Foundation

/// An app or a file AniNext's library can be written for.
public enum LibraryExportTarget: String, CaseIterable, Identifiable, Sendable {
    case mihon, aidoku, paperback, text, json
    public var id: String { rawValue }
    public var fileExtension: String {
        switch self {
        case .mihon: return "tachibk"
        case .aidoku: return "aib"
        case .paperback: return "pas4"
        case .text: return "txt"
        case .json: return "json"
        }
    }
    /// Lists hold titles, not chapters or sources.
    public var isList: Bool { self == .text || self == .json }
    /// The app shows one series with several sources, as AniNext does.
    public var keepsLinks: Bool { self == .paperback }
    /// The name of a file made now, sortable by date.
    public func fileName(at date: Date, timeZone: TimeZone = .current) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX"); formatter.timeZone = timeZone
        formatter.dateFormat = "yyyy-MM-dd_HH-mm"
        return "AniNext-library_" + formatter.string(from: date) + "." + fileExtension
    }
}

public struct LibraryExportOptions: Equatable, Sendable {
    /// What a series linked from several sources becomes in an app without links.
    public enum Linked: String, CaseIterable, Sendable {
        /// One entry: the source it opens with, with what was read on the others.
        case combined
        /// An entry for each source.
        case separate
    }
    public var linked = Linked.combined
    public var categories = true
    /// Series that were read but aren't saved.
    public var history = true
    public var mature = true
    public init() {}
}

/// What an export holds, worked out before the file is written.
public struct LibraryExportPlan: Sendable {
    public struct LeftOut: Identifiable, Sendable {
        public let id: String
        public let title: String
        /// Where it is from.
        public let source: String
    }
    public let target: LibraryExportTarget
    public let backup: LibraryBackup
    /// Series that can't be written for this app.
    public let leftOut: [LeftOut]
    /// Entries the app lists but can't open until they get one of its own sources.
    public let unmatched: Int
    /// Linked series, and how many entries they are in the file.
    public let linkedSeries: Int
    public let linkedEntries: Int
    /// Series from mature sources, whether or not they are in the file.
    public let mature: Int
    /// The titles of a list, one per series.
    let titles: [LibraryListEntry]

    public var saved: Int { target.isList ? titles.filter(\.saved).count : backup.librarySeries.count }
    public var historyOnly: Int { target.isList ? titles.filter { !$0.saved }.count : backup.historySeries.count }
    public var isEmpty: Bool { saved + historyOnly == 0 }
    public var readChapters: Int { backup.series.reduce(0) { $0 + $1.readCount } }

    public init(state: MangaReadingState, categories: SavedCategories, target: LibraryExportTarget, options: LibraryExportOptions = .init()) {
        self.target = target
        let names = options.categories ? Dictionary(categories.categories.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first }) : [:]
        func categoryNames(_ ids: [String]) -> [String] {
            let used = ids.reduce(into: Set<UUID>()) { $0.formUnion(categories.assignments[$1] ?? []) }
            return categories.categories.filter { used.contains($0.id) }.compactMap { names[$0.id] }
        }
        /// A series' records, the one it opens with first, and whether they share what was read.
        var stories: [(sources: [MangaReadingRecord], saved: Bool, shared: Bool, savedAt: Date?)] = []
        var covered = Set<String>()
        for entry in state.libraryEntries() {
            covered.formUnion(entry.group?.members ?? [entry.primary.id])
            stories.append((entry.sources, true, entry.group?.syncsProgress ?? true, entry.savedAt))
        }
        if options.history {
            for record in state.records where !covered.contains(record.id) && !record.saved && record.lastReadAt != nil {
                stories.append(([record], false, true, nil))
            }
        }
        func isMature(_ story: (sources: [MangaReadingRecord], saved: Bool, shared: Bool, savedAt: Date?)) -> Bool { story.sources.contains(where: \.title.source.adult) }
        mature = stories.filter(isMature).count
        if !options.mature { stories.removeAll(where: isMature) }

        var series: [LibraryBackup.Series] = [], sources: [LibraryBackup.Source] = [], leftOut: [LeftOut] = [], titles: [LibraryListEntry] = []
        var linked: [[String]] = [], seen = Set<String>(), knownSources = Set<String>()
        var unmatched = 0, linkedSeries = 0, linkedEntries = 0
        for story in stories {
            let main = story.sources[0], ids = story.sources.map(\.id)
            if target.isList {
                titles.append(LibraryListEntry(story.sources, saved: story.saved, categories: categoryNames(ids)))
                continue
            }
            let written = story.sources.compactMap { record in Self.name(record.title, for: target).map { (record: record, name: $0) } }
            guard let first = written.first else {
                leftOut.append(LeftOut(id: main.id, title: main.title.manga.title, source: main.title.source.name))
                continue
            }
            // Combined, it goes under a source the app has, even if AniNext opens another first.
            let apart = target.keepsLinks || options.linked == .separate
            let chosen = apart ? written : [written.first { $0.name.native } ?? first]
            var members: [String] = []
            for (record, name) in chosen {
                let others = story.shared ? story.sources.filter { $0.id != record.id } : []
                var value = Self.series(record.sharing(others), as: name)
                value.inLibrary = story.saved
                value.addedAt = story.savedAt ?? record.addedAt
                value.categories = categoryNames(ids)
                guard seen.insert(value.id).inserted else { continue }
                members.append(value.id)
                series.append(value)
                if !name.native { unmatched += 1 }
                if knownSources.insert(name.sourceID).inserted {
                    sources.append(.init(id: name.sourceID, name: record.title.source.name, language: record.title.source.language))
                }
            }
            if story.sources.count > 1 { linkedSeries += 1; linkedEntries += members.count }
            if members.count > 1, target.keepsLinks { linked.append(members) }
        }
        let used = Set(series.flatMap(\.categories))
        let kept = categories.categories.map(\.name).filter(used.contains)
        let format: LibraryBackup.Format
        switch target {
        case .mihon: format = .tachibk
        case .aidoku: format = .aidoku
        case .paperback: format = .paperback
        case .text, .json: format = .list
        }
        var backup = LibraryBackup(format: format, sources: sources, categories: kept.enumerated().map { .init(name: $0.element, order: $0.offset) }, series: series)
        backup.linked = linked
        self.backup = backup
        self.leftOut = leftOut; self.titles = titles; self.unmatched = unmatched
        self.linkedSeries = linkedSeries; self.linkedEntries = linkedEntries
    }

    /// The file's content.
    public func data(now: Date = Date()) throws -> Data {
        guard !isEmpty else { throw LibraryBackupError.empty }
        switch target {
        case .mihon: return try MihonBackupWriter.write(backup, now: now)
        case .aidoku: return try AidokuBackup.write(backup, now: now)
        case .paperback: return try PaperbackBackup.write(backup, now: now)
        case .text: return Data(titles.map(\.line).joined(separator: "\n").appending("\n").utf8)
        case .json:
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            encoder.dateEncodingStrategy = .iso8601
            return try encoder.encode(LibraryListFile(app: "AniNext", exportedAt: now, series: titles))
        }
    }

    private static func name(_ title: MangaTitleReference, for target: LibraryExportTarget) -> LibrarySourceBridge.Name? {
        switch target {
        case .mihon:
            guard LibrarySourceBridge.isExtensionSource(title.source) else { return nil }
            return .init(sourceID: title.source.sourceID, url: title.manga.url, native: true, mangaDex: false)
        case .aidoku: return LibrarySourceBridge.outgoing(title, to: .aidoku)
        case .paperback: return LibrarySourceBridge.outgoing(title, to: .paperback)
        case .text, .json: return nil
        }
    }

    private static func series(_ record: MangaReadingRecord, as name: LibrarySourceBridge.Name) -> LibraryBackup.Series {
        let manga = record.title.manga, numbers = record.chapterNumberIndex
        let bookmarks = record.bookmarks ?? []
        var chapters = record.positions.filter { $0.chapterURL != MangaReadingPosition.throughURL }.map { position in
            LibraryBackup.Chapter(url: name.chapter(position.chapterURL), name: position.chapterName, read: position.completed,
                                  bookmarked: bookmarks.contains(position.chapterURL), lastPageRead: position.completed ? 0 : position.pageIndex,
                                  pageCount: position.pageCount,
                                  // Marked by hand it was never opened, so it isn't history.
                                  lastReadAt: position.pageCount > 0 || position.chapterURL == record.lastChapterURL ? position.updatedAt : nil,
                                  number: numbers[position.chapterURL])
        }
        let known = Set(record.positions.map(\.chapterURL))
        chapters += bookmarks.subtracting(known).sorted().map { url in
            LibraryBackup.Chapter(url: name.chapter(url), name: numbers[url].map(MangaReadingRecord.chapterName) ?? "", bookmarked: true, number: numbers[url])
        }
        var series = LibraryBackup.Series(sourceID: name.sourceID, url: name.url, title: manga.title, author: manga.author, artist: manga.artist,
            description: manga.description, genres: manga.genre.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty },
            status: manga.status, thumbnailURL: cover(record.title), chapters: chapters, chapterURLs: record.chapterURLs?.map(name.chapter),
            lastReadAt: record.lastReadAt, lastChapterURL: record.lastChapterURL.map(name.chapter))
        series.chapterNumbers = record.chapterNumbers
        series.adult = record.title.source.adult
        series.language = record.title.source.language
        series.memo = manga.memo
        return series
    }

    /// A full address: another app doesn't know what a short one belongs to.
    static func cover(_ title: MangaTitleReference) -> String {
        let raw = title.manga.thumbnailURL
        guard !raw.isEmpty else { return "" }
        return URL(string: raw, relativeTo: URL(string: title.source.homeURL))?.absoluteString ?? raw
    }
}

extension MangaReadingRecord {
    /// This record with what was read, bookmarked and opened last on linked
    /// sources that number their chapters the same way.
    func sharing(_ others: [MangaReadingRecord]) -> MangaReadingRecord {
        var result = self
        var urls: [Double: String] = [:]
        if let listed = chapterURLs, let numbers = chapterNumbers, listed.count == numbers.count {
            for (url, number) in zip(listed, numbers) where number >= 0 && urls[number] == nil { urls[number] = url }
        }
        for other in others where MangaChapterNumbering.compatible(self, other) {
            let numbers = other.chapterNumberIndex
            let read = other.positions.filter(\.completed).compactMap { position in numbers[position.chapterURL].map { ($0, true) } }
            result.applyReadMarks(Dictionary(read, uniquingKeysWith: { first, _ in first }), now: other.lastReadAt ?? other.addedAt)
            let marks = (other.bookmarks ?? []).compactMap { numbers[$0].flatMap { urls[$0] } }
            if !marks.isEmpty { result.bookmarks = (result.bookmarks ?? []).union(marks) }
            if let last = other.lastReadAt, last > (result.lastReadAt ?? .distantPast), let chapter = other.lastChapterURL.flatMap({ numbers[$0] }).flatMap({ urls[$0] }) {
                result.lastReadAt = last; result.lastChapterURL = chapter
                if result.position(for: chapter) == nil {
                    // Pages differ between sources, so an unfinished chapter starts over.
                    result.positions.append(MangaReadingPosition(chapterURL: chapter, chapterName: other.lastChapterURL.flatMap { other.position(for: $0)?.chapterName } ?? "",
                                                                 pageIndex: 0, pageCount: 1, fraction: 0, updatedAt: last))
                }
            }
        }
        return result
    }
}

/// One title of a text or JSON list.
struct LibraryListEntry: Codable, Sendable {
    var title: String
    var author: String?
    var source: String
    /// The other sources of a linked series.
    var otherSources: [String]?
    var url: String
    var cover: String?
    var lastChapterRead: Double?
    var chaptersRead: Int
    var categories: [String]?
    var saved: Bool
    var adult: Bool

    init(_ sources: [MangaReadingRecord], saved: Bool, categories: [String]) {
        let main = sources[0], manga = main.title.manga
        title = manga.title
        author = manga.author.isEmpty ? nil : manga.author
        source = main.title.source.name
        otherSources = sources.count > 1 ? sources.dropFirst().map(\.title.source.name) : nil
        url = manga.url
        let address = LibraryExportPlan.cover(main.title)
        cover = address.isEmpty ? nil : address
        lastChapterRead = sources.compactMap { record in
            let numbers = record.chapterNumberIndex
            return record.positions.filter(\.completed).compactMap { numbers[$0.chapterURL] }.max()
        }.max()
        chaptersRead = sources.map { record in record.readThrough.map { Int($0) } ?? record.positions.filter(\.completed).count }.max() ?? 0
        self.categories = categories.isEmpty ? nil : categories
        self.saved = saved
        adult = main.title.source.adult
    }
    /// "Title | 45", as the import reads it.
    var line: String {
        let name = title.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard let number = lastChapterRead, number > 0 else { return name }
        return name + " | " + MangaReadingRecord.chapterName(number).dropFirst("Chapter ".count)
    }
}

private struct LibraryListFile: Encodable { let app: String; let exportedAt: Date; let series: [LibraryListEntry] }
