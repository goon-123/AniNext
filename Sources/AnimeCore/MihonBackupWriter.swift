import Foundation

/// Writes the `.tachibk` that Mihon, its forks and Tachimanga restore: gzip over
/// protobuf. Field numbers are Mihon's (`data/backup/models`). It holds only the
/// library: no settings, no sign-ins, and no trackers, which would need the
/// other app's own list entries.
enum MihonBackupWriter {
    static func write(_ backup: LibraryBackup, now: Date) throws -> Data {
        var root = BackupProtoWriter()
        let order = Dictionary(backup.categories.enumerated().map { ($0.element.name, Int64($0.offset)) }, uniquingKeysWith: { first, _ in first })
        for series in backup.series {
            guard let source = Int64(series.sourceID) else { continue }
            root.message(1) { write(series, source: source, categories: order, now: now, to: &$0) }
        }
        for (index, category) in backup.categories.enumerated() {
            root.message(2) { $0.text(1, category.name); $0.int(2, Int64(index)); $0.int(3, Int64(index + 1)) }
        }
        for source in backup.sources {
            guard let id = Int64(source.id) else { continue }
            root.message(101) { $0.text(1, source.name); $0.int(2, id); if let language = source.language { $0.text(3, language) } }
        }
        return try BackupDeflate.gzip(root.data)
    }

    private static func milliseconds(_ date: Date) -> Int64 { Int64((date.timeIntervalSince1970 * 1000).rounded()) }

    private static func write(_ series: LibraryBackup.Series, source: Int64, categories: [String: Int64], now: Date, to manga: inout BackupProtoWriter) {
        let added = milliseconds(series.addedAt ?? now)
        manga.int(1, source)
        manga.text(2, series.url)
        manga.text(3, series.title)
        if !series.artist.isEmpty { manga.text(4, series.artist) }
        if !series.author.isEmpty { manga.text(5, series.author) }
        if !series.description.isEmpty { manga.text(6, series.description) }
        for genre in series.genres { manga.text(7, genre) }
        manga.int(8, Int64(series.status))
        if !series.thumbnailURL.isEmpty { manga.text(9, series.thumbnailURL) }
        manga.int(13, added)
        let chapters = series.listedChapters
        for (index, chapter) in chapters.enumerated() {
            manga.message(16) {
                // Both are required, an empty name too.
                $0.text(1, chapter.url)
                $0.text(2, chapter.name)
                $0.bool(4, chapter.read)
                $0.bool(5, chapter.bookmarked)
                $0.int(6, chapter.read ? 0 : Int64(chapter.lastPageRead))
                // Fetched when the series was added: any later and Mihon lists every one as an update.
                $0.int(7, added)
                $0.float(9, chapter.number.map { Float($0) } ?? -1)
                // 0 is the newest.
                $0.int(10, Int64(chapters.count - 1 - index))
            }
        }
        for name in series.categories { if let order = categories[name] { manga.int(17, order) } }
        manga.bool(100, series.inLibrary)
        // Without a last read date the person cleared it from their history.
        if series.lastReadAt != nil {
            for chapter in chapters {
                guard let date = chapter.lastReadAt else { continue }
                manga.message(104) { $0.text(1, chapter.url); $0.int(2, milliseconds(date)) }
            }
        }
        if let memo = series.memo { manga.text(112, memo) }
    }
}
