import Foundation

/// Where a saved series came from while none of AniNext's sources reads it.
///
/// Such a series keeps the other app's own source and title IDs, under an
/// extension ID no extension uses. It can be moved to a source that reads it
/// (Move to another source), it goes back to its app unchanged, and it opens by
/// itself once AniNext runs that app's extensions.
public enum LibraryOrigin: String, CaseIterable, Sendable {
    case aidoku, paperback
    /// A list of titles, without a source.
    case list

    private static let prefix = "import."
    public var extensionID: String { Self.prefix + rawValue }
    public init?(extensionID: String) {
        guard extensionID.hasPrefix(Self.prefix) else { return nil }
        self.init(rawValue: String(extensionID.dropFirst(Self.prefix.count)))
    }
    /// Also the stored name of a list's series' source. Only shown: IDs tell sources apart.
    public var name: String {
        switch self {
        case .aidoku: return "Aidoku"
        case .paperback: return "Paperback"
        case .list: return L("Imported list")
        }
    }
}

extension MangaSourceReference {
    /// Set for a series from another app that needs a source in AniNext first.
    public var origin: LibraryOrigin? { LibraryOrigin(extensionID: extensionID) }
}

extension MangaReadingPosition {
    /// Stands for "read up to this chapter" on a series from a list, which counts
    /// chapters without naming them. One mark, not one per chapter: a list of
    /// 500 series would otherwise outgrow the reading data.
    static let throughURL = "aninext:read-through"
    static func through(_ number: Double, at date: Date) -> MangaReadingPosition {
        MangaReadingPosition(chapterURL: throughURL, chapterName: MangaReadingRecord.chapterName(number), pageIndex: 0,
                             pageCount: 0, fraction: 1, completed: true, updatedAt: date)
    }
}

extension MangaReadingRecord {
    /// "Read up to this chapter", for a series from a list.
    public var readThrough: Double? {
        guard position(for: MangaReadingPosition.throughURL) != nil else { return nil }
        return chapterNumberIndex[MangaReadingPosition.throughURL]
    }
}

/// How the same source is called in AniNext's extensions, Aidoku and Paperback.
///
/// Only MangaDex is known on every side, because all of them use the website's
/// own IDs. Any other source of AniNext's is written with an ID that says where
/// it comes from: the other app lists it as a missing source, and AniNext knows
/// it again when it comes back.
enum LibrarySourceBridge {
    struct Name: Equatable {
        let sourceID: String
        let url: String
        /// The other app reads it as it is, given that source is installed there.
        let native: Bool
        /// Whether its chapters are addressed by MangaDex's own IDs.
        let mangaDex: Bool
        func chapter(_ url: String) -> String { mangaDex ? LibrarySourceBridge.lastPart(url) : url }
    }
    private static let marker = "aninext"
    private static let mangaDex: [LibraryOrigin: String] = [.aidoku: "multi.mangadex", .paperback: "MangaDex"]

    static func lastPart(_ url: String) -> String { url.split(separator: "/").last.map(String.init) ?? url }
    private static func isUUID(_ text: String) -> Bool { UUID(uuidString: text) != nil }

    /// A source of one of the extensions AniNext runs, which Mihon and Tachimanga know by the same ID.
    static func isExtensionSource(_ source: MangaSourceReference) -> Bool { source.origin == nil && Int64(source.sourceID) != nil }

    /// Nil when the title can't be told to that app.
    static func outgoing(_ title: MangaTitleReference, to app: LibraryOrigin) -> Name? {
        let source = title.source, url = title.manga.url
        if source.origin == app { return Name(sourceID: source.sourceID, url: url, native: true, mangaDex: false) }
        guard isExtensionSource(source) else { return nil }
        if source.name == "MangaDex", let id = mangaDex[app], url.hasPrefix("/manga/"), isUUID(lastPart(url)) {
            return Name(sourceID: id, url: lastPart(url), native: true, mangaDex: true)
        }
        let slug = source.name.lowercased().filter { $0.isASCII && ($0.isLetter || $0.isNumber) }
        let parts = [marker, source.language.isEmpty ? "all" : source.language, slug.isEmpty ? "source" : slug, source.sourceID]
        return Name(sourceID: parts.joined(separator: "."), url: url, native: false, mangaDex: false)
    }

    /// The extension source behind an ID that AniNext wrote.
    static func returning(_ sourceID: String) -> String? {
        let parts = sourceID.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        guard parts.count >= 4, parts[0] == marker, let id = parts.last, Int64(id) != nil else { return nil }
        return id
    }

    /// Series of another app that one of AniNext's extensions reads, under that extension's IDs.
    static func incoming(_ backup: LibraryBackup, sources: LibraryImportSources) -> LibraryBackup {
        guard let app = backup.format.origin, app != .list else { return backup }
        var backup = backup
        var renamed: [String: String] = [:]
        backup.series = backup.series.map { series in
            var series = series
            let old = series.id
            if let id = returning(series.sourceID) {
                series.sourceID = id
            } else if series.sourceID == mangaDex[app], isUUID(series.url), let id = sources.mangaDex(language: series.language) {
                series.sourceID = id
                series.url = "/manga/" + series.url
                func path(_ chapter: String) -> String { isUUID(chapter) ? "/chapter/" + chapter : chapter }
                series.chapters = series.chapters.map { chapter in
                    var chapter = chapter
                    chapter.url = path(chapter.url)
                    return chapter
                }
                series.chapterURLs = series.chapterURLs?.map(path)
                series.lastChapterURL = series.lastChapterURL.map(path)
            }
            if series.id != old { renamed[old] = series.id }
            return series
        }
        backup.linked = backup.linked.map { $0.map { renamed[$0] ?? $0 } }
        return backup
    }
}
