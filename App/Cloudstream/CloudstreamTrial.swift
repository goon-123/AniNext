import SwiftUI
import AnimeCore

/// The trial of Cloudstream's engine: what is installed, and how long each step took on this device.
@MainActor final class CloudstreamTrial: ObservableObject {
    static let shared = CloudstreamTrial()
    struct Step: Identifiable {
        let id = UUID()
        let name: String
        let seconds: Double
        /// What came of it, in a few words for the report.
        let outcome: String
        let failed: Bool
        /// The app's memory afterwards, in megabytes.
        let memory: Int
    }
    @Published private(set) var steps: [Step] = []
    @Published private(set) var running: String?
    @Published private(set) var engine: CloudstreamEngineState?
    @Published private(set) var plugins: [CloudstreamPlugin] = []
    @Published private(set) var installed: Set<String> = []
    @Published private(set) var providers: [String: [CloudstreamProvider]] = [:]
    @Published var error: String?
    /// The step during which the app ended last time, if it did.
    @Published private(set) var endedDuring: String?
    private let before = CloudstreamEngine.appMemory
    private static let mark = "cloudstream.trial.step"

    private init() {
        endedDuring = UserDefaults.standard.string(forKey: Self.mark)
        UserDefaults.standard.removeObject(forKey: Self.mark)
    }

    /// Runs one step with the clock on. Its name goes to the disk first: iOS gives no warning before it ends an app.
    @discardableResult func measure<Value>(_ name: String, outcome: (Value) -> String = { _ in "" }, _ work: () async throws -> Value) async throws -> Value {
        running = name; error = nil
        UserDefaults.standard.set(name, forKey: Self.mark)
        defer { running = nil; UserDefaults.standard.removeObject(forKey: Self.mark) }
        let clock = ContinuousClock(), start = clock.now
        func note(_ text: String, failed: Bool) {
            let time = start.duration(to: clock.now).components
            steps.append(Step(name: name, seconds: Double(time.seconds) + Double(time.attoseconds) / 1e18, outcome: text, failed: failed, memory: CloudstreamEngine.appMemory))
        }
        do { let value = try await work(); note(outcome(value), failed: false); return value }
        catch is CancellationError { throw CancellationError() }
        catch { note(error.localizedDescription, failed: true); throw error }
    }
    func start() async {
        guard engine == nil, running == nil else { return }
        do {
            engine = try await measure("Start the engine", outcome: { [$0.engine, $0.vm].compactMap { $0 }.joined(separator: ", ") }) {
                try await CloudstreamEngine.shared.ask("hello", as: CloudstreamEngineState.self)
            }
        } catch is CancellationError {} catch { self.error = error.localizedDescription }
    }
    func loadList() async {
        guard plugins.isEmpty else { return }
        do {
            let list = try JSONDecoder().decode(CloudstreamRepository.self, from: try await CloudstreamEngine.download(CloudstreamRepository.official, limit: 2_000_000))
            var found: [CloudstreamPlugin] = []
            for address in list.pluginLists { found += try CloudstreamPlugin.list(try await CloudstreamEngine.download(address, limit: 10_000_000)) }
            plugins = found.sorted { ($0.internalName.hasPrefix("InternetArchive") ? 0 : 1, $0.name) < ($1.internalName.hasPrefix("InternetArchive") ? 0 : 1, $1.name) }
            installed = Set(plugins.filter { FileManager.default.fileExists(atPath: CloudstreamEngine.shared.file($0).path) }.map(\.id))
        } catch is CancellationError {} catch { self.error = error.localizedDescription }
    }
    /// Installs an extension if it isn't yet, and has the engine load it.
    func open(_ plugin: CloudstreamPlugin) async -> Bool {
        guard running == nil else { return false }
        do {
            if !installed.contains(plugin.id) {
                try await measure("Install \(plugin.name)") { try await CloudstreamEngine.shared.install(plugin) }
                installed.insert(plugin.id)
            }
            if engine == nil { await start() }
            guard engine != nil else { return false }
            if providers[plugin.id] == nil {
                let loaded = try await measure("Load \(plugin.name)", outcome: { "\($0.providers.count) sources" }) {
                    try await CloudstreamEngine.shared.ask("loadPlugin", ["path": CloudstreamEngine.shared.file(plugin).path, "url": plugin.url.absoluteString], as: CloudstreamLoaded.self)
                }
                guard !loaded.providers.isEmpty else { error = L("This extension has no videos to browse."); return false }
                providers[plugin.id] = loaded.providers
            }
            return true
        } catch is CancellationError { return false } catch { self.error = error.localizedDescription; return false }
    }
    func remove(_ plugin: CloudstreamPlugin) async {
        await CloudstreamEngine.shared.remove(plugin)
        installed.remove(plugin.id); providers[plugin.id] = nil
    }
    func removeEverything() {
        CloudstreamEngine.shared.removeEverything()
        installed = []; providers = [:]; steps = []; endedDuring = nil; error = nil
    }

    /// In English, to send to whoever works on AniNext. No titles and no search words.
    var report: String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
        var system = utsname(); uname(&system)
        let model = withUnsafeBytes(of: &system.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        var lines = ["AniNext Cloudstream trial", "AniNext \(version) (\(build)), \(model), iOS \(UIDevice.current.systemVersion)",
                     "Device memory \(ProcessInfo.processInfo.physicalMemory / 1_048_576) MB, app before the engine \(before) MB"]
        if let engine { lines.append("Engine memory: \(engine.usedMemoryMb ?? 0) of at most \(engine.maxMemoryMb ?? 0) MB at the start") }
        if let endedDuring { lines.append("Last time the app ended during: \(endedDuring)") }
        lines += steps.map { step in
            String(format: "%@ %.2f s, app %d MB", step.name, step.seconds, step.memory) + (step.failed ? ", FAILED" : "") + (step.outcome.isEmpty ? "" : ": " + step.outcome)
        }
        let checks = CloudstreamEngine.shared.websiteChecks
        if !checks.isEmpty { lines.append("Wanted a browser: " + checks.joined(separator: ", ")) }
        return lines.joined(separator: "\n")
    }
}

/// Settings' page for the trial.
struct CloudstreamTrialView: View {
    @StateObject private var trial = CloudstreamTrial.shared
    @State private var removing = false
    @Environment(\.stackNavigator) private var navigator

    var body: some View {
        Form {
            Section {
                if let step = trial.endedDuring {
                    Label("AniNext closed last time during this step: \(step). Share the report below.", systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                }
                if !CloudstreamEngine.isBundled {
                    Label("This copy of AniNext has no Cloudstream engine in it.", systemImage: "xmark.circle").foregroundStyle(Color.secondary)
                } else if let engine = trial.engine {
                    LabeledContent { Text(verbatim: engine.engine ?? "") } label: { Label("Engine is running", systemImage: "checkmark.circle.fill").foregroundStyle(.green) }
                } else {
                    Button { Task { await trial.start() } } label: { busy(L("Start the engine"), symbol: "play.circle", step: "Start the engine") }
                        .disabled(trial.running != nil).accessibilityIdentifier("cloudstream-start")
                }
                if let error = trial.error { Text(error).font(.subheadline).foregroundStyle(.orange).accessibilityIdentifier("cloudstream-error") }
            } footer: {
                Text("A first trial of Cloudstream extensions. It shows how fast they run on your device and how much memory they need. Please try one and share the report.")
            }
            Section {
                if trial.plugins.isEmpty && trial.error == nil { HStack(spacing: 12) { ProgressView(); Text("Loading extensions…") } }
                ForEach(trial.plugins) { row($0) }
            } header: { Text("Extensions for the trial") } footer: {
                Text("From Cloudstream’s own list. Internet Archive is the one to start with. Your own lists come in a later step.")
            }
            if !trial.steps.isEmpty {
                Section {
                    ForEach(trial.steps) { step in
                        LabeledContent {
                            VStack(alignment: .trailing) {
                                Text(verbatim: step.seconds.formatted(.number.precision(.fractionLength(1))) + " s").monospacedDigit().foregroundStyle(step.failed ? .orange : .primary)
                                Text(verbatim: "\(step.memory) MB").font(.caption).monospacedDigit()
                            }
                        } label: {
                            Text(verbatim: step.name)
                            if !step.outcome.isEmpty { Text(verbatim: step.outcome).lineLimit(3) }
                        }
                    }
                    ShareLink(item: trial.report) { Label("Share the report", systemImage: "square.and.arrow.up") }.accessibilityIdentifier("cloudstream-report")
                } header: { Text("Measured on this device") } footer: { Text("The report has times and memory, no titles and nothing you searched for.") }
            }
            Section {
                Button("Remove everything of the trial", role: .destructive) { removing = true }.accessibilityIdentifier("cloudstream-remove-all")
            } footer: { Text("The engine’s memory is free again once you close AniNext completely.") }
        }
        .navigationTitle(SettingsPage.cloudstream.title).navigationBarTitleDisplayMode(.inline)
        .task { await trial.loadList() }
        .confirmationDialog("Remove everything of the trial?", isPresented: $removing, titleVisibility: .visible) {
            Button("Remove", role: .destructive) { trial.removeEverything() }
        }
    }
    @ViewBuilder private func row(_ plugin: CloudstreamPlugin) -> some View {
        Button {
            Task {
                guard await trial.open(plugin), let first = trial.providers[plugin.id]?.first else { return }
                navigator?.open { CloudstreamBrowseView(provider: first, plugin: CloudstreamEngine.shared.file(plugin).path) }
            }
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: plugin.name).foregroundStyle(Color.primary)
                    Text(trial.installed.contains(plugin.id) ? "Installed" : "Not installed").font(.footnote).foregroundStyle(Color.secondary)
                }
                Spacer()
                if let step = trial.running, step.hasSuffix(" " + plugin.name) { ProgressView() }
                else { Image(systemName: trial.installed.contains(plugin.id) ? "chevron.right" : "arrow.down.circle").foregroundStyle(Color.secondary).accessibilityHidden(true) }
            }.contentShape(Rectangle())
        }.disabled(trial.running != nil || !CloudstreamEngine.isBundled).accessibilityIdentifier("cloudstream-extension-" + plugin.internalName)
            .swipeActions { if trial.installed.contains(plugin.id) { Button("Remove", role: .destructive) { Task { await trial.remove(plugin) } } } }
    }
    private func busy(_ title: String, symbol: String, step: String) -> some View {
        HStack { Label(title, systemImage: symbol); Spacer(); if trial.running == step { ProgressView() } }
    }
}

/// One source: its rows, or what was searched for.
struct CloudstreamBrowseView: View {
    let provider: CloudstreamProvider
    let plugin: String
    init(provider: CloudstreamProvider, plugin: String) { self.provider = provider; self.plugin = plugin }
    @ObservedObject private var trial = CloudstreamTrial.shared
    @State private var sections: [CloudstreamSection] = []
    @State private var finished = false
    @State private var query = ""
    @State private var results: [CloudstreamItem]?
    @State private var searching: Task<Void, Never>?
    @State private var problem: String?

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 22) {
                if let problem { Text(problem).font(.subheadline).foregroundStyle(.orange).padding(.horizontal) }
                if let results {
                    if results.isEmpty { ContentUnavailableView.search(text: query) }
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: 12, alignment: .top)], spacing: 18) { ForEach(results) { tile($0) } }.padding(.horizontal)
                } else {
                    ForEach(sections.indices, id: \.self) { index in
                        VStack(alignment: .leading, spacing: 10) {
                            Text(verbatim: sections[index].name).font(.title3.weight(.bold)).padding(.horizontal)
                            if let error = sections[index].error { Text(verbatim: error).font(.footnote).foregroundStyle(.orange).padding(.horizontal) }
                            ScrollView(.horizontal, showsIndicators: false) {
                                LazyHStack(alignment: .top, spacing: 12) { ForEach(sections[index].items) { tile($0).frame(width: 118) } }.padding(.horizontal)
                            }
                        }
                    }
                }
                if let step = trial.running { HStack(spacing: 10) { ProgressView(); Text(verbatim: step).foregroundStyle(Color.secondary) }.frame(maxWidth: .infinity).accessibilityIdentifier("cloudstream-busy") }
            }.padding(.vertical)
        }
        .background(Theme.background).navigationTitle(provider.name).navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query, prompt: "Search")
        .onSubmit(of: .search) { search() }
        .onChange(of: query) { _, text in if text.isEmpty { searching?.cancel(); results = nil } }
        .task { await load() }
        .accessibilityIdentifier("cloudstream-browse")
    }
    private func tile(_ item: CloudstreamItem) -> some View {
        PageLink { CloudstreamTitleView(item: item, provider: provider, plugin: plugin) } label: {
            VStack(alignment: .leading, spacing: 6) {
                ArtworkImage(url: item.poster, pointSize: 180) { $0.resizable().scaledToFill() } placeholder: { Theme.surface }
                    .frame(minWidth: 0, maxWidth: .infinity).aspectRatio(2 / 3, contentMode: .fit).clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                Text(verbatim: item.name).font(.footnote.weight(.medium)).lineLimit(2).multilineTextAlignment(.leading)
            }
        }.buttonStyle(.plain).accessibilityIdentifier("cloudstream-title")
    }
    private func load() async {
        guard !finished, sections.isEmpty else { return }
        guard provider.hasMainPage else { finished = true; return }
        // One row at a time, so that the first is there as early as possible.
        let names: [String?] = provider.sections.isEmpty ? [nil] : Array(provider.sections.prefix(4))
        for name in names {
            var values: [String: Any] = ["provider": provider.name, "plugin": plugin, "page": 1]
            if let name { values["section"] = name }
            do {
                let home = try await trial.measure("Row \(sections.count + 1)", outcome: { home in "\(home.sections.reduce(0) { $0 + $1.items.count }) titles" }) {
                    try await CloudstreamEngine.shared.ask("mainPage", values, as: CloudstreamHome.self)
                }
                sections += home.sections
            } catch is CancellationError { return } catch { problem = error.localizedDescription }
        }
        finished = true
    }
    private func search() {
        let words = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !words.isEmpty else { return }
        searching?.cancel(); problem = nil
        searching = Task {
            do {
                let page = try await trial.measure("Search", outcome: { "\($0.items.count) titles" }) {
                    try await CloudstreamEngine.shared.ask("search", ["provider": provider.name, "plugin": plugin, "query": words, "page": 1], as: CloudstreamPage.self)
                }
                results = page.items
            } catch is CancellationError {} catch { problem = error.localizedDescription }
        }
    }
}

/// A title, its episodes and the videos found for it.
struct CloudstreamTitleView: View {
    let item: CloudstreamItem
    let provider: CloudstreamProvider
    let plugin: String
    init(item: CloudstreamItem, provider: CloudstreamProvider, plugin: String) { self.item = item; self.provider = provider; self.plugin = plugin }
    @ObservedObject private var trial = CloudstreamTrial.shared
    @State private var title: CloudstreamTitle?
    @State private var links: [CloudstreamLink] = []
    @State private var linked: String?
    @State private var problem: String?
    @State private var playing: CloudstreamLink?

    var body: some View {
        List {
            Section {
                HStack(alignment: .top, spacing: 14) {
                    ArtworkImage(url: title?.poster ?? item.poster, pointSize: 180) { $0.resizable().scaledToFill() } placeholder: { Theme.surface }
                        .frame(width: 92, height: 138).clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    VStack(alignment: .leading, spacing: 6) {
                        Text(verbatim: title?.name ?? item.name).font(.headline)
                        Text(verbatim: about).font(.footnote).foregroundStyle(Color.secondary)
                        if let plot = title?.plot { Text(verbatim: plot).font(.footnote).foregroundStyle(Color.secondary).lineLimit(6) }
                    }
                }
                if let problem { Text(problem).font(.subheadline).foregroundStyle(.orange) }
                if let step = trial.running { HStack(spacing: 10) { ProgressView(); Text(verbatim: step).foregroundStyle(Color.secondary) } }
                if let film = title?.filmData {
                    Button { find(film) } label: { Label("Find videos", systemImage: "play.fill") }.disabled(trial.running != nil).accessibilityIdentifier("cloudstream-find")
                }
            }
            if !links.isEmpty {
                Section("Videos") {
                    ForEach(links) { link in
                        Button { playing = link } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(verbatim: link.name.isEmpty ? link.kind.rawValue : link.name).foregroundStyle(Color.primary).lineLimit(2)
                                    Text(verbatim: Self.describe(link)).font(.footnote).foregroundStyle(Color.secondary)
                                    if !link.opensInApplePlayer { Text("Needs the new player, which comes in the next step.").font(.footnote).foregroundStyle(Color.secondary) }
                                }
                                Spacer(); if link.opensInApplePlayer { Image(systemName: "play.circle.fill").font(.title2) }
                            }.contentShape(Rectangle())
                        }.disabled(!link.opensInApplePlayer).accessibilityIdentifier("cloudstream-link")
                    }
                }
            }
            if let episodes = title?.episodes, !episodes.isEmpty {
                Section("Episodes") {
                    ForEach(episodes.prefix(300)) { episode in
                        Button { find(episode.data) } label: {
                            HStack {
                                Text(verbatim: Self.name(episode)).foregroundStyle(Color.primary).lineLimit(2)
                                Spacer(); if linked == episode.data { Image(systemName: "checkmark").foregroundStyle(Color.secondary) }
                            }.contentShape(Rectangle())
                        }.disabled(trial.running != nil).accessibilityIdentifier("cloudstream-episode")
                    }
                }
            }
        }
        .navigationTitle(item.name).navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .fullScreenCover(item: $playing) { CloudstreamTrialPlayer(link: $0) }
    }
    private var about: String {
        let year = (title?.year ?? item.year).map { String($0) }
        return [item.kind, year].compactMap { $0 }.joined(separator: " · ")
    }
    private static func describe(_ link: CloudstreamLink) -> String {
        [link.height.map { String($0) + "p" }, link.kind.rawValue].compactMap { $0 }.joined(separator: " · ")
    }
    private static func name(_ episode: CloudstreamEpisode) -> String {
        [episode.season.map { "S" + String($0) }, episode.number.map { "E" + String($0) }, episode.name].compactMap { $0 }.joined(separator: " ")
    }
    /// Which kinds of files were found, without their addresses.
    private static func summary(_ found: CloudstreamLinks) -> String {
        var words: [String] = found.error.map { [$0] } ?? []
        for link in found.links.prefix(12) {
            words.append(describe(link) + " " + (URL(string: link.url)?.pathExtension ?? ""))
        }
        return words.joined(separator: ", ")
    }
    private func load() async {
        guard title == nil else { return }
        do {
            title = try await trial.measure("Open a title", outcome: { "\($0.episodes.count) episodes" }) {
                try await CloudstreamEngine.shared.ask("load", ["provider": provider.name, "plugin": plugin, "url": item.url], as: CloudstreamTitle.self)
            }
        } catch is CancellationError {} catch { problem = error.localizedDescription }
    }
    private func find(_ data: String) {
        links = []; linked = nil; problem = nil
        Task {
            do {
                let found = try await trial.measure("Find videos", outcome: Self.summary) {
                    try await CloudstreamEngine.shared.ask("loadLinks", ["provider": provider.name, "plugin": plugin, "data": data, "timeoutMs": 60_000], as: CloudstreamLinks.self)
                }
                links = found.links; linked = data
                if found.links.isEmpty { problem = found.error ?? L("No videos were found.") }
            } catch is CancellationError {} catch { problem = error.localizedDescription }
        }
    }
}
