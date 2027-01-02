import SwiftUI
import CryptoKit
import AnimeCore

@MainActor
final class MangaExtensionStore: ObservableObject, MangaCatalogLoading {
    @Published private(set) var state = MangaExtensionState() { didSet { version += 1 } }
    /// Goes up with every change of `state`.
    private(set) var version = 0
    /// Everything the added lists offer, each extension once. Keiyoushi's comes before another list's.
    @Published private(set) var catalog: MangaExtensionCatalog?
    /// What each list offers, by its address, and when it was last asked.
    @Published private(set) var catalogs: [String: MangaExtensionCatalog] = [:]
    @Published private(set) var checked: [String: Date] = [:]
    @Published private(set) var refreshing = false
    @Published private(set) var installing: String?
    @Published private(set) var updatingAll = false
    @Published private(set) var updateProgress = ""
    /// Progress of a bulk remove or turn-off from the sources page.
    @Published private(set) var bulkProgress: String?
    @Published private(set) var notice: String?
    @Published private(set) var loading = true
    @Published private(set) var unreadableState = false
    @Published private var settingsVersions: [String: String] = [:]
    @Published private var sourceRevisions: [String: String] = [:]
    @Published var error: String?
    private let client = MangaRepositoryClient()
    private let storage: MangaExtensionStorage
    private let settingsVault = MangaSourceSettingsVault()
    private var settingsCache: [String: MangaSourceSettings] = [:]
    private var writingSettings = false
    /// Checksums of the installed files already checked since the app started.
    private var verified = Set<String>()
    /// Packages sync couldn't download, and when to try them again.
    private var syncRetries: [String: (version: Int64, after: Date)] = [:]
    private var loaded = false
    private var loadTask: Task<Void, Never>?
    init() {
        var directory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("MangaExtensions", isDirectory: true)
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("--ui-manga-extensions") {
            directory = FileManager.default.temporaryDirectory.appendingPathComponent("manga-ui-\(UUID().uuidString)", isDirectory: true)
        }
        #endif
        storage = MangaExtensionStorage(directory: directory)
    }
    var busy: Bool { loading || refreshing || installing != nil || updatingAll || unreadableState || writingSettings || bulkProgress != nil }
    /// The added lists, Keiyoushi first.
    var repositories: [MangaRepository] { (state.repositoryAdded ? [.keiyoushi] : []) + state.lists.map(\.repository) }
    /// When the list asked longest ago was asked.
    private var lastRefresh: Date { repositories.map { checked[$0.id] ?? .distantPast }.min() ?? .distantPast }
    func name(_ repository: MangaRepository) -> String {
        repository.isKeiyoushi ? "Keiyoushi" : state.lists.first { $0.id == repository.id }?.name ?? repository.label
    }
    /// The list an extension is from, where it isn't Keiyoushi.
    func otherList(_ entry: MangaExtensionDescriptor) -> String? {
        entry.list.map { id in state.lists.first { $0.id == id }?.name ?? (try? MangaRepository(id))?.label ?? id }
    }
    /// What one list offers, or all of them where that list isn't added.
    func offered(_ list: String) -> MangaExtensionCatalog? { repositories.contains { $0.id == list } ? catalogs[list] : catalog }
    func offeredName(_ list: String) -> String {
        if let chosen = repositories.first(where: { $0.id == list }) ?? (repositories.count == 1 ? repositories.first : nil) { return name(chosen) }
        return repositories.isEmpty ? "Keiyoushi" : L("your lists")
    }
    private func catalog(of entry: MangaExtensionDescriptor) -> MangaExtensionCatalog? { catalogs[entry.list ?? MangaRepository.keiyoushi.id] }
    var updates: [MangaExtensionDescriptor] {
        state.installations.compactMap { update(for: $0) }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
    func installed(_ id: String) -> InstalledMangaExtension? { state.installations.first { $0.id == id } }
    func update(for entry: InstalledMangaExtension) -> MangaExtensionDescriptor? {
        catalog(of: entry.descriptor)?.update(for: entry)
    }
    func load(refreshCatalog: Bool = true) async {
        if let loadTask { await loadTask.value }
        else if !loaded {
            loaded = true
            let task = Task { [weak self] in
                guard let self else { return }
                await self.loadLocalState()
            }
            loadTask = task; await task.value
        }
        #if DEBUG
        if MangaReaderPreview.active { return }
        #endif
        // Cloud sync only needs the installed local state. A catalog download
        // must not delay its initial check or the app's foreground arrival.
        if refreshCatalog && state.hasLists && !unreadableState && Date().timeIntervalSince(lastRefresh) > 6 * 3600 { await refresh() }
    }
    private func loadLocalState() async {
        defer { loading = false; loadTask = nil }
        #if DEBUG
        if MangaReaderPreview.active {
            state = MangaReaderPreview.extensionState; catalogs = MangaReaderPreview.catalogs
            checked = catalogs.mapValues { _ in Date().addingTimeInterval(-3600) }; await arrange(); return
        }
        #endif
        do {
            state = try await storage.load()
            for repository in repositories {
                guard let cached = try? await storage.cachedCatalog(repository) else { continue }
                catalogs[repository.id] = cached.catalog; checked[repository.id] = cached.fetchedAt
            }
            await arrange()
        } catch {
            unreadableState = true
            self.error = L("Saved manga extensions could not be read. Existing files have been kept. Reopen the app before changing them.")
        }
    }
    private func arrange() async {
        let all = repositories.compactMap { catalogs[$0.id] }
        catalog = all.count > 1 ? await Task.detached(priority: .userInitiated) { MangaExtensionCatalog.merged(all) }.value : all.first
    }
    /// Asks every added list again; without any, Keiyoushi's is added.
    /// `quiet` is the automatic launch check: it leaves the extension
    /// manager's notice and error alone, and a failure (offline) is silent.
    func refresh(quiet: Bool = false) async {
        guard !refreshing, installing == nil, !updatingAll, !unreadableState, !loading else { return }
        refreshing = true
        if !quiet { error = nil; notice = nil }
        defer { refreshing = false }
        let failures = await fetch(repositories.isEmpty ? [.keiyoushi] : repositories)
        guard !quiet, !Task.isCancelled else { return }
        if failures.isEmpty { notice = updates.isEmpty ? L("Extensions are up to date.") : L("\(updates.count) extension update(s) available.") }
        else { error = failures.map { repositories.count > 1 ? "\(name($0.0)): \($0.1.localizedDescription)" : $0.1.localizedDescription }.joined(separator: "\n") }
    }
    /// Adds the list a link leads to. `key` is the signing key another device knows it by.
    func add(_ repository: MangaRepository, key: String? = nil, quiet: Bool = false) async throws {
        guard !busy else { throw CancellationError() }
        refreshing = true
        if !quiet { error = nil; notice = nil }
        defer { refreshing = false }
        if let failure = await fetch([repository], key: key).first { throw failure.1 }
        try Task.checkCancellation()
        if !quiet, let count = catalogs[repository.id]?.extensions.count {
            notice = L("\(name(repository)) was added.") + " " + L(count, "1 extension", "\(count.formatted()) extensions")
        }
    }
    /// One list that can't be had leaves the others, and what is kept of it.
    private func fetch(_ wanted: [MangaRepository], key: String? = nil) async -> [(MangaRepository, Error)] {
        #if DEBUG
        if MangaReaderPreview.active {
            for repository in wanted {
                guard let value = MangaReaderPreview.catalog(of: repository) else { return [(repository, MangaExtensionError.invalidRepository)] }
                if repository.isKeiyoushi { state.repositoryAdded = true }
                else if !state.lists.contains(where: { $0.id == repository.id }), let list = try? MangaExtensionList(repository: repository, name: value.name, signingKey: value.signingKey) { state.lists.append(list) }
                catalogs[repository.id] = value; checked[repository.id] = Date()
            }
            await arrange(); return []
        }
        #endif
        let client = client
        let answers = await withTaskGroup(of: (MangaRepository, Result<MangaExtensionCatalog, Error>).self) { group in
            for repository in wanted {
                group.addTask {
                    do { return (repository, .success(try await client.catalog(repository: repository))) }
                    catch { return (repository, .failure(error)) }
                }
            }
            var all: [MangaRepository: Result<MangaExtensionCatalog, Error>] = [:]
            for await (repository, answer) in group { all[repository] = answer }
            return all
        }
        var failures: [(MangaRepository, Error)] = []
        for repository in wanted where !Task.isCancelled {
            do {
                guard let value = try answers[repository]?.get() else { continue }
                if let key, value.signingKey != key { throw MangaExtensionError.listKeyChanged }
                let cached = CachedMangaCatalog(catalog: value)
                if repository.isKeiyoushi { state = try await storage.saveCatalog(cached) }
                else { state = try await storage.saveCatalog(cached, list: MangaExtensionList(repository: repository, name: value.name, signingKey: value.signingKey)) }
                catalogs[repository.id] = value; checked[repository.id] = cached.fetchedAt
            } catch { failures.append((repository, error)) }
        }
        await arrange()
        return failures
    }
    /// Checks the repository for newer versions of installed extensions when
    /// the app starts or returns after a while, at most every 30 minutes.
    func checkForUpdates() async {
        await load(refreshCatalog: false)
        #if DEBUG
        if MangaReaderPreview.active { return }
        #endif
        guard state.hasLists, !state.installations.isEmpty, !unreadableState,
              Date().timeIntervalSince(lastRefresh) > 30 * 60 else { return }
        await refresh(quiet: true)
    }
    /// Updates the Home banner offers: ones this runtime can run, without
    /// mature extensions unless the person shows them.
    func availableUpdates(includeAdult: Bool) -> [MangaExtensionDescriptor] {
        updates.filter { $0.supportsRuntime && (includeAdult || !$0.adult) }
    }
    /// `languages` applies to a new installation; `nil` keeps every language.
    /// Updates keep whatever languages the person already chose.
    func install(_ entry: MangaExtensionDescriptor, languages: Set<String>? = nil) async {
        guard !busy else { return }
        error = nil; notice = nil
        do { try await installPackage(entry, languages: languages); notice = L("\(entry.name) is ready.") }
        catch is CancellationError {} catch { self.error = error.localizedDescription }
    }
    func setLanguages(_ id: String, _ languages: Set<String>?) async {
        guard !busy else { return }
        do { state = try await storage.setLanguages(id, languages: languages) } catch { self.error = error.localizedDescription }
    }
    private func download(_ entry: MangaExtensionDescriptor) async throws -> (MangaExtensionDescriptor, Data) {
        // Only from lists that are added here.
        let key = state.lists.first { $0.id == entry.list }?.signingKey
        guard entry.list == nil || key != nil else { throw MangaExtensionError.listMissing }
        let first = try await client.verifiedPackage(entry, signingKey: key)
        do { try verify(first.1, descriptor: first.0); return first }
        catch MangaExtensionError.checksumMismatch {
            // A replaced upstream asset or stale CDN response gets one fresh
            // metadata/download attempt; mismatched bytes are never installed.
            let second = try await client.verifiedPackage(entry, signingKey: key, refresh: true)
            try verify(second.1, descriptor: second.0)
            return second
        }
    }
    private func installPackage(_ entry: MangaExtensionDescriptor, languages: Set<String>? = nil) async throws {
        installing = entry.id; defer { installing = nil }
        let (descriptor, apk) = try await download(entry)
        let inspection = try await MangaRuntime.inspect(apk, modern: descriptor.modernAPI)
        try Task.checkCancellation()
        let previous = installed(entry.id)
        let installation = try InstalledMangaExtension(descriptor: descriptor, inspection: inspection, enabled: previous?.enabled ?? true,
                                                       languages: previous.map(\.languages) ?? languages)
        state = try await storage.commit(installation, apk: apk)
        for source in previous?.sources ?? [] {
            MangaRuntime.releaseKeptSource(source.id)
            // The website doesn't have to be verified again for an update.
            if let old = previous?.descriptor.sha256, let new = descriptor.sha256 {
                let from = MangaRuntime.sessionKey(apkSHA256: old, sourceID: source.id), to = MangaRuntime.sessionKey(apkSHA256: new, sourceID: source.id)
                MangaSourceCookieJar.shared.move(from: from, to: to)
                MangaSessionKeeper.shared.move(from: from, to: to)
            }
        }
    }
    /// `only` limits the run to those extensions (the page's selection).
    func updateAll(includeAdult: Bool, only: Set<String>? = nil) async {
        guard !busy else { return }
        let pending = updates.filter { $0.supportsRuntime && (includeAdult || !$0.adult) && (only?.contains($0.id) ?? true) }
        guard !pending.isEmpty else { return }
        updatingAll = true; error = nil; notice = nil
        defer { updatingAll = false; updateProgress = "" }
        var complete = 0, failures: [String] = []
        for (index, entry) in pending.enumerated() {
            if Task.isCancelled { break }
            updateProgress = L("\(index + 1) of \(pending.count) · \(entry.name)")
            do { try await installPackage(entry); complete += 1 }
            catch is CancellationError { break }
            catch { failures.append("\(entry.name): \(error.localizedDescription)") }
        }
        notice = L("Updated \(complete) of \(pending.count) extensions.") + (Task.isCancelled ? L(" Update stopped.") : "")
        if !failures.isEmpty { error = failures.joined(separator: "\n") }
    }
    func retryLoad() async {
        guard !loading, !refreshing, installing == nil, !updatingAll else { return }
        loaded = false; unreadableState = false; loading = true; error = nil
        await load()
    }
    func setEnabled(_ id: String, _ enabled: Bool) async {
        guard !busy else { return }
        do { state = try await storage.setEnabled(id, enabled: enabled) } catch { self.error = error.localizedDescription }
    }
    /// Turns several extensions on or off, one write at a time.
    func setEnabled(_ ids: [String], _ enabled: Bool) async {
        guard !busy, !ids.isEmpty else { return }
        error = nil; notice = nil
        defer { bulkProgress = nil }
        var failures: [String] = []
        for (index, id) in ids.enumerated() {
            bulkProgress = enabled ? L("Turning on \(index + 1) of \(ids.count)") : L("Turning off \(index + 1) of \(ids.count)")
            do { state = try await storage.setEnabled(id, enabled: enabled) }
            catch { failures.append("\(installed(id)?.descriptor.name ?? id): \(error.localizedDescription)") }
        }
        notice = enabled ? L("Turned on \(ids.count - failures.count) of \(ids.count) extensions.") : L("Turned off \(ids.count - failures.count) of \(ids.count) extensions.")
        if !failures.isEmpty { error = failures.joined(separator: "\n") }
    }
    /// Removes several extensions with their sessions, caches and settings links.
    func remove(_ ids: [String]) async {
        guard !busy, !ids.isEmpty else { return }
        error = nil; notice = nil
        defer { bulkProgress = nil }
        var failures: [String] = []
        for (index, id) in ids.enumerated() {
            bulkProgress = L("Removing \(index + 1) of \(ids.count)")
            let name = installed(id)?.descriptor.name ?? id
            do { try await removePackage(id) } catch { failures.append("\(name): \(error.localizedDescription)") }
        }
        let removed = ids.count - failures.count
        notice = removed == 1 ? L("Removed 1 extension.") : L("Removed \(removed) extensions.")
        if !failures.isEmpty { error = failures.joined(separator: "\n") }
    }
    func remove(_ id: String) async {
        guard !busy else { return }
        do { try await removePackage(id) } catch { self.error = error.localizedDescription }
    }
    private func removePackage(_ id: String) async throws {
        let previous = installed(id)
        do {
            state = try await storage.remove(id)
            if let previous, let digest = previous.descriptor.sha256 {
                for source in previous.sources {
                    let key = MangaRuntime.sessionKey(apkSHA256: digest, sourceID: source.id)
                    MangaSourceCookieJar.shared.clear(source: key)
                    MangaSessionKeeper.shared.forget(source: key)
                    MangaRuntime.pictureRequests.forget(source: key)
                    MangaWebsiteReader.close(source: key)
                    MangaWebsiteProfiles.stores[key] = nil
                }
            }
            for source in previous?.sources ?? [] {
                MangaRuntime.releaseKeptSource(source.id)
                MangaRuntime.removeCache(sourceID: source.id)
            }
        }
    }
    /// A catalog extension downloaded and verified exactly as an installation
    /// would be, and inspected, but kept only in memory: nothing is saved and
    /// the package is gone when the caller lets go of it.
    func temporaryPackage(_ entry: MangaExtensionDescriptor) async throws -> (InstalledMangaExtension, Data) {
        let (descriptor, apk) = try await download(entry)
        let inspection = try await MangaRuntime.inspect(apk, modern: descriptor.modernAPI)
        try Task.checkCancellation()
        return (try InstalledMangaExtension(descriptor: descriptor, inspection: inspection, enabled: true, languages: nil), apk)
    }
    /// Its installed extensions stay, without updates.
    func remove(_ repository: MangaRepository) async {
        guard !busy else { return }
        do {
            #if DEBUG
            let preview = MangaReaderPreview.active
            #else
            let preview = false
            #endif
            if preview {
                if repository.isKeiyoushi { state.repositoryAdded = false } else { state.lists.removeAll { $0.id == repository.id } }
            } else if repository.isKeiyoushi { state = try await storage.removeRepository() }
            else { state = try await storage.removeList(repository.id) }
            catalogs[repository.id] = nil; checked[repository.id] = nil
            await arrange()
        } catch { self.error = error.localizedDescription }
    }
    /// Packages are fetched from the lists added here and go
    /// through the same release digest and runtime inspection as a manual
    /// installation. Synced metadata never supplies executable bytes.
    /// A pass downloads up to `limit` and says when there are more, so what is
    /// done so far is kept in between. One that can't be had doesn't hold up the rest.
    func applyDeviceSync(expected: [String: Data], desired: [String: Data], payload: DeviceSyncPayload, limit: Int = 8,
                         progress: (String) -> Void = { _ in }) async -> SyncPass {
        let ids = Set(expected.keys).union(desired.keys).filter { $0.hasPrefix("extension.") && expected[$0] != desired[$0] }.sorted()
            .compactMap { key in (try? DeviceSyncCoding.string(String(key.dropFirst(10)))).map { (key: key, id: $0) } }
        let repository = "extensions.repository", repositoryChanges = expected[repository] != desired[repository]
        let lists = Set(expected.keys).union(desired.keys).filter { $0.hasPrefix("list.") && expected[$0] != desired[$0] }.sorted()
        guard !ids.isEmpty || repositoryChanges || !lists.isEmpty else { return SyncPass() }
        guard !busy else { return SyncPass(notice: L("AniNext was busy with its sources. They come with the next sync or restore.")) }
        var pass = SyncPass(), failed: [String] = []
        // The list first: it has the version to download when the other device's is gone.
        let ownRepository = (try? DeviceSyncCoding.encode(state.repositoryAdded)) == expected[repository]
        let missing = ids.contains { payload.extensions[$0.id]?.package(installed: installed($0.id)?.descriptor, catalog: nil) != nil }
        if payload.repositoryAdded, ownRepository, repositoryChanges {
            progress(L("Getting the list of sources…"))
            try? await add(.keiyoushi, quiet: true)
            if !state.repositoryAdded { pass.notice = L("The list of sources couldn't be loaded. AniNext will try again.") }
        } else if state.hasLists, missing, Date().timeIntervalSince(lastRefresh) > 3600 {
            progress(L("Getting the list of sources…"))
            await refresh(quiet: true)
        }
        // Changed here in the meantime: the next pass has it.
        func unchanged(_ key: String, _ id: String) -> Bool {
            let here = state.lists.first { $0.id == id }.flatMap { try? DeviceSyncCoding.encode($0) }
            return here == expected[key]
        }
        for key in lists {
            guard let id = try? DeviceSyncCoding.string(String(key.dropFirst(5))), let list = payload.lists[id], unchanged(key, id) else { continue }
            // Only its name can differ where it is already added, and that comes with its next check.
            guard !state.lists.contains(where: { $0.id == id }) else { continue }
            progress(L("Getting the list of sources…"))
            do { try await add(list.repository, key: list.signingKey, quiet: true) }
            catch { pass.notice = L("The extension list “\(list.name)” couldn't be loaded. AniNext will try again.") }
        }
        var attempted = 0, left = ids.count
        passes: for (key, id) in ids {
            left -= 1
            if Task.isCancelled { break }
            guard !busy else { pass.more = true; break }
            // Changed here in the meantime: the next pass has it.
            guard installed(id).flatMap({ try? DeviceSyncCoding.encode(DeviceSyncMangaExtension($0)) }) == expected[key] else { continue }
            guard let item = payload.extensions[id] else { await remove(id); continue }
            if let package = item.package(installed: installed(id)?.descriptor, catalog: catalog(of: item.descriptor)) {
                if let retry = syncRetries[id], retry.version == package.versionCode, retry.after > Date() { failed.append(package.name); continue }
                guard attempted < limit else { pass.more = true; continue }
                attempted += 1
                progress(L("Getting \(package.name)") + (left > 0 ? L(", \(left) more to check…") : "…"))
                do { try await installPackage(package, languages: item.keptLanguages); syncRetries[id] = nil }
                catch is CancellationError { break passes }
                catch let limited as MangaRepositoryLimit {
                    pass.notice = limited.localizedDescription; pass.more = false
                    return pass
                } catch {
                    // Not asked for again at every pass, twice a minute.
                    syncRetries[id] = (package.versionCode, Date().addingTimeInterval(error is URLError ? 60 : 900))
                    failed.append(package.name); continue
                }
            }
            if let present = installed(id), present.enabled != item.enabled { await setEnabled(id, item.enabled) }
            if item.languages != nil, let present = installed(id), present.languages != item.keptLanguages { await setLanguages(id, item.keptLanguages) }
        }
        if repositoryChanges, !payload.repositoryAdded, ownRepository, !busy { await remove(.keiyoushi) }
        for key in lists where desired[key] == nil && !busy {
            guard let id = try? DeviceSyncCoding.string(String(key.dropFirst(5))), unchanged(key, id), let repository = try? MangaRepository(id) else { continue }
            await remove(repository)
        }
        if !failed.isEmpty { pass.notice = L("Couldn't download \(failed.formatted()). A source that is no longer published can't be installed.") }
        return pass
    }
    /// What a pass of sync left undone, and whether another one should follow at once.
    struct SyncPass { var notice: String?; var more = false }
    /// "Sync now" asks for everything again.
    func retrySyncedPackages() { syncRetries = [:] }
    func browse(extensionID: String, sourceID: String, mode: String, query: String, page: Int, filters: [MangaSourceFilter]) async throws -> SourceMangaPage {
        #if DEBUG
        if MangaReaderPreview.owns(extensionID) {
            try MangaReaderPreview.requireCheck(sourceID: sourceID)
            if mode == "search", let found = try await MangaReaderPreview.slowSearch(sourceID: sourceID, query: query) { return found }
            return try await MangaReaderPreview.browse(query: query, page: page, filters: filters)
        }
        #endif
        let (entry, apk) = try await storage.package(extensionID)
        guard let source = entry.sources.first(where: { $0.id == sourceID }) else { throw MangaExtensionError.sourceUnavailable }
        try await verifyOnce(apk, descriptor: entry.descriptor)
        let reference = MangaSourceReference(installation: entry, source: source)
        let settings = try await sourceConfiguration(reference)
        return try await MangaRuntime.browse(apk, source: source, modern: entry.descriptor.modernAPI, mode: mode, query: query, page: page,
            filters: filters, settings: settings)
    }
    func browse(extensionID: String, sourceID: String, mode: String, query: String, page: Int) async throws -> SourceMangaPage {
        try await browse(extensionID: extensionID, sourceID: sourceID, mode: mode, query: query, page: page, filters: [])
    }
    func filters(_ source: MangaSourceReference) async throws -> [MangaSourceFilter] {
        #if DEBUG
        if MangaReaderPreview.owns(source.extensionID) { return try await MangaReaderPreview.filters() }
        #endif
        let (entry, runtimeSource, apk) = try await context(source)
        let settings = try await sourceConfiguration(source)
        return try await MangaRuntime.filters(apk, source: runtimeSource, modern: entry.descriptor.modernAPI, settings: settings)
    }
    func book(_ title: MangaTitleReference) async throws -> MangaBook {
        #if DEBUG
        if MangaReaderPreview.owns(title.source.extensionID) {
            try MangaReaderPreview.requireCheck(sourceID: title.source.sourceID)
            return MangaReaderPreview.book(title.manga)
        }
        #endif
        let (entry, source, apk) = try await context(title.source)
        let settings = try await sourceConfiguration(title.source)
        return try await MangaRuntime.book(apk, source: source, modern: entry.descriptor.modernAPI, manga: title.manga, settings: settings)
    }
    func pages(_ source: MangaSourceReference, chapter: SourceMangaChapter) async throws -> [SourceMangaImage] {
        #if DEBUG
        if MangaReaderPreview.owns(source.extensionID) { return try MangaReaderPreview.pages(chapter) }
        #endif
        let (entry, runtimeSource, apk) = try await context(source)
        let settings = try await sourceConfiguration(source)
        return try await MangaRuntime.pages(apk, source: runtimeSource, modern: entry.descriptor.modernAPI, chapter: chapter, settings: settings)
    }
    /// A chapter's page, or a cover (`coverData`).
    func imageData(_ source: MangaSourceReference, image: SourceMangaImage) async throws -> Data {
        try await imageData(source, image: image, kind: .page)
    }
    func imageData(_ source: MangaSourceReference, image: SourceMangaImage, kind: SourcePictureRequests.Kind) async throws -> Data {
        #if DEBUG
        if MangaReaderPreview.owns(source.extensionID) {
            if kind == .cover { try await MangaReaderPreview.slowCover(image) }
            return try MangaReaderPreview.image(image)
        }
        #endif
        // From another app, with its cover's full address. No extension loads it.
        if source.origin != nil {
            guard let url = URL(string: image.imageURL), ["http", "https"].contains(url.scheme?.lowercased() ?? "") else { throw ServiceError.invalidResponse }
            let (data, response) = try await URLSessionTransport().data(for: URLRequest(url: url, timeoutInterval: 30))
            guard response.statusCode == 200, data.count <= 20_000_000 else { throw ServiceError.http(response.statusCode) }
            return data
        }
        // A check of the source is about the source, not about its website.
        guard MangaRuntime.trail == nil, MangaRuntime.attended, let entry = installed(source.extensionID), entry.enabled,
              let digest = entry.descriptor.sha256 else { return try await sourceImage(source, image: image, kind: kind) }
        return try await SourcePictureLoader.shared.data(source: MangaRuntime.sessionKey(apkSHA256: digest, sourceID: source.sourceID),
                                                         address: image.imageURL, kind: kind) {
            try await self.sourceImage(source, image: image, kind: kind)
        }
    }
    /// Loaded by the source itself.
    private func sourceImage(_ source: MangaSourceReference, image: SourceMangaImage, kind: SourcePictureRequests.Kind) async throws -> Data {
        let (entry, runtimeSource, apk) = try await context(source)
        let settings = try await sourceConfiguration(source)
        return try await MangaRuntime.image(apk, source: runtimeSource, modern: entry.descriptor.modernAPI, image: image, settings: settings, kind: kind)
    }
    /// A title's cover, loaded beside the others where the website allows it.
    func coverData(_ source: MangaSourceReference, image: SourceMangaImage) async throws -> Data {
        try await MangaRuntime.$quietSourceLoad.withValue(true) { try await imageData(source, image: image, kind: .cover) }
    }
    /// Covers of this source load directly, so more of them can be loaded ahead.
    func loadsCoversDirectly(_ source: MangaSourceReference, address: String) -> Bool {
        #if DEBUG
        if MangaReaderPreview.owns(source.extensionID) { return true }
        #endif
        if source.origin != nil { return true }
        guard let digest = installed(source.extensionID)?.descriptor.sha256, let url = URL(string: address) else { return false }
        return MangaRuntime.pictureRequests.headers(source: MangaRuntime.sessionKey(apkSHA256: digest, sourceID: source.sourceID), url: url) != nil
    }
    /// The same for every session with a source's website: a cover doesn't change with it.
    func coverVersion(_ source: MangaSourceReference) -> String { installed(source.extensionID)?.descriptor.sha256 ?? "unavailable" }
    /// Changes only when a package, saved setting or website session changes.
    /// Reading settings for the first time must not restart a running search.
    func searchRevision(_ source: MangaSourceReference) -> String {
        [installed(source.extensionID)?.descriptor.sha256 ?? "unavailable", sourceRevisions[source.id] ?? "initial"].joined(separator: ":")
    }
    func imageVersion(_ source: MangaSourceReference) -> String {
        let package = installed(source.extensionID)?.descriptor.sha256 ?? "unavailable"
        let settings = settingsVersions[source.id] ?? "unloaded"
        let session = sourceRevisions[source.id] ?? "initial"
        return [package, settings, session].joined(separator: ":")
    }
    func sourceSessionChanged(_ source: MangaSourceReference) {
        sourceRevisions[source.id] = UUID().uuidString
        // New cookies: let the extension start over rather than reuse what it
        // remembered from the old session (a failed key fetch, for example).
        MangaRuntime.releaseKeptSource(source.sourceID)
    }
    func sourceConfiguration(_ source: MangaSourceReference) async throws -> MangaSourceSettings {
        if let value = settingsCache[source.id] { return value }
        #if DEBUG
        if MangaReaderPreview.owns(source.extensionID) {
            let value = try MangaReaderPreview.loadSourceSettings()
            try cacheSettings(value, source: source)
            return value
        }
        #endif
        let value = try await settingsVault.load(source.id)
        if let cached = settingsCache[source.id] { return cached }
        try cacheSettings(value, source: source)
        return value
    }
    func sourceSettings(_ source: MangaSourceReference) async throws -> MangaSourceSettingsSchema {
        #if DEBUG
        if MangaReaderPreview.owns(source.extensionID) { return MangaReaderPreview.sourceSettings }
        #endif
        let (entry, runtimeSource, apk) = try await context(source)
        let settings = try await sourceConfiguration(source)
        let schema = try await MangaRuntime.sourceSettings(apk, source: runtimeSource, modern: entry.descriptor.modernAPI, settings: settings)
        guard schema.sourceID == source.sourceID else { throw MangaExtensionError.invalidSourceSettings }
        return schema
    }
    func saveSourceSettings(_ settings: MangaSourceSettings, source: MangaSourceReference, expectedVersion: String) async throws {
        guard !busy else { throw ServiceError.message(L("This extension is busy. Try saving source settings again in a moment.")) }
        writingSettings = true
        defer { writingSettings = false }
        guard installed(source.extensionID)?.descriptor.sha256 == expectedVersion else {
            throw ServiceError.message(L("This extension changed while settings were open. Reopen source settings and try again."))
        }
        _ = try await sourceConfiguration(source)
        _ = try settings.encoded()
        #if DEBUG
        if MangaReaderPreview.owns(source.extensionID) {
            try MangaReaderPreview.saveSourceSettings(settings)
            try cacheSettings(settings, source: source)
            return
        }
        #endif
        try await settingsVault.save(settings, sourceID: source.id)
        try cacheSettings(settings, source: source)
    }
    private func cacheSettings(_ settings: MangaSourceSettings, source: MangaSourceReference) throws {
        let data = try settings.encoded()
        if let previous = settingsCache[source.id], previous != settings {
            sourceRevisions[source.id] = UUID().uuidString
        }
        settingsCache[source.id] = settings
        settingsVersions[source.id] = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
    private func context(_ source: MangaSourceReference) async throws -> (InstalledMangaExtension, MangaRuntimeSource, Data) {
        let (entry, apk) = try await storage.package(source.extensionID)
        guard let runtimeSource = entry.sources.first(where: { $0.id == source.sourceID }) else { throw MangaExtensionError.sourceUnavailable }
        try await verifyOnce(apk, descriptor: entry.descriptor)
        return (entry, runtimeSource, apk)
    }
    /// An installed file is checked the first time it is used after the app
    /// started, and not again for every cover and page.
    private func verifyOnce(_ data: Data, descriptor: MangaExtensionDescriptor) async throws {
        guard let digest = descriptor.sha256 else { throw MangaExtensionError.checksumUnavailable }
        guard !verified.contains(digest) else { return }
        try await Task.detached(priority: .userInitiated) { [self] in try verify(data, descriptor: descriptor) }.value
        verified.insert(digest)
    }
    nonisolated private func verify(_ data: Data, descriptor: MangaExtensionDescriptor) throws {
        guard let expected = descriptor.sha256 else { throw MangaExtensionError.checksumUnavailable }
        let actual = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        guard actual == expected else { throw MangaExtensionError.checksumMismatch }
    }
}
