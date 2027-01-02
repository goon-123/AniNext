import SwiftUI
import AnimeCore

// My sources on iPhone: what is installed, what can be added and whether it all
// works, one tab each. iPad keeps the page with everything on it.

/// How a source is doing, from its last checks on this device.
enum SourceHealth: Equatable {
    case works, verify, failed, unchecked, off
    /// An extension's sources together: the one that needs something counts.
    static func of(_ records: [MangaSourceCheckRecord?]) -> SourceHealth {
        let results = records.compactMap { $0?.result }
        if results.contains(.verification) { return .verify }
        if results.contains(.failed) { return .failed }
        return results.contains(.read) ? .works : .unchecked
    }
    var word: String {
        switch self {
        case .works: return L("Works")
        case .verify: return L("Needs verification")
        case .failed: return L("Didn’t work")
        case .unchecked: return L("Not checked")
        case .off: return L("Off")
        }
    }
    var symbol: String {
        switch self {
        case .works: return "checkmark"
        case .verify: return "shield.lefthalf.filled"
        case .failed: return "exclamationmark.triangle"
        case .unchecked: return "minus"
        case .off: return "pause.fill"
        }
    }
    var color: Color {
        switch self {
        case .works: return .green
        case .verify: return .orange
        case .failed: return .red
        case .unchecked, .off: return .secondary
        }
    }
}

extension MangaSourceCheckRecord {
    /// What went wrong, in a few words. Nil when it read.
    var trouble: String? {
        switch result {
        case .read: return nil
        case .verification: return L("Needs verification")
        case .failed:
            switch MangaSourceCheck.Stage.allCases.first(where: { $0.title == stage }) {
            case .catalog: return L("Its list didn’t open")
            case .series: return L("Series didn’t open")
            case .pages: return L("Chapters didn’t open")
            case .image: return L("Pages didn’t load")
            case .search: return L("Search didn’t work")
            case nil: return L("Didn’t work")
            }
        }
    }
    /// The same with who can do something about it.
    var reason: String? {
        switch result {
        case .read: return nil
        case .verification: return L("The website wants its own check first.")
        case .failed:
            let who: String
            switch origin ?? .unknown {
            case .aniNext: who = L(" AniNext has to fix this.")
            case .website: who = L(" It’s the website, not AniNext.")
            case .source: who = L(" The extension needs an update.")
            case .connection: who = L(" This device was offline.")
            case .unknown: who = ""
            }
            return (trouble ?? L("Didn’t work")) + "." + who
        }
    }
}

struct MySourcesView: View {
    enum Tab: String, CaseIterable, Identifiable {
        case installed, add, health
        var id: String { rawValue }
        var title: String {
            switch self { case .installed: return L("Installed"); case .add: return L("Add"); case .health: return L("Health") }
        }
    }
    /// What leaving the card for another page or sheet does once it has closed.
    private final class Next { var action: (() -> Void)? }
    private struct Card: Identifiable { let id: String }

    @EnvironmentObject private var store: MangaExtensionStore
    @EnvironmentObject private var reading: MangaReadingStore
    @EnvironmentObject private var links: MangaSourceLinkStore
    @EnvironmentObject private var preferences: AppStore
    @Environment(\.stackNavigator) private var navigator
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(PhoneSourceOrder.storageKey) private var order = PhoneSourceOrder.alphabetical.rawValue
    @AppStorage("manga.sources.language") private var language = ""
    @StateObject private var batch = MangaSourceBatchCheck()
    @State private var tab: Tab
    @State private var query = ""
    @State private var selecting = false
    @State private var selected: Set<String> = []
    @State private var card: Card?
    @State private var next = Next()
    @State private var verifying: MangaSourceReference?
    @State private var removing: InstalledMangaExtension?
    /// A long list to check, waiting for a yes.
    @State private var confirming: [MangaSourceReference]?
    @State private var updateTask: Task<Void, Never>?
    @FocusState private var searching: Bool

    init(tab: Tab = .installed) { _tab = State(initialValue: tab) }

    private var mature: Bool { preferences.mangaBakaContent.allowsMatureSources }
    private var words: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        let listed = store.listedSources(mature: mature)
        let counts = batch.counts(listed)
        page(listed, counts)
            .scrollContentBackground(.hidden).scrollDismissesKeyboard(.immediately).background(Theme.background.ignoresSafeArea())
            .safeAreaInset(edge: .top, spacing: 0) { tabs(installed: store.state.installations.filter { mature || !$0.descriptor.adult }.count, needs: counts.failed + counts.verification) }
            .safeAreaInset(edge: .bottom) { selectionBar }
            .animation(AppMotion.content(reduceMotion), value: selecting)
            .navigationTitle("My sources").navigationBarTitleDisplayMode(.inline).toolbar(.visible, for: .navigationBar).tint(Theme.accent)
            .task {
                async let saved: Void = reading.load()
                async let packages: Void = store.load()
                async let linked: Void = links.load()
                _ = await (saved, packages, linked)
            }
            .onAppear { batch.reload() }
            .onDisappear { batch.stop(); updateTask?.cancel() }
            .onChange(of: store.state.installations.map(\.id)) { _, ids in selected.formIntersection(ids) }
            .sheet(item: $card, onDismiss: { next.action?(); next.action = nil }) { card in
                MySourceCard(id: card.id, batch: batch, leave: leave, check: { check($0) }, verify: { source in leave { verifying = source } })
            }
            .confirmationDialog("Remove \(removing?.descriptor.name ?? "")?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
                                titleVisibility: .visible, presenting: removing) { entry in
                Button("Remove", role: .destructive) { Task { await store.remove(entry.id) } }.accessibilityIdentifier("my-sources-remove-confirm")
            } message: { _ in Text("Your reading history stays.") }
            .sheet(item: $verifying) { source in MangaSourceSessionView(source: source, verifying: true) { start([source]) } }
            .confirmationDialog("Check \(confirming?.count ?? 0) sources?", isPresented: Binding(get: { confirming != nil }, set: { if !$0 { confirming = nil } }),
                                titleVisibility: .visible, presenting: confirming) { sources in
                Button("Check \(sources.count) sources") { start(sources) }
            } message: { sources in
                Text("This sends about \(sources.count * 6) requests to \(sources.count) websites, one source at a time.")
            }
    }
    @ViewBuilder private func page(_ listed: [MangaSourceReference], _ counts: MangaSourceBatchCheck.Counts) -> some View {
        switch tab {
        case .installed: installedPage
        case .add: MySourcesAdd(stop: { updateTask?.cancel() })
        case .health:
            MySourcesHealth(sources: listed, counts: counts, batch: batch, check: check, verify: { verifying = $0 }, open: { card = Card(id: $0.extensionID) })
        }
    }

    /// Closes the card, then does the rest: two things can't move at once.
    private func leave(_ action: @escaping () -> Void) { next.action = action; card = nil }
    private func check(_ sources: [MangaSourceReference]) {
        if sources.count <= 20 { start(sources) } else if card == nil { confirming = sources } else { leave { confirming = sources } }
    }
    private func start(_ sources: [MangaSourceReference]) {
        batch.start(sources, using: store) { [store] in store.installed($0.extensionID)?.descriptor.versionName }
    }

    // MARK: Tabs

    private func tabs(installed: Int, needs: Int) -> some View {
        HStack(spacing: 2) {
            ForEach(Tab.allCases) { item in
                let on = tab == item, count = item == .installed ? installed : item == .health ? needs : 0
                Button { choose(item) } label: {
                    HStack(spacing: 6) {
                        Text(item.title).font(.callout.weight(on ? .bold : .medium)).lineLimit(1).minimumScaleFactor(0.8)
                        if count > 0 {
                            Text("\(count)").font(.footnote.weight(.bold)).monospacedDigit().foregroundStyle(item == .health ? Color.black : .primary)
                                .padding(.horizontal, 6).frame(minWidth: 22, minHeight: 22)
                                .background(item == .health ? Color.orange : Color.primary.opacity(0.14), in: Capsule())
                        }
                    }.frame(maxWidth: .infinity, minHeight: 44).background(on ? Color.primary.opacity(0.16) : .clear, in: Capsule()).contentShape(Capsule())
                }.buttonStyle(.plain).accessibilityLabel(item.title).accessibilityValue(count == 0 ? "" : item == .health ? "\(count) need you" : "\(count)")
                    .accessibilityAddTraits(on ? .isSelected : []).accessibilityIdentifier("my-sources-tab-" + item.rawValue)
            }
        }.dynamicTypeSize(...DynamicTypeSize.accessibility1).padding(3).background(Theme.surface, in: Capsule())
            .padding(.horizontal, Spotlight.margin).padding(.vertical, 8).background(Theme.background)
    }
    private func choose(_ item: Tab) {
        guard tab != item else { return }
        searching = false; selecting = false; selected = []; tab = item
    }
    @ViewBuilder private var selectionBar: some View {
        if selecting {
            MangaExtensionSelectionBar(selecting: $selecting, selected: $selected, visible: shown.map(\.id), check: checkSelected).transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }

    private func checkSelected(_ entries: [InstalledMangaExtension]) {
        selecting = false; selected = []
        check(entries.filter(\.enabled).flatMap(\.references))
    }

    // MARK: Installed

    /// Installed extensions under the chosen language, by name.
    private var shown: [InstalledMangaExtension] {
        store.state.installations.filter { $0.descriptor.matches(query: words, language: language, includeAdult: mature) }
            .sorted { $0.descriptor.name.localizedStandardCompare($1.descriptor.name) == .orderedAscending }
    }
    private var installedPage: some View {
        let entries = shown, updates = entries.filter { store.update(for: $0) != nil }
        return List {
            CatalogSearchField(text: $query, prompt: L("Find an installed source"), identifier: "my-sources-search", clear: L("Clear the search"), searching: $searching,
                               submit: { if !words.isEmpty { navigator?.open(MangaSearchRoute(titles: [words])) } })
                .padding(.vertical, MySourcesAdd.corner).listRowInsets(EdgeInsets()).listRowBackground(Color.clear).listRowSeparator(.hidden)
            MySourcesStatus(stop: { updateTask?.cancel() })
            if !words.isEmpty { searchEverywhere }
            if !updates.isEmpty && words.isEmpty && !selecting && !store.updatingAll { updateCard(updates) }
            if store.state.installations.isEmpty { if !store.loading { none } }
            else { ForEach(Array(groups(entries).enumerated()), id: \.element.id) { index, group in section(group, first: index == 0, count: entries.count) } }
        }
        .listSectionSpacing(14).contentMargins(.top, 4, for: .scrollContent).accessibilityIdentifier("my-sources-installed")
        .refreshable { if store.state.hasLists { await store.refresh() } }
    }
    /// The field finds a source by its name as it is typed; this looks for the title in all of them.
    private var searchEverywhere: some View {
        Section {
            NavigationLink(value: MangaSearchRoute(titles: [words])) {
                Label("Search every source for “\(words)”", systemImage: "magnifyingglass").foregroundStyle(Theme.accent).frame(minHeight: 36)
            }.accessibilityIdentifier("manga-discover-stories")
        }.listRowBackground(Theme.surface)
    }
    private func updateCard(_ updates: [InstalledMangaExtension]) -> some View {
        Section {
            HStack(spacing: 12) {
                Image(systemName: "arrow.down.to.line").font(.title3).foregroundStyle(Theme.accent).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(updates.count == 1 ? "1 update" : "\(updates.count) updates").font(.body.weight(.semibold))
                    Text(updates.map(\.descriptor.name).joined(separator: ", ")).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
                }.frame(maxWidth: .infinity, alignment: .leading)
                Button { updateTask = Task { await store.updateAll(includeAdult: mature) } } label: { SourcePill(title: L("Update all"), strong: true) }
                    .buttonStyle(.plain).disabled(store.busy).accessibilityIdentifier("manga-update-all")
            }.accessibilityElement(children: .contain)
        }.listRowBackground(Theme.accent.opacity(0.14).background(Theme.background))
    }
    private var none: some View {
        ContentUnavailableView {
            Label("Add your first source", systemImage: "puzzlepiece.extension")
        } description: { Text("Install a manga or manhwa extension from Keiyoushi.") } actions: {
            Button("Add sources") { choose(.add) }.buttonStyle(.borderedProminent).foregroundStyle(Theme.onAccent)
        }.listRowBackground(Color.clear).listRowSeparator(.hidden)
    }

    private struct SourceGroup: Identifiable { let title: String; let items: [InstalledMangaExtension]; var id: String { title } }
    private func groups(_ entries: [InstalledMangaExtension]) -> [SourceGroup] {
        let pinned = reading.state.pinnedSources
        // Pinned ones stay on top of whatever order is chosen.
        func arranged(_ items: [InstalledMangaExtension]) -> [InstalledMangaExtension] {
            let top = Set(items.filter { $0.references.contains { pinned.contains($0.id) } }.map(\.id))
            return items.filter { top.contains($0.id) } + items.filter { !top.contains($0.id) }
        }
        switch PhoneSourceOrder(rawValue: order) ?? .alphabetical {
        case .alphabetical, .extensionPackage: return [SourceGroup(title: "", items: arranged(entries))]
        case .recent:
            let places = Dictionary(reading.state.recentSources.enumerated().map { ($0.element, $0.offset) }, uniquingKeysWith: { first, _ in first })
            let used = Dictionary(entries.map { ($0.id, $0.references.compactMap { places[$0.id] }.min() ?? .max) }, uniquingKeysWith: { first, _ in first })
            let sorted = entries.enumerated().sorted { (used[$0.element.id] ?? .max, $0.offset) < (used[$1.element.id] ?? .max, $1.offset) }.map(\.element)
            return [SourceGroup(title: "", items: arranged(sorted))]
        case .language:
            return Dictionary(grouping: entries) { entry in
                let codes = MangaLanguages.options(entry.activeSources.map(\.language))
                return codes.count == 1 ? MangaLanguages.name(codes[0]) : L("Several languages")
            }.map { SourceGroup(title: $0.key, items: arranged($0.value)) }.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        }
    }
    private func section(_ group: SourceGroup, first: Bool, count: Int) -> some View {
        Section {
            ForEach(group.items) { row($0) }
            if group.items.isEmpty { Text(words.isEmpty ? "No installed source has this language." : "No installed source has that name.").foregroundStyle(.secondary) }
        } header: {
            VStack(alignment: .leading, spacing: 4) {
                if first { listHeader(count) }
                if !group.title.isEmpty { Text(group.title).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary) }
            }.textCase(nil).listRowInsets(EdgeInsets(top: 0, leading: 2, bottom: 6, trailing: 2))
        }.listRowBackground(Theme.surface)
    }
    private func listHeader(_ count: Int) -> some View {
        HStack(spacing: 18) {
            Text(L(count, "1 installed", "\(count) installed")).font(.title3.weight(.bold)).foregroundStyle(Color.primary).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading).accessibilityAddTraits(.isHeader)
            if !selecting { orderMenu }
            if count > 0 {
                Button(selecting ? "Done" : "Select") { selecting.toggle(); selected = [] }.font(.body.weight(.semibold)).foregroundStyle(Theme.accent)
                    .frame(minHeight: 44).accessibilityIdentifier("manga-extensions-select")
            }
        }
    }
    private var orderMenu: some View {
        let languages = MangaLanguages.options(store.state.installations.flatMap { $0.activeSources.map(\.language) })
        let current = PhoneSourceOrder(rawValue: order) ?? .alphabetical
        return Menu {
            Picker("Order", selection: $order) { ForEach(PhoneSourceOrder.offered, id: \.rawValue) { Text($0.label).tag($0.rawValue) } }
            if languages.count > 1 {
                Picker("Language", selection: $language) {
                    Text("All languages").tag("")
                    ForEach(languages, id: \.self) { Text(MangaLanguages.name($0)).tag($0) }
                }.pickerStyle(.menu)
            }
        } label: {
            Text(language.isEmpty ? (current == .extensionPackage ? PhoneSourceOrder.alphabetical : current).label : MangaLanguages.name(language))
                .font(.body).foregroundStyle(Theme.accent).lineLimit(1).frame(minHeight: 44).contentShape(Rectangle())
        }.accessibilityLabel("Order and language").accessibilityIdentifier("manga-source-grouping")
    }

    private func row(_ entry: InstalledMangaExtension) -> some View {
        let isSelected = selected.contains(entry.id)
        return HStack(spacing: 10) {
            Button {
                if !selecting { searching = false; card = Card(id: entry.id) } else if isSelected { selected.remove(entry.id) } else { selected.insert(entry.id) }
            } label: {
                HStack(spacing: 13) {
                    if selecting { Image(systemName: isSelected ? "checkmark.circle.fill" : "circle").font(.title3).foregroundStyle(isSelected ? Theme.accent : Color.secondary) }
                    MangaExtensionIcon(entry: entry.descriptor, size: 44, cornerRadius: 11).opacity(entry.enabled ? 1 : 0.45)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(entry.descriptor.name).foregroundStyle(Color.primary).lineLimit(1)
                            if entry.references.contains(where: { reading.state.pinnedSources.contains($0.id) }) {
                                Image(systemName: "pin.fill").font(.caption2).foregroundStyle(.secondary).accessibilityLabel("Pinned")
                            }
                        }
                        SourceStateLine(entry: entry, batch: batch)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }.frame(minHeight: 48).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityAddTraits(isSelected ? .isSelected : []).accessibilityIdentifier("manga-installed-" + entry.id)
            if !selecting { need(entry) }
        }.accessibilityElement(children: .contain).contextMenu { if !selecting { held(entry) } }
            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                // Red by hand: as a destructive button it would take the row away before the question is answered.
                if !selecting { Button { removing = entry } label: { Label("Remove", systemImage: "trash") }.tint(.red).disabled(store.busy) }
            }
    }
    /// The one thing a source needs, or an arrow.
    @ViewBuilder private func need(_ entry: InstalledMangaExtension) -> some View {
        let records = entry.enabled ? entry.references.map { ($0, batch.records[$0.id]) } : []
        if store.installing == entry.id { ProgressView() }
        else if let blocked = records.first(where: { $0.1?.result == .verification })?.0 {
            Button { verifying = blocked } label: { SourcePill(title: L("Verify"), strong: true) }.buttonStyle(.plain).disabled(batch.running)
                .accessibilityLabel(L("Verify \(entry.descriptor.name)")).accessibilityIdentifier("my-sources-verify-" + entry.id)
        } else if let update = store.update(for: entry) {
            Button { Task { await store.install(update) } } label: { SourcePill(title: L("Update")) }.buttonStyle(.plain).disabled(store.busy || !update.supportsRuntime)
                .accessibilityLabel(L("Update \(entry.descriptor.name)")).accessibilityIdentifier("manga-update-" + entry.id)
        } else if records.contains(where: { $0.1?.result == .failed }) {
            Button { check(records.filter { $0.1?.result == .failed }.map(\.0)) } label: { SourcePill(title: L("Try again")) }.buttonStyle(.plain).disabled(batch.running)
                .accessibilityLabel(L("Check \(entry.descriptor.name) again")).accessibilityIdentifier("my-sources-again-" + entry.id)
        } else {
            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary).accessibilityHidden(true)
        }
    }
    @ViewBuilder private func held(_ entry: InstalledMangaExtension) -> some View {
        if entry.enabled, let source = entry.lately(reading.state).first {
            let pinned = reading.state.pinnedSources.contains(source.id)
            Button("Open", systemImage: "book") { navigator?.open(MangaSourceBrowseRoute(source: source)) }
            Button(pinned ? "Unpin" : "Pin to top", systemImage: pinned ? "pin.slash" : "pin") { Task { await reading.pin(source) } }
        }
        Button("Select", systemImage: "checkmark.circle") { selecting = true; selected = [entry.id] }
        Button("Remove", systemImage: "trash", role: .destructive) { removing = entry }.disabled(store.busy)
    }
}

extension InstalledMangaExtension {
    /// Its sources in the chosen languages.
    var references: [MangaSourceReference] { activeSources.map { MangaSourceReference(installation: self, source: $0) } }
    /// The same, the ones opened lately first.
    func lately(_ state: MangaReadingState) -> [MangaSourceReference] {
        let sources = references
        guard sources.count > 1 else { return sources }
        let places = Dictionary(state.recentSources.enumerated().map { ($0.element, $0.offset) }, uniquingKeysWith: { first, _ in first })
        return sources.filter { places[$0.id] != nil }.sorted { (places[$0.id] ?? 0) < (places[$1.id] ?? 0) } + sources.filter { places[$0.id] == nil }
    }
}

/// The button at the end of a source's row.
struct SourcePill: View {
    @Environment(\.isEnabled) private var enabled
    let title: String
    var strong = false
    var body: some View {
        Text(title).font(.subheadline.weight(.semibold)).lineLimit(1).foregroundStyle(strong ? Theme.onAccent : Theme.accent)
            .padding(.horizontal, 15).frame(minHeight: 38).background(strong ? Theme.accent : Color.primary.opacity(0.1), in: Capsule())
            .opacity(enabled ? 1 : 0.4).padding(.vertical, 3).contentShape(Rectangle()).fixedSize()
    }
}

/// Whether an extension works and in which languages; while it is checked, the step it is at.
struct SourceStateLine: View {
    let entry: InstalledMangaExtension
    @ObservedObject var batch: MangaSourceBatchCheck
    private static func word(_ health: SourceHealth, _ records: [MangaSourceCheckRecord?]) -> String {
        guard health == .failed, let failed = records.compactMap({ $0 }).first(where: { $0.result == .failed }) else { return health.word }
        return failed.trouble ?? health.word
    }
    var body: some View {
        let sources = entry.references
        if let current = batch.current, sources.contains(where: { $0.id == current }) { SourceCheckStep(batch: batch) }
        else {
            let records = sources.map { batch.records[$0.id] }
            let health = entry.enabled ? SourceHealth.of(records) : .off
            // Only where no check here says otherwise.
            let known = health == .unchecked && MangaCompatibilityData.status(entry.descriptor) == .knownIssue
            let word = known ? L("Known issue") : Self.word(health, records)
            HStack(spacing: 5) {
                Image(systemName: known ? "exclamationmark.triangle" : health.symbol).font(.caption.weight(.bold)).foregroundStyle(known ? .orange : health.color).accessibilityHidden(true)
                Text([word, MangaLanguages.summary(entry.activeSources.map(\.language)), entry.descriptor.adult ? "18+" : nil].compactMap { $0 }.joined(separator: " · "))
                    .font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
            }
        }
    }
}

/// The step a check is at. The digits stay put while they count.
struct SourceCheckStep: View {
    @ObservedObject var batch: MangaSourceBatchCheck
    var body: some View {
        HStack(spacing: 6) {
            ProgressView().controlSize(.mini)
            (Text((batch.step ?? .catalog).title + " · ") + Text(batch.stepBegan, style: .timer)).font(.subheadline).foregroundStyle(.secondary).monospacedDigit().lineLimit(1)
        }
    }
}

/// What the store is busy with, and its last word.
private struct MySourcesStatus: View {
    @EnvironmentObject private var store: MangaExtensionStore
    let stop: () -> Void
    var body: some View {
        if store.updatingAll {
            Section {
                HStack(spacing: 12) {
                    ProgressView()
                    Text(store.updateProgress).font(.subheadline).frame(maxWidth: .infinity, alignment: .leading)
                    Button("Stop", action: stop).buttonStyle(.borderless)
                }.accessibilityElement(children: .contain).accessibilityIdentifier("manga-update-progress")
            }.listRowBackground(Theme.surface)
        } else if let progress = store.bulkProgress {
            Section { HStack(spacing: 12) { ProgressView(); Text(progress).font(.subheadline) } }.listRowBackground(Theme.surface)
        }
        if store.notice != nil || store.error != nil { Section { MangaExtensionStatus().buttonStyle(.borderless) }.listRowBackground(Theme.surface) }
        if store.loading { Section { HStack(spacing: 12) { ProgressView(); Text("Loading extensions…") } }.listRowBackground(Theme.surface) }
    }
}

// MARK: One source

/// Everything a source offers, as buttons.
struct MySourceCard: View {
    @EnvironmentObject private var store: MangaExtensionStore
    @EnvironmentObject private var reading: MangaReadingStore
    @Environment(\.stackNavigator) private var navigator
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @Environment(\.dynamicTypeSize) private var textSize
    let id: String
    @ObservedObject var batch: MangaSourceBatchCheck
    /// Closes the card, then does this.
    let leave: (@escaping () -> Void) -> Void
    let check: ([MangaSourceReference]) -> Void
    let verify: (MangaSourceReference) -> Void
    @State private var removing = false
    @State private var choosingLanguages = false

    var body: some View {
        ScrollView {
            if let entry = store.installed(id) {
                VStack(alignment: .leading, spacing: 14) {
                    header(entry)
                    alert(entry)
                    if removing { question(entry) } else { actions(entry) }
                    if entry.enabled && entry.activeSources.count > 1 { list(entry) }
                    trouble(entry)
                }.padding(.horizontal, 20).padding(.top, 24).padding(.bottom, 28)
            }
        }
        .background(Theme.background.ignoresSafeArea()).tint(Theme.accent)
        .presentationDetents([.medium, .large]).presentationDragIndicator(.visible)
        .accessibilityIdentifier("my-source-card")
        .onChange(of: store.installed(id) == nil) { _, gone in if gone { dismiss() } }
        .sheet(isPresented: $choosingLanguages) {
            if let entry = store.installed(id) {
                AppNavigationStack {
                    MangaLanguageSelectionView(name: entry.descriptor.name, languages: entry.availableLanguages, initial: entry.languages, confirmTitle: L("Save")) { languages in
                        Task { await store.setLanguages(entry.id, languages) }
                    }
                }
            }
        }
    }
    private func header(_ entry: InstalledMangaExtension) -> some View {
        HStack(alignment: .top, spacing: 14) {
            MangaExtensionIcon(entry: entry.descriptor, size: 58, cornerRadius: 14).opacity(entry.enabled ? 1 : 0.45)
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.descriptor.name).font(.title2.weight(.bold)).lineLimit(2).accessibilityAddTraits(.isHeader)
                SourceStateLine(entry: entry, batch: batch)
                Text(facts(entry)).font(.subheadline).foregroundStyle(.secondary)
            }.frame(maxWidth: .infinity, alignment: .leading)
            Button { dismiss() } label: {
                Image(systemName: "xmark").font(.subheadline.weight(.bold)).foregroundStyle(.secondary).frame(width: 36, height: 36)
                    .background(Color.primary.opacity(0.08), in: Circle()).frame(width: 44, height: 44).contentShape(Rectangle())
            }.buttonStyle(SheetTap(.plain)).accessibilityLabel("Close").accessibilityIdentifier("my-source-close")
        }
    }
    private func facts(_ entry: InstalledMangaExtension) -> String {
        let last = entry.references.compactMap { batch.records[$0.id]?.checkedAt }.max()
        let version = L("Version \(entry.descriptor.versionName)")
        return last.map { L("\(version) · checked \($0.formatted(.relative(presentation: .named)))") } ?? version
    }

    // MARK: What it needs

    @ViewBuilder private func alert(_ entry: InstalledMangaExtension) -> some View {
        let records = entry.enabled ? entry.references.map { ($0, batch.records[$0.id]) } : []
        if let blocked = records.first(where: { $0.1?.result == .verification })?.0 {
            note(L("Its website wants a check from you first."), action: L("Verify"), id: "my-source-verify", disabled: batch.running) { verify(blocked) }
        }
        if let update = store.update(for: entry) {
            if store.installing == entry.id { HStack(spacing: 12) { ProgressView(); Text("Updating…").font(.subheadline) }.padding(.vertical, 8) }
            else {
                note(update.supportsRuntime ? L("Version \(update.versionName) is out.") : L("Version \(update.versionName) needs a newer AniNext."), action: L("Update"), id: "my-source-update",
                     disabled: store.busy || !update.supportsRuntime) { Task { await store.install(update) } }
            }
        }
        if let error = store.error { Text(error).font(.subheadline).foregroundStyle(.orange).textSelection(.enabled) }
    }
    private func note(_ text: String, action: String, id: String, disabled: Bool, perform: @escaping () -> Void) -> some View {
        HStack(spacing: 12) {
            Text(text).font(.subheadline).frame(maxWidth: .infinity, alignment: .leading)
            Button(action: perform) { SourcePill(title: action, strong: true) }.buttonStyle(SheetTap(.plain)).disabled(disabled).accessibilityIdentifier(id)
        }.padding(.horizontal, 14).padding(.vertical, 8).background(Theme.surface, in: shape)
    }
    /// What the last check said, for whoever wants to know more.
    @ViewBuilder private func trouble(_ entry: InstalledMangaExtension) -> some View {
        let failed = entry.enabled ? entry.references.compactMap { source in batch.records[source.id].flatMap { $0.result == .failed ? (source, $0) : nil } } : []
        if let (source, record) = failed.first {
            VStack(alignment: .leading, spacing: 6) {
                Text(record.reason ?? "").font(.subheadline.weight(.semibold))
                Text((record.origin ?? .unknown).explanation).font(.subheadline).foregroundStyle(.secondary)
                Text(record.detail).font(.footnote).foregroundStyle(.secondary).textSelection(.enabled)
                Button { leave { navigator?.open { MangaSourceCheckView(source: source) } } } label: {
                    Text("Check it step by step").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accent).frame(minHeight: 44).contentShape(Rectangle())
                }.buttonStyle(SheetTap(.plain)).accessibilityIdentifier("my-source-steps")
            }.frame(maxWidth: .infinity, alignment: .leading).padding(14).background(Theme.surface, in: shape)
        }
    }

    // MARK: What it can do

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 16, style: .continuous) }
    private func actions(_ entry: InstalledMangaExtension) -> some View {
        // Of several languages, the one opened last.
        let main = entry.enabled ? entry.lately(reading.state).first : nil
        let pinned = main.map { reading.state.pinnedSources.contains($0.id) } ?? false
        let website = entry.sources.lazy.compactMap { URL(string: $0.homeURL) }.first { $0.scheme == "https" }
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: textSize.isAccessibilitySize ? 2 : 4), spacing: 8) {
            tile(L("Open"), "book", id: main.map { "manga-source-" + $0.sourceID } ?? "my-source-open", disabled: main == nil) {
                if let main { leave { navigator?.open(MangaSourceBrowseRoute(source: main)) } }
            }
            tile(L("Check"), "waveform.path.ecg", id: "my-source-check", disabled: batch.running || !entry.enabled) { check(entry.references) }
            tile(L("Settings"), "gearshape", id: "my-source-settings") { leave { navigator?.open { MangaExtensionDetailView(store: store, descriptor: entry.descriptor) } } }
            tile(L("Languages"), "globe", id: "my-source-languages", disabled: store.busy || entry.availableLanguages.count < 2) { choosingLanguages = true }
            tile(L("Website"), "safari", id: "my-source-website", disabled: website == nil) { if let website { openURL(website) } }
            tile(pinned ? L("Unpin") : L("Pin"), pinned ? "pin.slash" : "pin", id: "my-source-pin", disabled: main == nil) { if let main { Task { await reading.pin(main) } } }
            tile(entry.enabled ? L("Turn off") : L("Turn on"), "power", id: "my-source-enabled", disabled: store.busy) { Task { await store.setEnabled(entry.id, !entry.enabled) } }
            tile(L("Remove"), "trash", id: "my-source-remove", color: .red, disabled: store.busy) { removing = true }
        }
    }
    private func tile(_ title: String, _ symbol: String, id: String, color: Color? = nil, disabled: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 7) {
                Image(systemName: symbol).font(.title3).foregroundStyle(color ?? Theme.accent).frame(height: 24)
                Text(title).font(.footnote.weight(.semibold)).foregroundStyle(color ?? .primary).lineLimit(1).minimumScaleFactor(0.8)
            }.padding(.horizontal, 2).frame(maxWidth: .infinity, minHeight: 72).background(Theme.surface, in: shape).opacity(disabled ? 0.4 : 1).contentShape(shape)
        }.buttonStyle(SheetTap(.plain)).disabled(disabled).accessibilityLabel(title).accessibilityIdentifier(id)
    }
    private func question(_ entry: InstalledMangaExtension) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(entry.activeSources.count == 1 ? "Remove \(entry.descriptor.name) from this device? Your reading history stays."
                 : "Remove \(entry.descriptor.name) and its \(entry.activeSources.count) sources from this device? Your reading history stays.").font(.subheadline)
            HStack(spacing: 10) {
                Button { removing = false } label: { choice(L("Keep it"), .primary, Color.primary.opacity(0.1)) }.accessibilityIdentifier("my-source-keep")
                Button { Task { await store.remove(entry.id) } } label: { choice(L("Remove"), .white, .red) }.disabled(store.busy).accessibilityIdentifier("my-source-remove-confirm")
            }.buttonStyle(SheetTap(.plain))
        }.padding(16).background(Color.red.opacity(0.13), in: shape)
    }
    private func choice(_ title: String, _ color: Color, _ fill: Color) -> some View {
        Text(title).font(.body.weight(.semibold)).foregroundStyle(color).frame(maxWidth: .infinity, minHeight: 46).background(fill, in: Capsule()).contentShape(Capsule())
    }
    /// An extension with several sources: each opens from here.
    private func list(_ entry: InstalledMangaExtension) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Its sources").font(.headline).accessibilityAddTraits(.isHeader)
            LazyVStack(spacing: 0) {
                ForEach(entry.lately(reading.state)) { source in
                    Button { leave { navigator?.open(MangaSourceBrowseRoute(source: source)) } } label: {
                        HStack(spacing: 10) {
                            Text(source.name).lineLimit(1)
                            Text(MangaInstalledSourcesView.languageLabel(source.language)).font(.subheadline).foregroundStyle(.secondary).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                            if reading.state.pinnedSources.contains(source.id) { Image(systemName: "pin.fill").font(.caption).foregroundStyle(.secondary).accessibilityLabel("Pinned") }
                            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary).accessibilityHidden(true)
                        }.padding(.horizontal, 14).frame(minHeight: 48).contentShape(Rectangle())
                    }.buttonStyle(SheetTap(.plain)).accessibilityIdentifier("my-source-list-" + source.sourceID)
                    Divider().padding(.leading, 14)
                }
            }.background(Theme.surface, in: shape).clipShape(shape)
        }
    }
}

// MARK: Health

private struct MySourcesHealth: View {
    let sources: [MangaSourceReference]
    let counts: MangaSourceBatchCheck.Counts
    @ObservedObject var batch: MangaSourceBatchCheck
    let check: ([MangaSourceReference]) -> Void
    let verify: (MangaSourceReference) -> Void
    let open: (MangaSourceReference) -> Void
    @EnvironmentObject private var store: MangaExtensionStore

    private var appName: String {
        Bundle.main.appAndBuild
    }
    private func having(_ result: MangaSourceCheckRecord.Result?) -> [MangaSourceReference] { sources.filter { batch.records[$0.id]?.result == result } }

    var body: some View {
        let needs = having(.verification) + having(.failed), works = having(.read), rest = having(nil)
        List {
            Section { summary(needs: needs.count) } footer: {
                Text("Reads one series from each source the way the reader does, then runs a search. One source at a time, about six requests each. It stops if you leave this page.")
            }.listRowBackground(Theme.surface)
            if !needs.isEmpty {
                Section { ForEach(needs) { row($0) } } header: {
                    HStack {
                        title(L("Needs you"))
                        if !batch.running && needs.count > 1 {
                            Button("Check these") { check(needs) }.font(.body.weight(.semibold)).foregroundStyle(Theme.accent).frame(minHeight: 32).accessibilityIdentifier("source-check-all-retry")
                        }
                    }.textCase(nil)
                }.listRowBackground(Theme.surface)
            }
            if !works.isEmpty { Section { ForEach(works) { row($0) } } header: { title(L("Working")) }.listRowBackground(Theme.surface) }
            if !rest.isEmpty { Section { ForEach(rest) { row($0) } } header: { title(L("Not checked yet")) }.listRowBackground(Theme.surface) }
            Section {
                if counts.unchecked < sources.count {
                    MangaCheckReportActions(name: "AniNext source check", identifier: "source-check-all") {
                        MangaSourceBatchCheck.report(sources, records: batch.records, app: appName)
                    }.buttonStyle(.borderless)
                }
                PageLink { MangaCatalogCheckView() } label: { Label("Check the whole catalog", systemImage: "globe") }.disabled(store.catalog == nil).accessibilityIdentifier("manga-check-catalog")
            } header: { title(L("More")) } footer: {
                if counts.unchecked < sources.count { Text("Results stay on this device. They hold source names, versions and errors, nothing from your library.") }
            }.listRowBackground(Theme.surface)
        }.listSectionSpacing(18).contentMargins(.top, 4, for: .scrollContent).accessibilityIdentifier("my-sources-health")
    }
    private func title(_ text: String) -> some View {
        Text(text).font(.title3.weight(.bold)).foregroundStyle(Color.primary).textCase(nil).frame(maxWidth: .infinity, alignment: .leading).accessibilityAddTraits(.isHeader)
    }

    private func summary(needs: Int) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text(headline).font(.title.weight(.bold)).accessibilityAddTraits(.isHeader)
                Text(needs == 0 ? (counts.unchecked == 0 ? L("Nothing needs you") : counts.unchecked == sources.count ? L("Run a check to see which ones work") : L("\(counts.unchecked) not checked yet"))
                     : needs == 1 ? L("1 needs you") : L("\(needs) need you")).font(.subheadline).foregroundStyle(.secondary)
            }
            if !sources.isEmpty { SourceHealthBar(states: sources.map { $0.id == batch.current ? nil : SourceHealth.of([batch.records[$0.id]]) }) }
            if batch.running { progress }
            else {
                Button { check(sources) } label: {
                    Label(sources.count == 1 ? "Check 1 source" : "Check all \(sources.count)", systemImage: "waveform.path.ecg").font(.body.weight(.bold)).foregroundStyle(Theme.onAccent)
                        .frame(maxWidth: .infinity, minHeight: 50).background(Theme.accent, in: Capsule()).contentShape(Capsule())
                }.buttonStyle(.plain).disabled(sources.isEmpty).accessibilityIdentifier("source-check-all-run")
            }
        }.padding(.vertical, 8)
    }
    private var headline: String {
        if sources.isEmpty { return L("No sources yet") }
        return counts.unchecked == sources.count ? L("Not checked yet") : L("\(counts.read) of \(sources.count) work")
    }
    private var progress: some View {
        let total = Double(max(batch.total, 1))
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Checking \(min(batch.checked + 1, batch.total)) of \(batch.total)").font(.body.weight(.semibold)).monospacedDigit()
                    // Between two sources there is a short pause.
                    if let current = batch.current {
                        let name = sources.first { $0.id == current }?.name ?? L("Source")
                        (Text(name + " · " + (batch.step ?? .catalog).title + " · ") + Text(batch.stepBegan, style: .timer))
                            .font(.subheadline).foregroundStyle(.secondary).monospacedDigit().lineLimit(1)
                    } else { Text("Next source…").font(.subheadline).foregroundStyle(.secondary) }
                }.frame(maxWidth: .infinity, alignment: .leading)
                Button { batch.stop() } label: { SourcePill(title: L("Stop")) }.buttonStyle(.plain).accessibilityIdentifier("source-check-all-stop")
            }
            ProgressView(value: min(batch.progress, total), total: total).tint(Theme.accent).accessibilityIdentifier("source-check-all-progress")
        }
    }

    private func row(_ source: MangaSourceReference) -> some View {
        let record = batch.records[source.id], current = batch.current == source.id
        return HStack(spacing: 10) {
            Button { open(source) } label: {
                HStack(spacing: 13) {
                    PhoneSourceIcon(source: source, size: 44, cornerRadius: 11)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(source.name).foregroundStyle(Color.primary).lineLimit(1)
                        if current { SourceCheckStep(batch: batch) } else { line(source, record) }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }.frame(minHeight: 48).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityElement(children: .combine).accessibilityAddTraits(.isButton)
                .accessibilityValue(current ? L("Checking") : value(record)).accessibilityIdentifier("source-check-all-" + source.sourceID)
            if !current {
                switch record?.result {
                case .verification:
                    Button { verify(source) } label: { SourcePill(title: L("Verify"), strong: true) }.buttonStyle(.plain).disabled(batch.running)
                        .accessibilityLabel(L("Verify \(source.name)")).accessibilityIdentifier("source-check-verify-" + source.sourceID)
                case .failed:
                    Button { check([source]) } label: { SourcePill(title: L("Try again")) }.buttonStyle(.plain).disabled(batch.running)
                        .accessibilityLabel(L("Check \(source.name) again")).accessibilityIdentifier("source-check-again-" + source.sourceID)
                case .read, nil: Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary).accessibilityHidden(true)
                }
            }
        }.accessibilityElement(children: .contain)
    }
    private func line(_ source: MangaSourceReference, _ record: MangaSourceCheckRecord?) -> some View {
        let health = SourceHealth.of([record])
        let when = record.map { L("checked \($0.checkedAt.formatted(.relative(presentation: .named)))") }
        return HStack(alignment: .firstTextBaseline, spacing: 5) {
            Image(systemName: health.symbol).font(.caption.weight(.bold)).foregroundStyle(health.color).accessibilityHidden(true)
            Text(record?.reason ?? [MangaInstalledSourcesView.languageLabel(source.language), when].compactMap { $0 }.joined(separator: " · "))
                .font(.subheadline).foregroundStyle(.secondary).lineLimit(record?.reason == nil ? 1 : 3)
        }
    }
    private func value(_ record: MangaSourceCheckRecord?) -> String {
        switch record?.result {
        case .read: return L("Read")
        case .failed: return L("Failed")
        case .verification: return L("Needs verification")
        case nil: return L("Not checked")
        }
    }
}

/// One piece per source; with many of them, one per state as wide as its share.
struct SourceHealthBar: View {
    /// Nil is the one being checked.
    let states: [SourceHealth?]
    private struct Piece { let color: Color; let count: Int }
    private var pieces: [Piece] {
        if states.count <= 24 { return states.map { Piece(color: $0.map(Self.color) ?? Theme.accent, count: 1) } }
        let order: [SourceHealth?] = [.works, nil, .verify, .failed, .unchecked]
        return order.compactMap { state in
            let count = states.filter { $0 == state }.count
            return count == 0 ? nil : Piece(color: state.map(Self.color) ?? Theme.accent, count: count)
        }
    }
    private static func color(_ state: SourceHealth) -> Color { state == .unchecked ? Color.primary.opacity(0.2) : state.color }
    var body: some View {
        let pieces = pieces, total = CGFloat(max(1, states.count)), gap: CGFloat = 3
        GeometryReader { area in
            HStack(spacing: gap) {
                ForEach(pieces.indices, id: \.self) { index in
                    Capsule().fill(pieces[index].color)
                        .frame(width: max(3, (area.size.width - gap * CGFloat(pieces.count - 1)) * CGFloat(pieces[index].count) / total))
                }
            }
        }.frame(height: 8).clipped().accessibilityHidden(true)
    }
}

// MARK: Add

/// Everything the repository offers, one tap to add.
private struct MySourcesAdd: View {
    /// Ends an update of everything that was started on Installed.
    let stop: () -> Void
    @EnvironmentObject private var store: MangaExtensionStore
    @EnvironmentObject private var preferences: AppStore
    @Environment(\.stackNavigator) private var navigator
    @AppStorage("manga.extensions.testedOnly") private var testedOnly = false
    @State private var language = MangaLanguages.base(Locale.preferredLanguages.first ?? "en")
    @State private var query = ""
    @State private var choosingLanguages: MangaExtensionDescriptor?
    /// Only this list's extensions are offered; empty is every list.
    @State private var list = ""
    @State private var managingLists = false
    /// Added while this page is open. They stay in place with a check mark.
    @State private var added: Set<String> = []
    @FocusState private var searching: Bool
    private var mature: Bool { preferences.mangaBakaContent.allowsMatureSources }
    /// AniNext has only tested Keiyoushi's.
    private var othersList: Bool { list != MangaRepository.keiyoushi.id && store.repositories.contains { $0.id == list } }
    private var listName: String {
        let lists = store.repositories
        return (lists.first { $0.id == list } ?? (lists.count == 1 ? lists.first : nil)).map { store.name($0) } ?? L("All lists")
    }
    private func available(_ language: String) -> [MangaExtensionDescriptor] {
        (store.offered(list)?.extensions ?? []).filter { entry in
            guard store.installed(entry.id) == nil || added.contains(entry.id), entry.matches(query: query, language: language, includeAdult: mature) else { return false }
            guard testedOnly, !othersList else { return true }
            let status = MangaCompatibilityData.status(entry)
            return status == .tested || status == .testedEarlier
        }
    }

    var body: some View {
        let languages = MangaLanguages.options((store.offered(list)?.extensions ?? []).flatMap(\.languages))
        // The phone's own language to begin with, where the repository has it.
        let chosen = languages.contains(language) ? language : ""
        let entries = available(chosen)
        List {
            if store.state.hasLists { finding(languages, chosen: chosen) } else { repository }
            MySourcesStatus(stop: stop)
            if store.catalog != nil {
                Section { ForEach(entries) { row($0) } } footer: {
                    if !entries.isEmpty && !othersList { Text("Tested means AniNext read a chapter with that version. Websites can still change.") }
                }.listRowBackground(Theme.surface)
                if entries.isEmpty {
                    ContentUnavailableView("No sources match", systemImage: "magnifyingglass", description: Text(noMatch))
                        .listRowBackground(Color.clear).listRowSeparator(.hidden)
                }
            } else if store.refreshing && !store.loading {
                HStack(spacing: 12) { ProgressView(); Text("Loading extensions…") }.listRowBackground(Theme.surface)
            }
            Section {
                PageLink { MangaBakaContentSettingsView().toolbar(.visible, for: .navigationBar) } label: { LabeledContent("Content ratings", value: preferences.mangaBakaContent.summary) }
            }.listRowBackground(Theme.surface)
        }
        .listSectionSpacing(14).contentMargins(.top, 4, for: .scrollContent).accessibilityIdentifier("my-sources-add")
        .refreshable { if store.state.hasLists { await store.refresh() } }
        .sheet(isPresented: $managingLists) { AppNavigationStack { MangaListsPage(list: $list) } }
        .sheet(item: $choosingLanguages) { entry in
            AppNavigationStack {
                MangaLanguageSelectionView(name: entry.name, languages: entry.selectableLanguages, initial: MangaLanguageSelectionView.suggested(for: entry.selectableLanguages),
                                           confirmTitle: L("Install")) { languages in
                    added.insert(entry.id)
                    Task { await store.install(entry, languages: languages) }
                }
            }
        }
    }
    private var noMatch: String {
        // A list can hold nothing else.
        if !mature, let all = store.offered(list)?.extensions, !all.isEmpty, all.allSatisfy(\.adult) { return L("This list only has sources for adults. Content ratings below decides whether they are shown.") }
        return testedOnly && !othersList ? L("Try another language, or turn off the switch above.") : L("Try another name or language.")
    }
    @ViewBuilder private func finding(_ languages: [String], chosen: String) -> some View {
        Section {
            VStack(alignment: .leading, spacing: 10) {
                CatalogSearchField(text: $query, prompt: L("Find a source by name"), identifier: "my-sources-add-search", clear: L("Clear the search"), searching: $searching)
                if languages.count > 1 { chips(languages, chosen: chosen) }
            }.padding(.vertical, Self.corner)
        }.listRowInsets(EdgeInsets()).listRowBackground(Color.clear).listRowSeparator(.hidden)
        // A row of its own: the list rounds the corners of the row above, which cut into the switch.
        Section {
            Button { managingLists = true } label: {
                HStack(spacing: 8) {
                    Text("Lists").foregroundStyle(Color.primary)
                    Spacer(minLength: 8)
                    Text(listName).foregroundStyle(Color.secondary).lineLimit(1)
                    Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary).accessibilityHidden(true)
                }.contentShape(Rectangle())
            }.accessibilityHint("Add, remove or choose a list").accessibilityIdentifier("my-sources-lists")
            if !othersList { Toggle("Only sources tested with AniNext", isOn: $testedOnly).accessibilityIdentifier("my-sources-tested") }
        }.listRowBackground(Theme.surface)
    }
    /// Room above and below what stands in a list without a row's background, so the list's rounded corners don't cut into it.
    static let corner: CGFloat = 6
    private func chips(_ languages: [String], chosen: String) -> some View {
        let own = MangaLanguages.base(Locale.preferredLanguages.first ?? "en")
        let codes = (languages.contains(own) ? [own] : []) + [""] + languages.filter { $0 != own }
        return ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(spacing: 8) {
                ForEach(codes, id: \.self) { code in
                    Button { language = code } label: { SpotlightChip(title: code.isEmpty ? L("All languages") : MangaLanguages.name(code), selected: chosen == code) }.buttonStyle(.plain)
                        .accessibilityAddTraits(chosen == code ? .isSelected : []).accessibilityIdentifier("my-sources-language-" + (code.isEmpty ? "any" : code))
                }
            }.frame(height: 44)
        }.contentMargins(.trailing, 28, for: .scrollContent)
            // The last one fades out: there are more to the side.
            .mask {
                HStack(spacing: 0) {
                    Rectangle()
                    LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing).frame(width: 28)
                }
            }.accessibilityIdentifier("my-sources-languages")
    }
    private var repository: some View {
        Section { MangaListsCard(list: $list).padding(14) } header: {
            Text("Where they come from").font(.title3.weight(.bold)).foregroundStyle(Color.primary).textCase(nil).accessibilityAddTraits(.isHeader)
        }.listRowInsets(EdgeInsets()).listRowBackground(Theme.surface)
    }
    private func row(_ entry: MangaExtensionDescriptor) -> some View {
        HStack(spacing: 10) {
            Button { navigator?.open { MangaExtensionDetailView(store: store, descriptor: entry) } } label: {
                HStack(spacing: 13) {
                    MangaExtensionIcon(entry: entry, size: 44, cornerRadius: 11)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(entry.name).foregroundStyle(Color.primary).lineLimit(1)
                        Text(detail(entry)).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }.frame(minHeight: 48).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityHint("Shows its sources")
            if store.installing == entry.id { ProgressView().frame(minWidth: 44) }
            else if store.installed(entry.id) != nil {
                Label("Added", systemImage: "checkmark").font(.subheadline.weight(.semibold)).foregroundStyle(.green).fixedSize()
            } else {
                Button { add(entry) } label: { SourcePill(title: L("Add")) }.buttonStyle(.plain)
                    .disabled(store.busy || !entry.supportsRuntime).accessibilityLabel("Add \(entry.name)").accessibilityIdentifier("manga-install-" + entry.id)
            }
        }.accessibilityElement(children: .contain)
    }
    private func detail(_ entry: MangaExtensionDescriptor) -> String {
        [MangaLanguages.summary(entry.languages), entry.supportsRuntime ? MangaCompatibilityData.status(entry)?.label.lowercased() : L("needs a newer AniNext"), entry.adult ? "18+" : nil, store.otherList(entry)]
            .compactMap { $0 }.joined(separator: " · ")
    }
    /// A source with several languages asks which to keep first.
    private func add(_ entry: MangaExtensionDescriptor) {
        if entry.selectableLanguages.count > 1 { choosingLanguages = entry }
        else { added.insert(entry.id); Task { await store.install(entry) } }
    }
}
