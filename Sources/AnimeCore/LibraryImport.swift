import Foundation

/// Where each backup source can be read in AniNext: an installed extension, an
/// extension in the catalog that can be installed, or nowhere.
public struct LibraryImportSources: Sendable {
    public struct Available: Equatable, Sendable {
        public let reference: MangaSourceReference
        public let extensionName: String
        public let adult: Bool
    }
    public var installed: [String: MangaSourceReference] = [:]
    /// Source IDs whose extension is installed with that source's language turned off.
    public var inactive: [String: Set<String>] = [:]
    public var available: [String: Available] = [:]

    public init(installations: [InstalledMangaExtension], catalog: [MangaExtensionDescriptor]) {
        // Prefer an enabled installation, and one where the source's language is turned on.
        for installation in installations.sorted(by: { $0.enabled && !$1.enabled }) {
            let active = Set(installation.activeSources.map(\.id))
            for source in installation.sources {
                let isActive = active.contains(source.id)
                if let current = installed[source.id] {
                    guard isActive, inactive[current.extensionID]?.contains(source.id) == true else { continue }
                    inactive[current.extensionID]?.remove(source.id)
                }
                installed[source.id] = MangaSourceReference(installation: installation, source: source)
                if !isActive { inactive[installation.id, default: []].insert(source.id) }
            }
        }
        for descriptor in catalog.sorted(by: { ($0.supportsRuntime ? 0 : 1, $0.name) < ($1.supportsRuntime ? 0 : 1, $1.name) }) {
            for source in descriptor.sources where installed[source.id] == nil && available[source.id] == nil {
                available[source.id] = Available(
                    reference: MangaSourceReference(extensionID: descriptor.id, sourceID: source.id, name: source.name,
                                                    language: source.language, homeURL: source.homeURL, adult: descriptor.adult),
                    extensionName: descriptor.name, adult: descriptor.adult)
            }
        }
    }

    public init(installed: [String: MangaSourceReference] = [:], available: [String: Available] = [:]) {
        self.installed = installed; self.available = available
    }

    /// The MangaDex source for a language: the installed one first, English when there is none in it.
    func mangaDex(language: String?) -> String? {
        let active = installed.filter { $0.value.name == "MangaDex" && inactive[$0.value.extensionID]?.contains($0.key) != true }
        let wanted = (language ?? "en").lowercased()
        let base = String(wanted.prefix { $0 != "-" && $0 != "_" })
        for choices in [active.mapValues(\.language), available.filter { $0.value.reference.name == "MangaDex" }.mapValues(\.reference.language)] {
            let ordered = choices.sorted { $0.key < $1.key }
            for language in [wanted, base, "en"] {
                if let match = ordered.first(where: { $0.value.lowercased() == language }) { return match.key }
            }
            if let first = ordered.first { return first.key }
        }
        return nil
    }
}

/// What importing a backup would change, worked out before anything is written.
public struct LibraryImportPlan: Sendable {
    public enum Action: String, Sendable, CaseIterable {
        /// Not in AniNext yet.
        case add
        /// Already in AniNext from the same source: progress and categories are merged in.
        case update
        /// The same title as a series already saved in AniNext from another
        /// source, or as an earlier series in the same backup.
        case duplicate
        /// No installed or installable extension reads this source.
        case unavailable
    }

    public struct Item: Identifiable, Sendable {
        public let series: LibraryBackup.Series
        public let title: MangaTitleReference?
        public let action: Action
        /// The AniNext record merged into, or the saved series it duplicates.
        public let existingID: String?
        public let sourceName: String
        public let needsInstall: Bool
        /// Read or partly read chapters AniNext doesn't have yet.
        public let newProgress: Int
        /// The earlier backup series this one duplicates, when the match is inside the backup.
        public var twinID: String? = nil
        /// Kept as the other app had it: nothing in AniNext reads it until it gets a source.
        public var needsMatch = false
        public var id: String { series.id }
    }

    public struct Source: Identifiable, Sendable {
        public enum State: Sendable, Equatable {
            case installed
            /// Installed with this source's language turned off.
            case languageOff(extensionID: String, language: String)
            case installable(extensionID: String, extensionName: String, adult: Bool)
            case unavailable
            /// Another app's source, or none: its series are kept and get a source in AniNext afterwards.
            case needsMatch
        }
        public let id: String
        public let name: String
        public let language: String?
        public let state: State
        public let count: Int
    }

    public struct CategoryPreview: Identifiable, Sendable {
        public let name: String
        /// AniNext already has a category with this name; series join it.
        public let exists: Bool
        public var id: String { name }
    }

    public struct Link: Identifiable, Sendable {
        public let seriesID: Int
        public let title: String
        public let backupID: String
        public var id: String { backupID }
    }

    public let format: LibraryBackup.Format
    public let createdAt: Date?
    public let items: [Item]
    public let sources: [Source]
    /// Backup categories in their order there, and whether AniNext already has each.
    public let categories: [CategoryPreview]
    public let links: [Link]

    public init(backup: LibraryBackup, records: [MangaReadingRecord], categories saved: SavedCategories,
                sources resolver: LibraryImportSources) {
        let backup = LibrarySourceBridge.incoming(backup, sources: resolver)
        format = backup.format
        createdAt = backup.createdAt
        let byID = Dictionary(records.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var savedTitles: [String: String] = [:]
        for record in records where record.saved {
            for key in MangaDuplicateFinder.keys(record.title.manga.title) where savedTitles[key] == nil { savedTitles[key] = record.id }
        }
        var items: [Item] = []
        for series in backup.series {
            let backupSource = backup.source(series.sourceID)
            let installed = resolver.installed[series.sourceID]
            let available = resolver.available[series.sourceID]
            let sourceName = installed?.name ?? available?.reference.name ?? backupSource?.name ?? L("Unknown source")
            let foreign = installed == nil && available == nil ? Self.placeholder(series, name: sourceName, format: backup.format) : nil
            guard let reference = installed ?? available?.reference ?? foreign else {
                items.append(Item(series: series, title: nil, action: .unavailable, existingID: nil, sourceName: sourceName,
                                  needsInstall: false, newProgress: 0))
                continue
            }
            let title = MangaTitleReference(source: reference, manga: Self.manga(series))
            let existing = byID[title.id]
            var progress = series.chapters.filter { chapter in
                guard chapter.read || chapter.lastPageRead > 0 else { return false }
                guard let position = existing?.position(for: chapter.url) else { return true }
                return chapter.read && !position.completed
            }.count
            if let through = series.readThrough { progress += max(0, Int(through) - Int(existing?.readThrough ?? 0)) }
            let action: Action
            var match: String? = existing?.id
            let other = series.inLibrary ? MangaDuplicateFinder.keys(series.title).lazy.compactMap({ savedTitles[$0] }).first : nil
            // One that already got a source here isn't brought back without one.
            let moved = foreign != nil && existing?.saved == false && other != nil
            if existing != nil && !moved {
                action = .update
            } else if let other {
                action = .duplicate; match = other
            } else {
                action = .add
            }
            items.append(Item(series: series, title: title, action: action, existingID: match, sourceName: sourceName,
                              needsInstall: installed == nil && foreign == nil, newProgress: progress, needsMatch: foreign != nil))
        }
        // Sources the other app keeps as one series. One AniNext can read leads, so the series opens.
        let places = Dictionary(items.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { first, _ in first })
        for group in backup.linked {
            let members = group.compactMap { places[$0] }.filter { items[$0].title != nil }
            guard let lead = members.first(where: { items[$0].action != .duplicate && !items[$0].needsMatch }) ?? members.first else { continue }
            for index in members where index != lead && items[index].action == .add && items[index].series.inLibrary {
                items[index] = items[index].twin(of: items[lead].id)
            }
        }
        // The same series saved from two sources in the backup: the first is added, later ones are duplicates of it.
        var anchors: [String: Item] = [:]
        for index in items.indices where items[index].action == .add && items[index].series.inLibrary {
            let item = items[index]
            let keys = MangaDuplicateFinder.keys(item.series.title)
            if let anchor = keys.lazy.compactMap({ anchors[$0] }).first {
                guard anchor.title?.id != item.title?.id else { continue }
                items[index] = item.twin(of: anchor.id)
            } else {
                for key in keys where anchors[key] == nil { anchors[key] = item }
            }
        }
        self.items = items

        var counts: [String: Int] = [:]
        for series in backup.series { counts[series.sourceID, default: 0] += 1 }
        sources = counts.keys.map { (id: String) -> Source in
            let backupSource = backup.source(id)
            let state: Source.State
            if let reference = resolver.installed[id] {
                state = resolver.inactive[reference.extensionID]?.contains(id) == true
                    ? .languageOff(extensionID: reference.extensionID, language: reference.language) : .installed
            } else if let available = resolver.available[id] {
                state = .installable(extensionID: available.reference.extensionID, extensionName: available.extensionName, adult: available.adult)
            } else if backup.format.origin != nil, Int64(id) == nil {
                state = .needsMatch
            } else {
                state = .unavailable
            }
            let name = resolver.installed[id]?.name ?? resolver.available[id]?.reference.name ?? backupSource?.name ?? L("Unknown source")
            let language = resolver.installed[id]?.language ?? resolver.available[id]?.reference.language ?? backupSource?.language
            return Source(id: id, name: name, language: language, state: state, count: counts[id] ?? 0)
        }.sorted { $0.count != $1.count ? $0.count > $1.count : $0.name.localizedStandardCompare($1.name) == .orderedAscending }

        var names: [String] = []
        for category in backup.categories where !names.contains(where: { $0.caseInsensitiveCompare(category.name) == .orderedSame }) {
            if let clean = SavedCategories.clean(category.name) { names.append(clean) }
        }
        for series in backup.series {
            for name in series.categories {
                if let clean = SavedCategories.clean(name), !names.contains(where: { $0.caseInsensitiveCompare(clean) == .orderedSame }) { names.append(clean) }
            }
        }
        categories = names.map { CategoryPreview(name: $0, exists: saved.nameTaken($0)) }

        var seen = Set<Int>()
        links = items.compactMap { item -> Link? in
            guard item.title != nil, item.action != .unavailable,
                  let tracker = item.series.trackers.first(where: { $0.mangaBakaID != nil }), let id = tracker.mangaBakaID,
                  seen.insert(id).inserted else { return nil }
            return Link(seriesID: id, title: tracker.title.flatMap { $0.isEmpty ? nil : $0 } ?? item.series.title, backupID: item.id)
        }
    }

    // MARK: Summary

    public func entries(_ action: Action) -> [Item] { items.filter { $0.action == action } }
    public var library: [Item] { items.filter(\.series.inLibrary) }
    public var historyOnly: [Item] { items.filter { !$0.series.inLibrary && $0.action != .unavailable } }
    /// Series that get a source in AniNext after the import.
    public var needsMatch: [Item] { items.filter { $0.needsMatch && $0.action != .duplicate } }
    /// Linking adds a source, and a list has none.
    public var canLink: Bool { format.origin != .list }
    public var installable: [Source] { sources.filter { if case .installable = $0.state { return true }; return false } }

    public func selected(_ options: LibraryImportOptions) -> [Item] {
        items.filter { item in
            guard item.title != nil, !options.excluded.contains(item.id) else { return false }
            switch item.action {
            case .unavailable: return false
            case .duplicate: return options.choice(for: item.id) != .skip
            case .add, .update: return item.series.inLibrary || options.includeHistory
            }
        }
    }

    // MARK: Apply

    /// Merges the selected series into the reading state.
    /// Nothing already in AniNext is removed, unsaved or moved back.
    public func apply(_ options: LibraryImportOptions, to state: inout MangaReadingState, now: Date = Date()) -> LibraryImportResult {
        var result = LibraryImportResult()
        let chosen = selected(options)
        var index = Dictionary(state.records.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { first, _ in first })
        for item in chosen {
            guard let title = item.title else { continue }
            let series = item.series
            let position: Int
            if let found = index[title.id] {
                position = found
                result.updated += 1
            } else {
                state.records.append(MangaReadingRecord(title: title, saved: false, addedAt: series.addedAt ?? now))
                position = state.records.count - 1
                index[title.id] = position
                result.added += 1
            }
            var record = state.records[position]
            record.title = MangaTitleReference(source: record.title.source, manga: Self.fill(record.title.manga, from: series))
            if series.inLibrary && !record.saved {
                record.saved = true
                record.savedAt = record.savedAt ?? series.addedAt ?? now
                result.saved += 1
            }
            if let backupLast = series.lastReadAt, backupLast > (record.lastReadAt ?? .distantPast) {
                record.lastReadAt = backupLast
                if let url = series.resumeChapterURL { record.lastChapterURL = url }
            } else if record.lastChapterURL == nil, let url = series.resumeChapterURL {
                record.lastChapterURL = url
            }
            if record.chapterURLs == nil, let urls = series.chapterURLs, !urls.isEmpty {
                record.chapterURLs = urls
                if let numbers = series.chapterNumbers, numbers.count == urls.count { record.chapterNumbers = numbers }
            }
            if let through = series.readThrough, through > (record.readThrough ?? 0) {
                // One mark, but it stands for every chapter up to it.
                result.progress += max(1, Int(through) - Int(record.readThrough ?? 0))
                record.positions.removeAll { $0.chapterURL == MangaReadingPosition.throughURL }
                record.positions.append(.through(through, at: series.lastReadAt ?? series.addedAt ?? now))
            }
            for chapter in series.chapters {
                let fallback = chapter.lastReadAt ?? series.lastReadAt ?? series.addedAt ?? createdAt ?? Date(timeIntervalSince1970: 0)
                if chapter.read || chapter.lastPageRead > 0 {
                    let incoming = Self.position(chapter, updatedAt: fallback)
                    if let i = record.positions.firstIndex(where: { $0.chapterURL == chapter.url }) {
                        let merged = Self.merge(record.positions[i], incoming)
                        if merged != record.positions[i] { record.positions[i] = merged; result.progress += 1 }
                    } else {
                        record.positions.append(incoming); result.progress += 1
                    }
                }
                if chapter.bookmarked, record.bookmarks?.contains(chapter.url) != true {
                    record.bookmarks = (record.bookmarks ?? []).union([chapter.url]); result.bookmarks += 1
                }
            }
            state.records[position] = record
            result.imported.append(title.id)
        }
        // Duplicates the person chose to link join the series they match.
        let chosenIDs = Set(chosen.map(\.id))
        for item in chosen where canLink && item.action == .duplicate && options.choice(for: item.id) == .link {
            guard let title = item.title else { continue }
            var anchor = item.existingID
            if anchor == nil, let twin = item.twinID, chosenIDs.contains(twin) {
                anchor = items.first { $0.id == twin }?.title?.id
            }
            guard let anchor, anchor != title.id else { continue }
            result.sourceLinks.append([anchor, title.id])
            if state.link([anchor, title.id], now: now) != nil { result.joined += 1 }
        }
        let origins = Dictionary(state.records.map { ($0.id, $0.title.source.origin) }, uniquingKeysWith: { first, _ in first })
        let saved = Set(state.records.filter(\.saved).map(\.id))
        result.needsMatch = result.imported.filter { id in
            guard saved.contains(id) else { return false }
            return (state.group(containing: id)?.members ?? [id]).allSatisfy { (origins[$0] ?? nil) != nil }
        }
        return result
    }

    /// Adds the selected series to their backup categories, creating the ones AniNext doesn't have.
    public func apply(_ options: LibraryImportOptions, to categories: inout SavedCategories) -> (created: Int, assigned: Int) {
        var created = 0, assigned = 0
        let chosen = selected(options)
        if options.categories {
            // Backup categories join AniNext ones with the same name; the rest are created in backup order.
            for preview in self.categories where !preview.exists {
                guard chosen.contains(where: { item in item.series.categories.contains { SavedCategories.clean($0) == preview.name } }) else { continue }
                if Self.category(named: preview.name, in: categories) == nil, categories.create(preview.name) != nil { created += 1 }
            }
            for item in chosen {
                guard let title = item.title else { continue }
                for name in item.series.categories {
                    guard let clean = SavedCategories.clean(name), let id = Self.category(named: clean, in: categories) else { continue }
                    if !categories.contains(title.id, in: id) { categories.set([title.id], in: id, included: true); assigned += 1 }
                }
            }
        }
        return (created, assigned)
    }

    static func category(named name: String, in categories: SavedCategories) -> UUID? {
        categories.categories.first { $0.name.compare(name, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame }?.id
    }

    /// Stands in for another app's source. Nil when an extension could read it, so there is one to look for instead.
    static func placeholder(_ series: LibraryBackup.Series, name: String, format: LibraryBackup.Format) -> MangaSourceReference? {
        guard let origin = format.origin, Int64(series.sourceID) == nil else { return nil }
        return MangaSourceReference(extensionID: origin.extensionID, sourceID: series.sourceID,
                                    name: origin == .list ? origin.name : name + " · " + origin.name,
                                    language: series.language ?? "", homeURL: "", adult: series.adult)
    }

    static func manga(_ series: LibraryBackup.Series) -> SourceManga {
        SourceManga(url: series.url, title: series.title, author: series.author, artist: series.artist,
                    description: series.description, genre: series.genres.joined(separator: ", "), status: series.status,
                    thumbnailURL: series.thumbnailURL, memo: series.memo)
    }

    /// Keeps AniNext's details and only fills in what's blank.
    static func fill(_ manga: SourceManga, from series: LibraryBackup.Series) -> SourceManga {
        SourceManga(url: manga.url, title: manga.title.isEmpty ? series.title : manga.title,
                    author: manga.author.isEmpty ? series.author : manga.author,
                    artist: manga.artist.isEmpty ? series.artist : manga.artist,
                    description: manga.description.isEmpty ? series.description : manga.description,
                    genre: manga.genre.isEmpty ? series.genres.joined(separator: ", ") : manga.genre,
                    status: manga.status == 0 ? series.status : manga.status,
                    thumbnailURL: manga.thumbnailURL.isEmpty ? series.thumbnailURL : manga.thumbnailURL, memo: manga.memo ?? series.memo)
    }

    static func position(_ chapter: LibraryBackup.Chapter, updatedAt: Date) -> MangaReadingPosition {
        // Without a page count, resume on the saved page and let the reader correct the count.
        let count = chapter.pageCount ?? (chapter.lastPageRead + 1)
        return MangaReadingPosition(chapterURL: chapter.url, chapterName: chapter.name, pageIndex: chapter.lastPageRead,
                                    pageCount: max(count, chapter.lastPageRead + 1), fraction: 0, completed: chapter.read,
                                    updatedAt: updatedAt)
    }

    /// A read mark always survives; otherwise the more recent position wins, and ties keep AniNext's.
    static func merge(_ current: MangaReadingPosition, _ incoming: MangaReadingPosition) -> MangaReadingPosition {
        let newer = incoming.updatedAt > current.updatedAt ? incoming : current
        let completed = current.completed || incoming.completed
        guard completed != newer.completed else { return newer }
        return MangaReadingPosition(chapterURL: newer.chapterURL, chapterName: newer.chapterName.isEmpty ? current.chapterName : newer.chapterName,
                                    pageIndex: newer.pageIndex, pageCount: newer.pageCount, fraction: newer.fraction,
                                    completed: completed, updatedAt: max(current.updatedAt, incoming.updatedAt))
    }
}

extension LibraryImportPlan.Item {
    /// The same item as another source of an earlier one.
    fileprivate func twin(of id: String) -> Self {
        Self(series: series, title: title, action: .duplicate, existingID: nil, sourceName: sourceName,
             needsInstall: needsInstall, newProgress: newProgress, twinID: id, needsMatch: needsMatch)
    }
}

public struct LibraryImportOptions: Equatable, Sendable {
    /// What to do with a backup series that matches one AniNext already has.
    public enum DuplicateChoice: String, CaseIterable, Sendable {
        /// Add it as another source of the matching series.
        case link
        /// Add it as its own saved series.
        case separate
        /// Leave it out.
        case skip
    }
    /// Series only in reading history, not in the other app's library.
    public var includeHistory = true
    /// The choice for every duplicate the person hasn't decided one by one.
    public var duplicates = DuplicateChoice.link
    /// Choices made for single duplicates, by backup series ID.
    public var duplicateChoices: [String: DuplicateChoice] = [:]
    public var categories = true
    /// Link MangaBaka entries tracked in the other app to the imported series.
    public var links = true
    /// Backup series the person left out.
    public var excluded: Set<String> = []
    public init() {}
    /// What fits a kind of backup: a series from a list adds nothing to one already here.
    public init(format: LibraryBackup.Format) { if format.origin == .list { duplicates = .skip } }
    public func choice(for id: String) -> DuplicateChoice { duplicateChoices[id] ?? duplicates }
}

public struct LibraryImportResult: Equatable, Sendable {
    public var added = 0
    public var updated = 0
    /// Series newly marked as saved (added, or history-only ones now in the library).
    public var saved = 0
    public var progress = 0
    public var bookmarks = 0
    public var categoriesCreated = 0
    public var categorized = 0
    public var linked = 0
    /// Record ID pairs linked as one series: the series already there first.
    public var sourceLinks: [[String]] = []
    /// Duplicates added as another source of a series.
    public var joined = 0
    /// Record IDs touched by the import.
    public var imported: [String] = []
    /// Saved series that can't be read until they get a source in AniNext.
    public var needsMatch: [String] = []
    public init() {}
}
