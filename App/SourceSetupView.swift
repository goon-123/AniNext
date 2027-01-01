import SwiftUI
import UIKit
import UniformTypeIdentifiers
import AnimeCore

/// A large answer to one question, with a check once it is picked.
struct SetupChoice: View {
    let title: String
    let detail: String
    let symbol: String
    let on: Bool
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Image(systemName: symbol).font(.title2).foregroundStyle(Theme.accent).frame(width: 34).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.headline)
                    Text(detail).font(.subheadline).foregroundStyle(.secondary)
                }.fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: on ? "checkmark.circle.fill" : "circle").font(.title2)
                    .foregroundStyle(on ? Theme.accent : Color.secondary.opacity(0.6)).accessibilityHidden(true)
            }.multilineTextAlignment(.leading).padding(16).frame(minHeight: 76)
                .background(Theme.surface, in: RoundedRectangle(cornerRadius: 20))
                .overlay { RoundedRectangle(cornerRadius: 20).stroke(on ? Theme.accent : Theme.border, lineWidth: on ? 2 : 1) }
                .contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// A line that says whether something is done, on the pages and in the summary.
private struct SetupLine: View {
    let title: String
    let detail: String
    let done: Bool
    var opens = false
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: done ? "checkmark.circle.fill" : "circle.dashed").font(.title3).foregroundStyle(done ? Theme.accent : Color.secondary)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.body.weight(.medium)).foregroundStyle(Color.primary)
                Text(detail).font(.subheadline).foregroundStyle(.secondary)
            }.fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
            if opens { Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary) }
        }.multilineTextAlignment(.leading).frame(minHeight: 44).contentShape(Rectangle()).accessibilityElement(children: .combine)
    }
}

extension SourceSetupStatus {
    @MainActor init(playback: PlaybackStore, seanime: SeanimeStore, manga: MangaExtensionStore, allowAdult: Bool) {
        self.init(streamAddons: playback.enabledAddons.filter { $0.addon.supportsAnime }.count,
                  torrentProviders: SeanimeProviderAvailability(seanime.installations, allowAdult: allowAdult).searchable.count,
                  torBoxConnected: seanime.hasTorBoxKey,
                  mangaSources: manga.state.installations.filter { $0.enabled }.reduce(0) { $0 + $1.activeSources.count })
    }
}

// MARK: Accounts

struct SetupAccountsStep: View {
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var mangaBaka: MangaBakaStore
    let interests: SetupInterests
    @State private var enteringKey = false
    var body: some View {
        VStack(spacing: 14) {
            if interests.anime { aniList }
            if interests.reading { reading }
        }
    }
    private var aniList: some View {
        VStack(alignment: .leading, spacing: 14) {
            heading("AniList", L("Anime: your list, ratings and episodes."), connected: store.isSignedIn, name: store.viewer?.name)
            if !store.isSignedIn {
                if AppConfiguration.clientID != nil {
                    Button { Task { await store.connect() } } label: {
                        HStack(spacing: 8) { if store.connecting { ProgressView() }; Text(store.connecting ? "Opening AniList…" : "Connect AniList") }.frame(maxWidth: .infinity, minHeight: 30)
                    }.buttonStyle(.bordered).buttonBorderShape(.capsule).disabled(store.connecting).accessibilityIdentifier("setup-anilist-connect")
                } else {
                    NavigationLink("AniList connection settings") { AniListSettingsView() }.accessibilityIdentifier("setup-anilist-connect")
                }
                if let error = store.accountError { Text(error).font(.footnote).foregroundStyle(.orange) }
            }
        }.companionPanel()
    }
    private var reading: some View {
        VStack(alignment: .leading, spacing: 14) {
            heading("MangaBaka", L("Manga and novels: your list and chapters read."), connected: mangaBaka.connected, name: mangaBaka.profile?.name)
            if !mangaBaka.connected {
                if enteringKey { MangaBakaKeyEntry() } else {
                    Button { enteringKey = true } label: { Text("Paste your MangaBaka key").frame(maxWidth: .infinity, minHeight: 30) }
                        .buttonStyle(.bordered).buttonBorderShape(.capsule).accessibilityIdentifier("setup-mangabaka-connect")
                }
            }
        }.companionPanel()
    }
    private func heading(_ title: String, _ detail: String, connected: Bool, name: String?) -> some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.headline)
                Text(connected ? (name.map { L("Connected as \($0)") } ?? L("Connected")) : detail).font(.subheadline).foregroundStyle(.secondary).privacySensitive()
            }.fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
            if connected { Image(systemName: "checkmark.circle.fill").font(.title2).foregroundStyle(Theme.accent).accessibilityHidden(true) }
        }.accessibilityElement(children: .combine)
    }
}

// MARK: Downloads tab and adult content

/// The Downloads tab is hidden at first, so this is where someone learns there is one.
struct SetupDownloadsTab: View {
    @AppStorage(AppTabPreferences.storageKey) private var saved = AppTabPreferences().saved
    var body: some View {
        Toggle(isOn: Binding(get: { AppTabPreferences(saved: saved).visible.contains(.downloads) }, set: { shown in
            var tabs = AppTabPreferences(saved: saved); tabs.setVisible(.downloads, shown); saved = tabs.saved
        })) {
            HStack(spacing: 14) {
                Image(systemName: "arrow.down.circle").font(.title2).foregroundStyle(Theme.accent).frame(width: 34).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Downloads tab").font(.headline)
                    Text("Keep episodes on this \(SetupDevice.name) to watch offline. The tab is hidden unless you turn it on.").font(.subheadline).foregroundStyle(.secondary)
                }.fixedSize(horizontal: false, vertical: true)
            }
        }.accessibilityIdentifier("setup-downloads-tab").padding(16).background(Theme.surface, in: RoundedRectangle(cornerRadius: 20))
    }
}

struct SetupAdultStep: View {
    @EnvironmentObject private var store: AppStore
    private var shown: Bool { store.includeAdult || store.mangaBakaContent.allowsMatureSources }
    var body: some View {
        VStack(spacing: 12) {
            SetupChoice(title: L("Keep it hidden"), detail: L("No 18+ titles, sources or news."), symbol: "eye.slash", on: !shown) { store.setAdultContentEnabled(false) }
                .accessibilityIdentifier("setup-adult-hide")
            SetupChoice(title: L("Show it"), detail: L("18+ titles in search and Explore, 18+ sources, and news from a publisher for adults."), symbol: "eye", on: shown) { store.setAdultContentEnabled(true) }
                .accessibilityIdentifier("setup-adult-show")
        }
    }
}

// MARK: Videos

struct SetupVideoStep: View {
    @EnvironmentObject private var playback: PlaybackStore
    @EnvironmentObject private var seanime: SeanimeStore
    @EnvironmentObject private var manga: MangaExtensionStore
    @EnvironmentObject private var app: AppStore
    @AppStorage(SetupPlaybackRoute.storageKey) private var routeValue = SetupPlaybackRoute.stremio.rawValue
    private var route: SetupPlaybackRoute { SetupPlaybackRoute(rawValue: routeValue) ?? .stremio }
    private var status: SourceSetupStatus { SourceSetupStatus(playback: playback, seanime: seanime, manga: manga, allowAdult: app.includeAdult) }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SetupChoice(title: L("AIOStreams"), detail: L("Easiest to start with. One add-on is enough."), symbol: "puzzlepiece.extension", on: route == .stremio) { routeValue = SetupPlaybackRoute.stremio.rawValue }
                .accessibilityIdentifier("setup-route-stremio")
            SetupChoice(title: L("Torrent extension and TorBox"), detail: L("If you already have a TorBox account."), symbol: "shippingbox", on: route == .seanime) { routeValue = SetupPlaybackRoute.seanime.rawValue }
                .accessibilityIdentifier("setup-route-seanime")
            VStack(spacing: 6) {
                if route == .stremio {
                    NavigationLink { PlaybackSettingsView() } label: {
                        SetupLine(title: L("Add AIOStreams"), detail: status.stremioConfigured ? L("On") : L("Set it up on its page, then add it here."), done: status.stremioConfigured, opens: true)
                    }.accessibilityIdentifier("setup-aiostreams")
                } else {
                    NavigationLink { SeanimeSettingsView() } label: {
                        SetupLine(title: L("Add a torrent extension"), detail: status.torrentProviders > 0 ? L("\(status.torrentProviders) on") : L("It finds the episodes."), done: status.torrentProviders > 0, opens: true)
                    }.accessibilityIdentifier("setup-seanime")
                    Divider()
                    NavigationLink { TorBoxSettingsView() } label: {
                        SetupLine(title: L("Connect TorBox"), detail: status.torBoxConnected ? L("Connected") : L("It plays them. Needs your TorBox key."), done: status.torBoxConnected, opens: true)
                    }.accessibilityIdentifier("setup-torbox")
                }
            }.buttonStyle(.plain).companionPanel()
            SetupPlayerPicker().padding(.top, 10)
        }
    }
}

/// The app that plays the videos, and whether it's on this device.
private struct SetupPlayerPicker: View {
    @EnvironmentObject private var playback: PlaybackStore
    @Environment(\.scenePhase) private var phase
    @State private var installed: Bool?
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Open videos in").font(.headline)
            Picker("Open videos in", selection: $playback.player) {
                ForEach([ExternalVideoPlayer.vidHub, .infuse, .outplayer]) { Text($0.label).tag($0) }
            }.pickerStyle(.segmented).accessibilityIdentifier("setup-player")
            if let installed {
                if installed {
                    Label("\(playback.player.label) is on this \(SetupDevice.name).", systemImage: "checkmark.circle").font(.subheadline).foregroundStyle(.secondary)
                        .accessibilityIdentifier("setup-player-status")
                } else {
                    HStack {
                        Text("\(playback.player.label) isn’t on this \(SetupDevice.name) yet.").font(.subheadline).foregroundStyle(.secondary).accessibilityIdentifier("setup-player-status")
                        Spacer(minLength: 8)
                        Link("Get it", destination: store).font(.subheadline.weight(.semibold))
                    }
                }
            }
        }.onAppear(perform: check).onChange(of: playback.player) { _, _ in check() }
            .onChange(of: phase) { _, phase in if phase == .active { check() } }
    }
    private func check() {
        let scheme = playback.player == .vidHub ? "open-vidhub" : playback.player.rawValue
        installed = URL(string: scheme + "://").map(UIApplication.shared.canOpenURL)
    }
    private var store: URL {
        if playback.player == .outplayer { return playback.player.helpURL }
        return URL(string: "itms-apps://search.itunes.apple.com/WebObjects/MZSearch.woa/wa/search?media=software&term=" + playback.player.label) ?? playback.player.helpURL
    }
}

// MARK: Reading

struct SetupReadingStep: View {
    @EnvironmentObject private var manga: MangaExtensionStore
    @State private var suggested: [MangaExtensionDescriptor] = []
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if suggested.isEmpty {
                if manga.loading || manga.refreshing {
                    HStack(spacing: 10) { ProgressView(); Text("Getting the list…").foregroundStyle(.secondary) }.frame(maxWidth: .infinity, minHeight: 90)
                } else {
                    VStack(spacing: 10) {
                        Text("The list couldn’t be loaded.").foregroundStyle(.secondary)
                        Button("Try again") { Task { await load() } }.buttonStyle(.bordered).buttonBorderShape(.capsule)
                    }.frame(maxWidth: .infinity, minHeight: 90)
                }
            } else {
                VStack(spacing: 10) {
                    ForEach(suggested) { entry in
                        row(entry)
                        if entry.id != suggested.last?.id { Divider() }
                    }
                }.companionPanel()
            }
            if let error = manga.error { Text(error).font(.footnote).foregroundStyle(.orange) }
            PageLink { MangaExtensionsView() } label: { SetupLineLink(title: L("See all sources")) }.accessibilityIdentifier("setup-keiyoushi")
        }.task { await load() }
            // The whole list can load, or be loaded again, on its own page.
            .onChange(of: manga.catalog?.extensions.count) { _, _ in suggest() }
    }
    private func row(_ entry: MangaExtensionDescriptor) -> some View {
        HStack(spacing: 12) {
            MangaExtensionIcon(entry: entry, size: 40).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.name).font(.body.weight(.medium)).lineLimit(1)
                Text(languages(entry)).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
            }.frame(maxWidth: .infinity, alignment: .leading)
            if manga.installing == entry.id { ProgressView().frame(width: 72) }
            else if manga.installed(entry.id) != nil {
                Label("Added", systemImage: "checkmark").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
            } else {
                Button("Get") { Task { await add(entry) } }.buttonStyle(.bordered).buttonBorderShape(.capsule).font(.subheadline.weight(.semibold))
                    .disabled(manga.busy).accessibilityLabel("Get \(entry.name)").accessibilityIdentifier("setup-get-source")
            }
        }.frame(minHeight: 44)
    }
    private func languages(_ entry: MangaExtensionDescriptor) -> String {
        let all = entry.selectableLanguages
        if all.count > 1 { return L("\(all.count) languages") }
        guard let code = all.first ?? entry.languages.first, code != "all" else { return L("Many languages") }
        return Locale.current.localizedString(forIdentifier: code) ?? code.uppercased()
    }
    private func add(_ entry: MangaExtensionDescriptor) async {
        let languages = entry.selectableLanguages
        await manga.install(entry, languages: languages.count > 1 ? MangaLanguageSelectionView.suggested(for: languages) : nil)
    }
    private func load() async {
        await manga.load(refreshCatalog: false)
        suggest()
        if suggested.isEmpty { await manga.refresh(); suggest() }
    }
    private func suggest() {
        suggested = SetupSources.suggested(from: manga.catalog?.extensions ?? [], languages: Set(Locale.preferredLanguages + ["en"]))
    }
}
private struct SetupLineLink: View {
    let title: String
    var body: some View {
        HStack { Text(title).font(.body.weight(.medium)); Spacer(); Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary) }
            .foregroundStyle(Theme.accent).frame(minHeight: 44).contentShape(Rectangle())
    }
}

// MARK: Look

struct SetupLookStep: View {
    let covers: [URL]
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 10) {
                ForEach(0..<3, id: \.self) { index in
                    SetupCover(url: covers.indices.contains(index) ? covers[index] : nil, color: Theme.accent)
                        .aspectRatio(2 / 3, contentMode: .fit).frame(maxHeight: 190)
                }
            }.frame(maxWidth: .infinity).accessibilityHidden(true)
            QuickLookControls().companionPanel()
        }
    }
}

// MARK: Summary

struct SetupSummary: View {
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var mangaBaka: MangaBakaStore
    @EnvironmentObject private var playback: PlaybackStore
    @EnvironmentObject private var seanime: SeanimeStore
    @EnvironmentObject private var manga: MangaExtensionStore
    let interests: SetupInterests
    private var status: SourceSetupStatus { SourceSetupStatus(playback: playback, seanime: seanime, manga: manga, allowAdult: store.includeAdult) }
    private var accounts: String {
        let names = [store.isSignedIn ? "AniList" : nil, mangaBaka.connected ? "MangaBaka" : nil].compactMap { $0 }
        return names.isEmpty ? L("None connected") : L("\(names.formatted(.list(type: .and))) connected")
    }
    private var watching: String {
        guard status.videoConfigured else { return L("No video source yet") }
        return status.stremioConfigured ? L("Add-on, opens in \(playback.player.label)") : L("Torrents and TorBox, opens in \(playback.player.label)")
    }
    private var reading: String {
        status.mangaSources == 0 ? L("No source yet") : status.mangaSources == 1 ? L("1 source") : L("\(status.mangaSources) sources")
    }
    var body: some View {
        VStack(spacing: 8) {
            SetupLine(title: L("Accounts"), detail: accounts, done: store.isSignedIn || mangaBaka.connected).accessibilityIdentifier("setup-summary-accounts")
            if interests.anime {
                Divider(); SetupLine(title: L("Watching"), detail: watching, done: status.videoConfigured).accessibilityIdentifier("setup-summary-watching")
            }
            if interests.reading {
                Divider(); SetupLine(title: L("Reading"), detail: reading, done: status.readingConfigured).accessibilityIdentifier("setup-summary-reading")
            }
        }.companionPanel().task { await manga.load(refreshCatalog: false) }
    }
}

// MARK: Coming back

/// Everything from another device or a backup, before any question.
struct SetupRestoreStep: View {
    private enum Way: String, CaseIterable { case iCloud, gitHub, file }
    private struct ImportFile: Identifiable { let url: URL; var id: URL { url } }
    @EnvironmentObject private var sync: DeviceSyncStore
    /// Called with the page that comes next once things are back.
    let done: (SetupStep) -> Void
    @State private var way = Way.iCloud
    @State private var working = false
    @State private var gitHub = false
    @State private var importing: ImportFile?
    @State private var imported = false
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            choice(.iCloud, "iCloud Drive", L("Your other device uses the same Apple Account."), "icloud")
            choice(.gitHub, "GitHub", L("For devices with different Apple Accounts."), "arrow.triangle.2.circlepath")
            choice(.file, L("A backup file"), L("From AniNext or another manga app."), "doc")
            if way == .iCloud, !sync.iCloudAvailable {
                Text("Next, pick the same iCloud Drive folder your other device uses.").font(.subheadline).foregroundStyle(.secondary)
            }
            if let message = sync.message { Text(message).font(.subheadline).foregroundStyle(.secondary) }
            if let error = sync.setupError ?? sync.error { Text(error).font(.subheadline).foregroundStyle(.orange).accessibilityIdentifier("setup-restore-error") }
            Button(action: start) {
                HStack(spacing: 8) { if working || sync.syncing { ProgressView() }; Text("Continue") }.font(.headline).frame(maxWidth: .infinity, minHeight: 40)
            }.buttonStyle(.borderedProminent).buttonBorderShape(.capsule).controlSize(.large).foregroundStyle(Theme.onAccent)
                .disabled(!sync.ready || working || sync.syncing).padding(.top, 8).accessibilityIdentifier("setup-restore-continue")
        }
        .onAppear { sync.setupError = nil }
        .sheet(isPresented: $gitHub, onDismiss: { if sync.connected { done(.ready) } }) { GitHubSyncSetupView() }
        .sheet(item: $importing, onDismiss: { if imported { done(.interests) } }) { item in
            AppNavigationStack { LibraryImportView(file: item.url, imported: { imported = true }) }
        }
        // The sheet that asks what to restore belongs to the whole app.
        .onChange(of: sync.backupMessage) { _, message in if message != nil { done(.ready) } }
    }
    private func choice(_ value: Way, _ title: String, _ detail: String, _ symbol: String) -> some View {
        SetupChoice(title: title, detail: detail, symbol: symbol, on: way == value) { way = value }.accessibilityIdentifier("setup-restore-" + value.rawValue)
    }
    private func start() {
        // Already the same as the other device: Settings opened the guide again.
        if way != .file, sync.connected { return done(.ready) }
        switch way {
        case .iCloud:
            if sync.iCloudAvailable { connect { await sync.connectAutomatically() }; return }
            BackupFilePicker.shared.present(types: [.folder], copies: false) { url in
                guard let url else { return }
                do {
                    let bookmark = try DeviceSyncFiles.bookmarkSelection(url)
                    connect { await sync.connect(bookmark: bookmark) }
                } catch { sync.setupError = error.localizedDescription }
            }
        case .gitHub: gitHub = true
        case .file:
            BackupFilePicker.shared.present(types: [.json, .data, .content, .item]) { url in
                guard let url else { return }
                if ["tachibk", "tmb", "aib", "pas4", "gz", "xml", "txt"].contains(url.pathExtension.lowercased()) { importing = ImportFile(url: url) }
                else { Task { await sync.openBackup(url, copied: true) } }
            }
        }
    }
    private func connect(_ work: @escaping () async -> Void) {
        working = true
        Task {
            await work(); working = false
            if sync.connected, sync.setupError == nil { done(.ready) }
        }
    }
}
