import XCTest
@testable import AnimeCore

/// Taking the library to other apps and back. Every title here is made up.
final class LibraryExchangeTests: XCTestCase {
    private let base = Date(timeIntervalSince1970: 1_780_000_000)
    private let day: TimeInterval = 86_400
    private let alpha = MangaSourceReference(extensionID: "ext.alpha", sourceID: "-8123456789012345678", name: "Alpha Scans", language: "en", homeURL: "https://alpha.example")
    private let beta = MangaSourceReference(extensionID: "ext.beta", sourceID: "2002", name: "Beta Comics", language: "es", homeURL: "https://beta.example")
    private let dex = MangaSourceReference(extensionID: "ext.dex", sourceID: "2499283573021220255", name: "MangaDex", language: "en", homeURL: "https://dex.example")
    private let titleID = "11111111-2222-4333-8444-555555555555"
    private func chapterID(_ n: Int) -> String { String(format: "aaaaaaaa-0000-4000-8000-%012d", n) }

    private var sources: LibraryImportSources {
        LibraryImportSources(installed: [alpha.sourceID: alpha, beta.sourceID: beta, dex.sourceID: dex])
    }

    private func record(_ source: MangaSourceReference, _ url: String, _ title: String, chapters: Int, read: Int, prefix: String = "/c/", saved: Bool = true) -> MangaReadingRecord {
        var record = MangaReadingRecord(title: MangaTitleReference(source: source, manga: SourceManga(url: url, title: title, author: "A. Writer",
            artist: "B. Artist", description: "Line one\nLine two", genre: "Action, Slice of Life", status: 1, thumbnailURL: "/cover.jpg", memo: #"{"k":1}"#)),
            saved: saved, addedAt: base - 30 * day)
        record.setChapters((1...chapters).map { SourceMangaChapter(url: url + prefix + String($0), name: "Chapter \($0)", chapterNumber: Double($0)) }, checkedAt: base)
        record.positions = (0..<read).map { MangaReadingPosition(chapterURL: url + prefix + String($0 + 1), chapterName: "Chapter \($0 + 1)", pageIndex: 19,
                                                                pageCount: 20, fraction: 1, completed: true, updatedAt: base + Double($0) * 60) }
        return record
    }

    /// Two linked sources of one series, a MangaDex title, and one that was only read.
    private func library() -> (MangaReadingState, SavedCategories) {
        var state = MangaReadingState()
        var first = record(alpha, "/a/garden", "Quiet Garden", chapters: 12, read: 3)
        first.positions.append(MangaReadingPosition(chapterURL: "/a/garden/c/4", chapterName: "Chapter 4", pageIndex: 6, pageCount: 18, fraction: 0.2, updatedAt: base + day))
        first.lastReadAt = base + day; first.lastChapterURL = "/a/garden/c/4"
        first.bookmarks = ["/a/garden/c/2", "/a/garden/c/9"]
        let second = record(beta, "/b/garden", "Quiet Garden", chapters: 11, read: 0)
        var third = record(dex, "/manga/" + titleID, "Paper Moon", chapters: 1, read: 0)
        third.setChapters((1...5).map { SourceMangaChapter(url: "/chapter/" + chapterID($0), name: "Ch.\($0)", chapterNumber: Double($0)) }, checkedAt: base)
        third.positions = [MangaReadingPosition(chapterURL: "/chapter/" + chapterID(1), chapterName: "Ch.1", pageIndex: 9, pageCount: 10, fraction: 1, completed: true, updatedAt: base)]
        third.lastReadAt = base; third.lastChapterURL = "/chapter/" + chapterID(1)
        var history = record(alpha, "/a/once", "Read Once", chapters: 4, read: 1, saved: false)
        history.lastReadAt = base; history.lastChapterURL = "/a/once/c/1"
        state.records = [first, second, third, history]
        XCTAssertNotNil(state.link([first.id, second.id], now: base))
        var categories = SavedCategories()
        let reading = categories.create("Reading")!, later = categories.create("Later")!
        categories.set([first.id], in: reading.id, included: true)
        categories.set([second.id], in: later.id, included: true)
        return (state, categories)
    }

    private func file(_ target: LibraryExportTarget, options: LibraryExportOptions = .init()) throws -> (LibraryExportPlan, URL) {
        let (state, categories) = library()
        let plan = LibraryExportPlan(state: state, categories: categories, target: target, options: options)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + "." + target.fileExtension)
        try plan.data(now: base).write(to: url)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return (plan, url)
    }
    private func imported(_ backup: LibraryBackup, into start: MangaReadingState = .init(), options: LibraryImportOptions? = nil) -> (LibraryImportPlan, MangaReadingState, SavedCategories, LibraryImportResult) {
        let plan = LibraryImportPlan(backup: backup, records: start.records, categories: .init(), sources: sources)
        let options = options ?? LibraryImportOptions(format: backup.format)
        var state = start, categories = SavedCategories()
        let result = plan.apply(options, to: &state, now: base)
        _ = plan.apply(options, to: &categories)
        return (plan, state, categories, result)
    }

    // MARK: Mihon and Tachimanga

    func testMihonBackupKeepsLinkedSeriesAsOneEntry() throws {
        let (plan, url) = try file(.mihon)
        XCTAssertEqual([plan.saved, plan.historyOnly, plan.linkedSeries, plan.linkedEntries, plan.unmatched, plan.leftOut.count], [2, 1, 1, 1, 0, 0])
        let backup = try LibraryBackupReader.read(url)
        XCTAssertEqual(backup.format, .tachibk)
        XCTAssertEqual(backup.series.map(\.title), ["Quiet Garden", "Paper Moon", "Read Once"])
        let garden = backup.series[0]
        XCTAssertEqual(garden.sourceID, alpha.sourceID)
        XCTAssertEqual(garden.url, "/a/garden")
        XCTAssertEqual([garden.author, garden.artist, garden.description], ["A. Writer", "B. Artist", "Line one\nLine two"])
        XCTAssertEqual(garden.genres, ["Action", "Slice of Life"])
        XCTAssertEqual(garden.thumbnailURL, "https://alpha.example/cover.jpg")
        XCTAssertEqual(garden.addedAt, base - 30 * day)
        XCTAssertEqual(garden.memo, #"{"k":1}"#)
        // Both sources' categories.
        XCTAssertEqual(garden.categories, ["Reading", "Later"])
        XCTAssertEqual(garden.readCount, 3)
        XCTAssertEqual(garden.bookmarkCount, 2)
        XCTAssertEqual(garden.chapters.first { $0.url == "/a/garden/c/4" }?.lastPageRead, 6)
        XCTAssertEqual(garden.lastReadAt, base + day)
        XCTAssertEqual(garden.lastChapterURL, "/a/garden/c/4")
        XCTAssertFalse(backup.series[2].inLibrary)
        XCTAssertEqual(backup.categories.map(\.name), ["Reading", "Later"])
        XCTAssertEqual(backup.source(alpha.sourceID)?.name, "Alpha Scans")
    }

    func testMihonBackupListsEveryChapterNewestFirst() throws {
        let (_, url) = try file(.mihon)
        let root = try BackupProto(BackupInflate.gunzip(Data(contentsOf: url), limit: 1 << 24))
        let garden = try XCTUnwrap(root.messages(1).first)
        let chapters = try garden.messages(16)
        XCTAssertEqual(chapters.count, 12)
        XCTAssertEqual(chapters.map { $0.int(10) }, Array((0...11).reversed()))
        XCTAssertEqual(chapters.map { $0.string(2) }, (1...12).map { "Chapter \($0)" })
        XCTAssertEqual(chapters.map { $0.float(9) }, (1...12).map { Float($0) })
        // Fetched when it was added, so Mihon doesn't show twelve updates.
        XCTAssertTrue(chapters.allSatisfy { $0.int64(7) == garden.int64(13) })
    }

    func testMihonBackupWithEverySourceLinksAgainOnImport() throws {
        var options = LibraryExportOptions()
        options.linked = .separate
        let (plan, url) = try file(.mihon, options: options)
        XCTAssertEqual([plan.saved, plan.linkedSeries, plan.linkedEntries], [3, 1, 2])
        let backup = try LibraryBackupReader.read(url)
        // What was read on one source is read on the other.
        XCTAssertEqual(backup.series.first { $0.sourceID == beta.sourceID }?.readCount, 3)
        let (_, state, categories, result) = imported(backup)
        XCTAssertEqual(result.joined, 1)
        XCTAssertEqual(state.libraryEntries().count, 2)
        XCTAssertEqual(categories.categories.map(\.name), ["Reading", "Later"])
        XCTAssertTrue(result.needsMatch.isEmpty)
    }

    func testCombinedEntryTakesWhatWasReadOnTheOtherSource() {
        var state = MangaReadingState()
        let first = record(alpha, "/a/x", "Two Homes", chapters: 10, read: 1)
        var second = record(beta, "/b/x", "Two Homes", chapters: 10, read: 5)
        second.lastReadAt = base + day; second.lastChapterURL = "/b/x/c/5"; second.bookmarks = ["/b/x/c/7"]
        state.records = [first, second]
        XCTAssertNotNil(state.link([first.id, second.id], now: base))
        let series = LibraryExportPlan(state: state, categories: .init(), target: .mihon).backup.series
        XCTAssertEqual(series.count, 1)
        XCTAssertEqual(series[0].readCount, 5)
        XCTAssertEqual(series[0].chapters.filter(\.bookmarked).map(\.url), ["/a/x/c/7"])
        XCTAssertEqual(series[0].lastChapterURL, "/a/x/c/5")
        XCTAssertEqual(series[0].lastReadAt, base + day)
    }

    func testSourcesThatDontShareProgressStayApart() {
        var state = MangaReadingState()
        state.records = [record(alpha, "/a/x", "Two Homes", chapters: 10, read: 1), record(beta, "/b/x", "Two Homes", chapters: 10, read: 5)]
        var group = MangaSeriesGroup(id: "g", members: state.records.map(\.id), preferred: state.records[0].id, syncsProgress: false, createdAt: base)
        group.updatedAt = base
        state.groups = [group]
        XCTAssertEqual(LibraryExportPlan(state: state, categories: .init(), target: .mihon).backup.series[0].readCount, 1)
    }

    func testClearedHistoryStaysCleared() throws {
        var state = MangaReadingState()
        state.records = [record(alpha, "/a/x", "Private", chapters: 3, read: 2)]
        let data = try LibraryExportPlan(state: state, categories: .init(), target: .mihon).data(now: base)
        let backup = try LibraryBackupReader.tachibk(data)
        XCTAssertEqual(backup.series[0].readCount, 2)
        XCTAssertNil(backup.series[0].lastReadAt)
        XCTAssertTrue(backup.series[0].chapters.allSatisfy { $0.lastReadAt == nil })
    }

    func testOptionsLeaveOutHistoryAndCategories() {
        let (state, categories) = library()
        var options = LibraryExportOptions()
        options.history = false; options.categories = false
        let plan = LibraryExportPlan(state: state, categories: categories, target: .mihon, options: options)
        XCTAssertEqual([plan.saved, plan.historyOnly, plan.backup.categories.count], [2, 0, 0])
        XCTAssertTrue(plan.backup.series.allSatisfy(\.categories.isEmpty))
    }

    func testMatureSeriesCanStayOut() {
        var (state, categories) = library()
        let hidden = MangaSourceReference(extensionID: "ext.m", sourceID: "77", name: "Grown", language: "en", homeURL: "", adult: true)
        state.records.append(record(hidden, "/m/1", "Grown Up", chapters: 2, read: 1))
        var options = LibraryExportOptions()
        XCTAssertEqual(LibraryExportPlan(state: state, categories: categories, target: .json, options: options).saved, 3)
        options.mature = false
        let plan = LibraryExportPlan(state: state, categories: categories, target: .mihon, options: options)
        XCTAssertEqual([plan.saved, plan.mature], [2, 1])
    }

    func testAnEmptyLibraryHasNothingToExport() {
        let plan = LibraryExportPlan(state: .init(), categories: .init(), target: .mihon)
        XCTAssertTrue(plan.isEmpty)
        XCTAssertThrowsError(try plan.data()) { XCTAssertEqual($0 as? LibraryBackupError, .empty) }
    }

    // MARK: Aidoku and Paperback

    func testAidokuBackupReadsMangaDexAndKeepsOthersForLater() throws {
        let (plan, url) = try file(.aidoku)
        XCTAssertEqual(plan.unmatched, 2)
        let backup = try LibraryBackupReader.read(url)
        XCTAssertEqual(backup.format, .aidoku)
        let moon = try XCTUnwrap(backup.series.first { $0.title == "Paper Moon" })
        XCTAssertEqual([moon.sourceID, moon.url], ["multi.mangadex", titleID])
        XCTAssertEqual(moon.chapters.map(\.url), [chapterID(1)])
        XCTAssertEqual(moon.chapterURLs?.count, 5)
        XCTAssertTrue(backup.series.contains { $0.sourceID == "aninext.en.alphascans." + alpha.sourceID })
        // Back in AniNext everything is where it was.
        let (again, state, _, result) = imported(backup)
        XCTAssertTrue(again.needsMatch.isEmpty)
        XCTAssertTrue(result.needsMatch.isEmpty)
        let (original, _) = library()
        for title in ["Quiet Garden", "Paper Moon"] {
            let before = try XCTUnwrap(original.records.first { $0.title.manga.title == title }), after = try XCTUnwrap(state.record(before.id), title)
            XCTAssertEqual(Set(after.positions.filter(\.completed).map(\.chapterURL)), Set(before.positions.filter(\.completed).map(\.chapterURL)))
            XCTAssertEqual(after.chapterURLs, before.chapterURLs)
            XCTAssertEqual(after.chapterNumbers, before.chapterNumbers)
            XCTAssertEqual(after.lastChapterURL, before.lastChapterURL)
        }
        XCTAssertEqual(state.records.first { $0.title.manga.title == "Quiet Garden" }?.position(for: "/a/garden/c/4")?.pageIndex, 6)
    }

    func testPaperbackBackupKeepsLinkedSources() throws {
        let (plan, url) = try file(.paperback)
        XCTAssertEqual([plan.linkedSeries, plan.linkedEntries], [1, 2])
        let backup = try LibraryBackupReader.read(url)
        XCTAssertEqual(backup.format, .paperback)
        XCTAssertEqual(backup.linked.count, 1)
        XCTAssertEqual(backup.categories.map(\.name), ["Reading", "Later"])
        let (_, state, _, result) = imported(backup)
        XCTAssertEqual(result.joined, 1)
        XCTAssertEqual(state.libraryEntries().count, 2)
        XCTAssertEqual(state.records.first { $0.title.source.sourceID == dex.sourceID }?.title.manga.url, "/manga/" + titleID)
    }

    /// Paperback refuses a backup with a missing or empty value.
    func testPaperbackBackupHasNoGaps() throws {
        let (_, url) = try file(.paperback)
        let zip = try BackupZip(Data(contentsOf: url))
        for name in [PaperbackBackup.markers, PaperbackBackup.chapters, PaperbackBackup.library, PaperbackBackup.details, PaperbackBackup.sources] {
            let entry = try XCTUnwrap(zip.entry(name), name)
            let text = try String(decoding: zip.data(entry, limit: 1 << 24), as: UTF8.self)
            XCTAssertFalse(text.contains("null"), name)
            let records = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: [String: Any]], name)
            XCTAssertFalse(records.isEmpty, name)
            XCTAssertEqual(Set(records.values.map { $0.keys.sorted() }).count, 1, name)
        }
    }

    /// An Aidoku library whose source AniNext can't read.
    private func foreign() -> LibraryBackup {
        var series = LibraryBackup.Series(sourceID: "en.madeup", url: "garden-1", title: "Quiet Garden", thumbnailURL: "https://img.example/1.jpg",
            addedAt: base, categories: ["Reading"], chapters: [.init(url: "c2", name: "Chapter 2", read: true, lastReadAt: base, number: 2)],
            chapterURLs: ["c1", "c2", "c3"], lastReadAt: base, lastChapterURL: "c2")
        series.chapterNumbers = [1, 2, 3]
        return LibraryBackup(format: .aidoku, sources: [.init(id: "en.madeup", name: "Madeup", language: "en")], categories: [.init(name: "Reading", order: 0)], series: [series])
    }

    func testSeriesWithoutASourceIsKeptAndGoesBackUnchanged() throws {
        let (plan, state, categories, result) = imported(foreign())
        XCTAssertEqual(plan.sources.first?.state, .needsMatch)
        XCTAssertEqual(plan.needsMatch.count, 1)
        XCTAssertEqual(result.saved, 1)
        let record = try XCTUnwrap(state.records.first)
        XCTAssertEqual(result.needsMatch, [record.id])
        XCTAssertEqual(record.title.source.origin, .aidoku)
        XCTAssertEqual(record.title.source.name, "Madeup · Aidoku")
        let back = try AidokuBackup.read(LibraryExportPlan(state: state, categories: categories, target: .aidoku).data(now: base))
        XCTAssertEqual([back.series[0].sourceID, back.series[0].url], ["en.madeup", "garden-1"])
        XCTAssertEqual(back.series[0].chapterURLs, ["c1", "c2", "c3"])
        // Mihon can't be told about it, and the plan says so.
        XCTAssertEqual(LibraryExportPlan(state: state, categories: categories, target: .mihon).leftOut.map(\.title), ["Quiet Garden"])
    }

    func testAMatchedSeriesIsNotBroughtBackByTheSameBackup() throws {
        var (_, state, _, _) = imported(foreign())
        let old = state.records[0].id
        let new = MangaTitleReference(source: alpha, manga: SourceManga(url: "/a/garden", title: "Quiet Garden"))
        let chapters = (1...4).map { SourceMangaChapter(url: "/a/garden/\($0)", name: "Chapter \($0)", chapterNumber: Double($0)) }
        XCTAssertNotNil(state.migrate(from: old, to: new, chapters: chapters, mode: .replace, now: base))
        XCTAssertEqual(state.record(new.id)?.lastChapterURL, "/a/garden/2")
        var skip = LibraryImportOptions(); skip.duplicates = .skip
        let (plan, after, _, _) = imported(foreign(), into: state, options: skip)
        XCTAssertEqual(plan.items.map(\.action), [.duplicate])
        XCTAssertEqual(after.libraryEntries().map(\.primary.id), [new.id])
    }

    func testAnUnknownExtensionSourceStaysUnavailable() {
        var backup = foreign()
        backup.series[0].sourceID = "aninext.en.gone.4004"
        let plan = LibraryImportPlan(backup: backup, records: [], categories: .init(), sources: sources)
        XCTAssertEqual(plan.items.map(\.action), [.unavailable])
        XCTAssertEqual(plan.sources.map(\.state), [.unavailable])
    }

    func testMangaDexFollowsTheLanguage() {
        func reference(_ id: String, _ language: String) -> MangaSourceReference {
            MangaSourceReference(extensionID: "d", sourceID: id, name: "MangaDex", language: language, homeURL: "")
        }
        let many = LibraryImportSources(installed: ["1": reference("1", "en"), "2": reference("2", "es-419"), "3": reference("3", "pt")])
        XCTAssertEqual([nil, "es-419", "pt-br", "ja"].map { many.mangaDex(language: $0) }, ["1", "2", "3", "1"])
        XCTAssertNil(LibraryImportSources(installed: ["1": alpha]).mangaDex(language: "en"))
    }

    func testOldAidokuJSONBackupReads() throws {
        let text = """
        {"date": 1780000000, "library": [{"lastOpened": 1780000000, "lastUpdated": 1780000000, "dateAdded": 1780000000, "categories": ["Now"], "mangaId": "m1", "sourceId": "en.madeup"}, {"broken": true}],
         "history": [{"dateRead": 1780000100, "sourceId": "en.madeup", "chapterId": "c1", "mangaId": "m1", "progress": 4, "total": 9, "completed": false}],
         "manga": [{"id": "m1", "sourceId": "en.madeup", "title": "Lamp Street", "status": 2, "nsfw": 0, "viewer": 1}],
         "chapters": [{"sourceId": "en.madeup", "mangaId": "m1", "id": "c1", "lang": "en", "chapter": 10.1, "sourceOrder": 0}], "categories": ["Now"], "settings": {"token": "x"}}
        """
        let backup = try AidokuBackup.read(Data(text.utf8))
        XCTAssertTrue(AidokuBackup.looksRight(text))
        XCTAssertEqual(backup.series.count, 1)
        XCTAssertEqual(backup.series[0].status, 2)
        XCTAssertEqual(backup.series[0].chapters.first?.lastPageRead, 3)
        XCTAssertEqual(backup.series[0].chapters.first?.name, "Chapter 10.1")
        XCTAssertEqual(backup.categories.map(\.name), ["Now"])
    }

    // MARK: Lists and trackers

    func testTextList() throws {
        let backup = try LibraryList.read("1. Quiet Garden | 45\n2. Paper Moon\n3. 86: Eighty | ch. 3.5\n4. Paper  moon\n")
        XCTAssertEqual(backup.series.map(\.title), ["Quiet Garden", "Paper Moon", "86: Eighty"])
        XCTAssertEqual(backup.series.map(\.readThrough), [45, nil, 3.5])
        XCTAssertEqual(try LibraryList.read("7 Seeds\n20th Century").series.map(\.title), ["7 Seeds", "20th Century"])
        XCTAssertThrowsError(try LibraryList.read("  \n ")) { XCTAssertEqual($0 as? LibraryBackupError, .empty) }
    }

    func testJSONLists() throws {
        XCTAssertEqual(try LibraryList.read(#"["Quiet Garden", {"title": "Paper Moon", "progress": 12, "categories": ["Reading"]}]"#).series.map(\.readThrough), [nil, 12])
        XCTAssertEqual(try LibraryList.read(#"{"library": [{"name": "Quiet Garden", "chapter": "7"}]}"#).series.map(\.title), ["Quiet Garden"])
        XCTAssertThrowsError(try LibraryList.read("{\"library\": [")) { XCTAssertNotNil($0 as? LibraryBackupError) }
        XCTAssertEqual(try LibraryList.read("[Oshi no Ko]").series.map(\.title), ["[Oshi no Ko]"])
    }

    func testExportedListsReadBack() throws {
        for target in [LibraryExportTarget.text, .json] {
            let (plan, url) = try file(target)
            XCTAssertEqual([plan.saved, plan.historyOnly], [2, 1])
            let backup = try LibraryBackupReader.read(url)
            XCTAssertEqual(backup.series.map(\.title), ["Quiet Garden", "Paper Moon", "Read Once"])
            XCTAssertEqual(backup.series.map(\.readThrough), [3, 1, 1])
        }
        let (_, url) = try file(.json)
        XCTAssertEqual(try LibraryBackupReader.read(url).series[0].categories, ["Reading", "Later"])
    }

    func testMyAnimeListExport() throws {
        let xml = """
        <?xml version="1.0" encoding="UTF-8" ?><myanimelist><myinfo><user_name>someone</user_name></myinfo>
        <manga><manga_mangadb_id>1</manga_mangadb_id><manga_title><![CDATA[Quiet & Garden]]></manga_title><my_read_chapters>40</my_read_chapters><my_status>Plan to Read</my_status></manga>
        <manga><manga_title><![CDATA[Paper Moon]]></manga_title><my_read_chapters>0</my_read_chapters><my_status>Reading</my_status></manga></myanimelist>
        """
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".xml.gz")
        try BackupDeflate.gzip(Data(xml.utf8)).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let backup = try LibraryBackupReader.read(url)
        XCTAssertEqual(backup.format, .myAnimeList)
        XCTAssertEqual(backup.series.map(\.title), ["Quiet & Garden", "Paper Moon"])
        XCTAssertEqual(backup.series.map(\.readThrough), [40, nil])
        XCTAssertEqual(backup.series.map(\.categories), [["Planning"], ["Reading"]])
    }

    func testAniListMangaList() throws {
        let json = """
        {"MediaListCollection": {"lists": [{"isCustomList": false, "entries": [
          {"status": "CURRENT", "progress": 12, "media": {"format": "MANGA", "isAdult": false, "title": {"english": null, "romaji": "Shizuka", "userPreferred": "Shizuka"}, "coverImage": {"large": "https://img.example/a.jpg"}}},
          {"status": "PLANNING", "progress": 0, "media": {"format": "NOVEL", "title": {"english": "A Novel"}}}]},
          {"isCustomList": true, "entries": [{"status": "CURRENT", "progress": 12, "media": {"title": {"romaji": "Shizuka"}}}]}]}}
        """
        let backup = try AniListMangaList.backup(JSONDecoder().decode(AniListMangaList.Response.self, from: Data(json.utf8)))
        XCTAssertEqual(backup.series.map(\.title), ["Shizuka"])
        XCTAssertEqual(backup.series[0].categories, ["Reading"])
        XCTAssertEqual(backup.series[0].readThrough, 12)
        XCTAssertEqual(backup.series[0].thumbnailURL, "https://img.example/a.jpg")
    }

    func testAListedSeriesTakesItsProgressToItsNewSource() throws {
        let list = try LibraryList.read("Quiet Garden | 3\nPaper Moon")
        var known = MangaReadingState()
        known.records = [record(dex, "/manga/" + titleID, "Paper Moon", chapters: 5, read: 0)]
        var (plan, state, _, result) = imported(list, into: known)
        XCTAssertFalse(plan.canLink)
        // One that is already here is left as it is.
        XCTAssertEqual(plan.items.map(\.action), [.add, .duplicate])
        XCTAssertEqual(state.records.count, 2)
        let id = try XCTUnwrap(result.needsMatch.first)
        XCTAssertEqual(state.record(id)?.readThrough, 3)
        XCTAssertEqual(result.progress, 3)
        let title = MangaTitleReference(source: alpha, manga: SourceManga(url: "/a/garden", title: "Quiet Garden"))
        let chapters = (1...6).map { SourceMangaChapter(url: "/a/garden/\($0)", name: "Chapter \($0)", chapterNumber: Double($0)) }
        // Linking to a list makes no sense, so it is replaced.
        let moved = try XCTUnwrap(state.migrate(from: id, to: title, chapters: chapters, mode: .link, now: base))
        XCTAssertEqual(moved.mode, .replace)
        XCTAssertFalse(moved.transfer.needsReview)
        let record = try XCTUnwrap(state.record(title.id))
        XCTAssertTrue(record.saved)
        XCTAssertEqual(Set(record.positions.filter(\.completed).map(\.chapterURL)), ["/a/garden/1", "/a/garden/2", "/a/garden/3"])
        XCTAssertEqual(record.lastChapterURL, "/a/garden/3")
        XCTAssertEqual(state.record(id)?.saved, false)
        // A later list with more read only counts what is new.
        result = LibraryImportResult()
        let further = LibraryImportPlan(backup: try LibraryList.read("Quiet Garden | 5"), records: state.records, categories: .init(), sources: sources)
        XCTAssertEqual(further.items.map(\.action), [.duplicate])
        XCTAssertEqual(further.items.map(\.newProgress), [2])
    }

    func testFileNames() {
        XCTAssertEqual(LibraryExportTarget.mihon.fileName(at: base, timeZone: TimeZone(identifier: "UTC")!), "AniNext-library_2026-05-28_20-26.tachibk")
    }
}
