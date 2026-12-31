import SwiftUI
import AnimeCore

/// My Library's manga and novels, from MangaBaka. The whole list is kept, so
/// changing between its lists never waits.
struct MangaBakaLibraryView: View {
    @ObservedObject var page: LibraryPageState
    @EnvironmentObject private var account: MangaBakaStore
    @EnvironmentObject private var preferences: AppStore
    @EnvironmentObject private var links: MangaSourceLinkStore
    @EnvironmentObject private var navigation: AppNavigationStore
    /// Only for pull to refresh. Following them here would work the page out again for every change in a source or a chapter.
    @Environment(\.companionSessionStores) private var stores
    private var layout = SeriesLayoutChoice(.libraryReading)
    private var posterWidth = SeriesListPosterWidth()
    @AppStorage("mangabaka.library.sort") private var sortValue = ReadingLibrarySort.updated.rawValue
    @AppStorage("mangabaka.library.ascending") private var ascending = false
    @AppStorage(CoverDetails.key(.libraryReading)) private var savedDetails = ""
    private static let statuses: [MangaBakaReadingStatus] = [.reading, .planToRead, .completed, .paused, .dropped, .rereading, .considering]
    init(page: LibraryPageState) { self.page = page }

    @Environment(\.libraryStyle) private var style
    /// The list on the page. Nil shows them all: on the iPhone's shelves, and while a search looks through them.
    private var list: String? { style == .shelves || page.looksEverywhere(style) ? nil : page.reading }
    /// The Grid layout is always covers; the others can be a list.
    private var showsCovers: Bool { layout.isGrid || style == .grid }
    private var showsShelves: Bool { style == .shelves && page.query.isEmpty }
    /// Everything the content ratings allow.
    private var visible: [MangaBakaLibraryEntry] {
        account.library.filter { $0.series?.isVisible(contentFilter: preferences.mangaBakaContent) == true }
    }
    private func shown(_ all: [MangaBakaLibraryEntry]) -> [MangaBakaLibraryEntry] {
        let text = page.query.trimmingCharacters(in: .whitespacesAndNewlines)
        let values = all.filter { entry in
            guard list == nil || entry.state == list, let series = entry.series else { return false }
            return text.isEmpty || series.searchTitles.contains { $0.localizedCaseInsensitiveContains(text) }
        }
        return (ReadingLibrarySort(rawValue: sortValue) ?? .updated).sorted(values, ascending: ascending)
    }
    /// What the titles and the counts depend on.
    private struct Key: Equatable {
        let library: Int, connected: Bool, content: MangaBakaContentFilter, query: String, list: String?, sort: String, ascending: Bool
    }
    @State private var worked = LastAnswer<Key, LibraryTitles<MangaBakaLibraryEntry>>()
    private var titles: LibraryTitles<MangaBakaLibraryEntry> {
        let key = Key(library: account.libraryVersion, connected: account.connected, content: preferences.mangaBakaContent, query: page.query, list: list, sort: sortValue, ascending: ascending)
        return worked.value(for: key) {
            let all = account.connected ? visible : []
            return LibraryTitles(shown: shown(all), choices: account.connected ? choices(all) : []) { $0.state }
        }
    }

    var body: some View {
        let titles = titles, entries = titles.shown
        let firstLoad = account.connected && account.loadingLibrary && entries.isEmpty && page.query.isEmpty
        let covers = showsCovers && account.connected && account.libraryError == nil && (firstLoad || !entries.isEmpty)
        let lists = LibraryLists(choices: titles.choices, chosen: list ?? "", choose: { page.reading = $0; page.wide = false },
                                 searchIdentifier: "mangabaka-library-search", searchPrompt: L("Search your manga and novels"))
        LibraryPage(page: page, collection: .libraryReading, startsWithCovers: covers, identifier: "mangabaka-library", list: page.reading, lists: lists,
                    loading: account.connected && account.loadingLibrary && !firstLoad, refresh: pull) { viewport in
            if account.connected { content(titles, lists: lists, firstLoad: firstLoad, viewport: viewport) }
            else {
                LibraryEmpty(title: L("Your reading life, together"), symbol: "books.vertical",
                             detail: L("Connect MangaBaka to keep manga, manhwa, novels and more in My Library. You can explore without signing in.")) {
                    Button("Connect MangaBaka") { page.request = .connectReading }.buttonStyle(.borderedProminent).foregroundStyle(Theme.onAccent)
                }
            }
        } bar: {
            LibraryBar(page: page, lists: lists) { EmptyView() }
        }
        .environment(\.showsListStatus, list == nil && !showsShelves)
        .onChange(of: page.request, initial: true) { _, request in
            guard request == .sync else { return }
            page.request = nil
            Task { await refreshLibrary() }
        }
        // Opening the page again within a few minutes reuses the list instead of the network.
        .task(id: "\(account.connectionID)-\(account.revision)") {
            await account.loadCompleteLibrary(state: nil, refresh: !account.libraryIsFresh(state: nil))
        }
    }
    private func choices(_ all: [MangaBakaLibraryEntry]) -> [LibraryBarChoice] {
        let counts = Dictionary(grouping: all, by: \.state).mapValues(\.count)
        return Self.statuses.map { LibraryBarChoice(id: $0.rawValue, title: $0.label, count: counts[$0.rawValue] ?? 0, identifier: "mangabaka-library-status-" + $0.rawValue) }
    }

    @ViewBuilder private func content(_ titles: LibraryTitles<MangaBakaLibraryEntry>, lists: LibraryLists, firstLoad: Bool, viewport: SpotlightViewport) -> some View {
        let entries = titles.shown
        let details = CoverDetails(.libraryReading, saved: savedDetails), linked = links.linkedSeries(for: account)
        if let error = account.libraryError {
            LibraryColumn { NoticeView(message: error) { Task { await account.loadCompleteLibrary(state: nil, refresh: true) } } }.padding(.vertical, 14)
        }
        if firstLoad && showsCovers { CoverWallPlaceholder(collection: .libraryReading, viewport: viewport) }
        else if firstLoad { ProgressView("Loading your library…").frame(maxWidth: .infinity).padding(.vertical, 60) }
        else if entries.isEmpty { if account.libraryError == nil && !account.loadingLibrary { empty } }
        else if showsShelves {
            LibraryShelves(shelves: lists.shelves(first: page.reading) { titles.groups[$0] ?? [] }, section: .written) { entry, place in cover(entry, place: place, details: details, linked: linked) }
        } else if showsCovers {
            CoverWall(entries, collection: .libraryReading, width: viewport.width, underHeader: account.libraryError == nil, identifier: "mangabaka-library-grid",
                      ahead: CoversToCome { .address($0.series?.coverURL) }) { entry, place in cover(entry, place: place, details: details, linked: linked) }
        } else {
            LibraryColumn {
                SeriesList(items: entries, identifier: "mangabaka-library-list") { entry in
                    if let series = entry.series {
                        NavigationLink(value: MangaBakaSeriesRoute(series: series)) {
                            MangaBakaLibraryRow(entry: entry, series: series, posterWidth: posterWidth.width(in: min(viewport.width, 1040) - Spotlight.margin * 2))
                        }.buttonStyle(.plain).contextMenu { MangaLibrarySourceMenu(series: series) }
                    }
                }
            }.padding(.top, 14)
        }
        if account.connected && !firstLoad {
            LibraryFootnotes {
                AutomaticPageFooter(cursor: account.library.count, ready: account.hasMoreLibrary && !account.loadingLibrary && account.libraryError == nil) {
                    await account.loadCompleteLibrary(state: nil)
                }.id(account.connectionID)
                // Not during a refresh in place, which changes nothing that can be seen.
                if account.hasMoreLibrary && !account.isRefreshingLibraryInPlace {
                    Text("\(account.library.count.formatted()) titles loaded. Syncing the rest of the list for complete search and sorting…")
                }
                if let notice = account.notice { Text(notice).foregroundStyle(LinkStyle.tint) }
                if let date = account.librarySyncedAt { Text("Last synced \(date.formatted(.relative(presentation: .named)))") }
                MangaBakaAttribution()
            }
        }
    }
    @ViewBuilder private func cover(_ entry: MangaBakaLibraryEntry, place: CoverWallPlace, details: CoverDetails, linked: Set<Int>) -> some View {
        if let series = entry.series {
            LibraryReadingCover(account: account, linked: linked.contains(series.id), entry: entry, series: series, place: place, details: details,
                                identifier: "reading-library-title-\(series.id)")
        }
    }
    @ViewBuilder private var empty: some View {
        if page.query.isEmpty {
            LibraryEmpty(title: L("No titles here"), symbol: "book.closed", detail: L("Add a series from Explore, or choose another list.")) {
                Button("Explore manga and novels") { navigation.openReading() }.buttonStyle(.bordered)
            }
        } else {
            LibraryEmpty(title: L("No matching titles"), symbol: "magnifyingglass", detail: L("Try another title or list.")) {
                if list != nil { LibraryLookWider(title: L("Look in all your manga and novels")) { page.wide = true } }
            }
        }
    }
    /// There is nothing to pull for before MangaBaka is connected.
    private var pull: (@MainActor () async -> Void)? {
        guard account.connected else { return nil }
        return { await refreshLibrary() }
    }
    /// Pull to refresh: the list updates in place, then the shown titles'
    /// linked reading sources and covers are checked.
    private func refreshLibrary() async {
        await account.loadCompleteLibrary(state: nil, refresh: true)
        guard !Task.isCancelled, let stores else { return }
        let shown = titles.shown.compactMap(\.series)
        LibraryRefreshCenter.shared.check(
            sources: LibraryRefreshCenter.sources(for: shown, account: account, links: links, reading: stores.reading),
            covers: shown.compactMap(\.coverURL), listFailed: account.libraryError != nil,
            extensions: stores.extensions, reading: stores.reading)
    }
}

/// A reading-library entry in the list layout: the same row shape as the Anime tab.
struct MangaBakaLibraryRow: View {
    @EnvironmentObject private var account: MangaBakaStore
    @StateObject private var details = MangaBakaCardDetails()
    let entry: MangaBakaLibraryEntry
    let series: MangaBakaSeries
    var posterWidth: CGFloat = 128
    private var progressText: String {
        let chapter = L("Ch. \((entry.chapter ?? 0).formatted())")
        guard let volume = entry.volume else { return chapter }
        return chapter + L(" · Vol. \(volume.formatted())")
    }
    var body: some View {
        let full = details.complete(series)
        SeriesListRow(posterWidth: posterWidth) {
            SeriesRowContent(title: series.displayTitle, posterWidth: posterWidth) {
                MangaBakaCover(series: series, width: posterWidth, cornerRadius: 0, fillsHeight: true)
                    .overlay(alignment: .topLeading) { SeriesFormatBadge(title: series.formatLabel) }
                    .overlay { SeriesCoverProgress(value: progress(full), tint: .mint) }
            } details: {
                ReadingStatusLabel(state: entry.state)
                Text(progressText + (full.totalChapters.map { " / " + $0.formatted() } ?? ""))
                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                HStack(spacing: 10) {
                    MangaBakaSeriesFacts(series: full)
                    if let rating = entry.rating {
                        Text("Your score \(rating)").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    }
                }
            }
        } footer: {
            SeriesTagRow {
                MangaSourceLinkBadge(series: series)
                ForEach(full.genres.prefix(5), id: \.self) { SeriesTagChip(title: $0.label) }
            }
        }
        .contentShape(Rectangle())
        .onAppear { account.needDetails(series) }
    }
    private func progress(_ series: MangaBakaSeries) -> Double? {
        guard let total = series.totalChapters, total > 0 else { return nil }
        return min(1, max(0, (entry.chapter ?? 0) / total))
    }
}

struct MangaBakaTrackingView: View {
    @EnvironmentObject private var account: MangaBakaStore
    @Environment(\.dismiss) private var dismiss
    let series: MangaBakaSeries
    @State private var status = MangaBakaReadingStatus.planToRead.rawValue
    @State private var chapter = ""
    @State private var volume = ""
    @State private var rating = -1
    @State private var note = ""
    @State private var isPrivate = true
    @State private var existing = false
    @State private var ready = false
    @State private var loadedConnection: UUID?
    @State private var error: String?
    @State private var removing = false
    private var busy: Bool { account.saving.contains(series.id) }
    private var ratings: [Int] {
        let step = min(100, max(1, account.profile?.ratingSteps ?? 1))
        return Set(Array(stride(from: 0, through: 100, by: step)) + (rating >= 0 ? [rating] : [])).sorted()
    }
    var body: some View {
        Form {
            Section {
                Text(series.displayTitle).font(.headline)
                if let name = account.profile?.name { Text(L("MangaBaka · \(name)")).font(.caption).foregroundStyle(.secondary) }
            }
            if ready {
                Section("Reading progress") {
                    Picker("Status", selection: $status) {
                        ForEach(MangaBakaReadingStatus.allCases, id: \.self) { Text($0.label).tag($0.rawValue) }
                    }
                    LabeledContent("Chapter") { TextField("Not set", text: $chapter).keyboardType(.decimalPad).multilineTextAlignment(.trailing) }
                    LabeledContent("Volume") { TextField("Not set", text: $volume).keyboardType(.decimalPad).multilineTextAlignment(.trailing) }
                    Picker("Your score", selection: $rating) {
                        Text("Unrated").tag(-1)
                        ForEach(ratings, id: \.self) { Text("\($0)/100").tag($0) }
                    }
                }
                Section {
                    TextField("Personal notes", text: $note, axis: .vertical).lineLimit(3...8)
                    Toggle("Private entry", isOn: $isPrivate)
                } footer: { Text("Saved to your MangaBaka account. Finishing a chapter of a linked series here also moves this progress forward.") }
                if existing {
                    Section { Button("Remove from My Library", role: .destructive) { removing = true } }
                }
            } else if error == nil { ProgressView("Checking your MangaBaka entry…") }
            if let error {
                Section {
                    Text(error).foregroundStyle(.orange)
                    if !ready { Button("Try again") { Task { await load() } } }
                }
            }
        }.disabled(busy).navigationTitle(existing ? "Edit reading entry" : "Add to My Library").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() }.disabled(busy) }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { let connection = loadedConnection; Task { await save(connection: connection) } }
                        .disabled(!ready || busy || loadedConnection != account.connectionID)
                }
            }.task(id: account.connectionID) { await load() }
            .confirmationDialog("Remove this title from MangaBaka?", isPresented: $removing) {
                Button("Remove from My Library", role: .destructive) {
                    let connection = loadedConnection
                    Task {
                        guard let connection else { return }
                        do { try await account.remove(series, expectedConnection: connection); dismiss() }
                        catch is CancellationError {} catch { self.error = error.localizedDescription }
                    }
                }
            } message: { Text("Its saved progress, score and notes will be removed from your MangaBaka library, not just this device.") }
    }
    private func load() async {
        let connection = account.connectionID
        ready = false; loadedConnection = nil; error = nil; removing = false
        status = MangaBakaReadingStatus.planToRead.rawValue; chapter = ""; volume = ""
        rating = -1; note = ""; isPrivate = true; existing = false
        do {
            let entry = try await account.loadEntry(series); try Task.checkCancellation()
            guard connection == account.connectionID else { return }
            existing = entry != nil
            if let entry {
                guard MangaBakaReadingStatus(rawValue: entry.state) != nil else { throw MangaBakaError.message(L("This entry uses a reading status the app does not yet support. Edit it on MangaBaka.")) }
                status = entry.state; chapter = entry.chapter.map { $0.formatted(.number.grouping(.never)) } ?? ""
                volume = entry.volume.map { $0.formatted(.number.grouping(.never)) } ?? ""
                rating = entry.rating ?? -1; note = entry.note ?? ""; isPrivate = entry.isPrivate
            }
            loadedConnection = connection; ready = true
        } catch is CancellationError {} catch { if connection == account.connectionID { self.error = error.localizedDescription } }
    }
    private func number(_ text: String) throws -> Double? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty { return nil }
        let formatter = NumberFormatter(); formatter.numberStyle = .decimal; formatter.isLenient = false
        guard let value = formatter.number(from: text)?.doubleValue, value.isFinite, value >= 0 else {
            throw MangaBakaError.message(L("Progress must be a positive number, zero, or blank."))
        }
        return value
    }
    private func save(connection: UUID?) async {
        guard let connection, connection == account.connectionID else { return }
        error = nil
        do {
            let update = try MangaBakaLibraryUpdate(state: status, chapter: number(chapter), volume: number(volume),
                rating: rating < 0 ? nil : rating, note: note.isEmpty ? nil : note, isPrivate: isPrivate)
            try await account.save(series, update: update, existing: existing, expectedConnection: connection); dismiss()
        } catch is CancellationError {} catch { self.error = error.localizedDescription }
    }
}

struct MangaBakaAccountView: View {
    @EnvironmentObject private var account: MangaBakaStore
    var useAccount: (() -> Void)? = nil
    @State private var removingAccount: MangaBakaAccountIdentity?
    var body: some View {
        Form {
            Section {
                Label(account.connected ? "Connected to MangaBaka" : "Bring your reading library", systemImage: account.connected ? "checkmark.circle.fill" : "books.vertical")
                    .font(.headline).foregroundStyle(account.connected ? .mint : .primary)
                if let profile = account.profile { Text(profile.name).foregroundStyle(.secondary).privacySensitive().accessibilityIdentifier("mangabaka-active-name") }
                if account.connected {
                    Text("Your reading library, progress and recommendations belong to the selected account.").font(.subheadline).foregroundStyle(.secondary)
                    if let useAccount {
                        Button(action: useAccount) { Label("Open MangaBaka library", systemImage: "books.vertical") }
                            .foregroundStyle(.mint).accessibilityIdentifier("account-use-mangabaka")
                    }
                } else {
                    Text("Explore without signing in, or add an account to track your reading library.").font(.subheadline).foregroundStyle(.secondary)
                }
                if let error = account.accountError { Text(error).foregroundStyle(.orange) }
                if account.connecting { ProgressView("Connecting securely…") }
            }
            if !account.savedAccounts.isEmpty {
                Section {
                    ForEach(account.savedAccounts) { saved in
                        Button { account.selectAccount(saved.id) } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "person.crop.circle.fill").font(.title2).foregroundStyle(.mint)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(saved.name).foregroundStyle(.primary)
                                    Text(saved.id == account.activeAccountID ? "Active" : "Tap to switch")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Image(systemName: saved.id == account.activeAccountID ? "checkmark.circle.fill" : "arrow.right.circle")
                                    .foregroundStyle(saved.id == account.activeAccountID ? Color.mint : .secondary)
                            }.padding(.vertical, 6).contentShape(Rectangle())
                        }.buttonStyle(.plain).disabled(account.connecting || !account.saving.isEmpty)
                            .accessibilityLabel(L("Switch to \(saved.name)"))
                            .accessibilityValue(saved.id == account.activeAccountID ? "Active" : "Saved")
                            .accessibilityIdentifier("mangabaka-saved-account-" + (saved.profile?.id ?? saved.id.uuidString))
                            .swipeActions { Button("Remove", role: .destructive) { removingAccount = saved } }
                    }
                } header: { Text("Saved accounts") } footer: {
                    Text("Tap a name to switch immediately. Your other MangaBaka accounts stay saved.")
                }
            }
            Section(account.connected ? "Add another account" : "Connect your library") {
                MangaBakaKeyEntry()
            }
            if let selected = account.savedAccounts.first(where: { $0.id == account.activeAccountID }) {
                Section {
                    Button("Remove selected account", role: .destructive) { removingAccount = selected }
                        .disabled(account.connecting || !account.saving.isEmpty).accessibilityIdentifier("mangabaka-remove-selected")
                }
            }
            Section {
                Label("Stored on this device", systemImage: "lock.shield")
                Text("Each person connects with their own key. Saved accounts use this device's Keychain and keep separate reading libraries and recommendations.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }.navigationTitle("MangaBaka account").navigationBarTitleDisplayMode(.inline)
            .alert("Remove saved MangaBaka account?", isPresented: Binding(get: { removingAccount != nil }, set: { if !$0 { removingAccount = nil } })) {
                Button("Remove", role: .destructive) {
                    if let removingAccount { account.removeAccount(removingAccount.id) }
                    removingAccount = nil
                }
                Button("Cancel", role: .cancel) { removingAccount = nil }
            } message: {
                Text(L("Remove \(removingAccount?.name ?? L("this account")) from this device? Other saved accounts and online libraries stay available."))
            }
    }
}
