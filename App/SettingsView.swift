import SwiftUI
import AnimeCore

/// The session owns this state, above the independently hosted tab pages.
/// A tab refresh must never create a new Settings stack while it is presented.
@MainActor
final class SettingsPresentationState: ObservableObject {
    @Published var isPresented = false
    @Published var path = NavigationPath()
    private var selectedAccount: TrackingAccount?
    private var requestedFromAccounts = false

    func open() {
        guard !isPresented else { return }
        path = NavigationPath()
        isPresented = true
    }
    func select(_ account: TrackingAccount) {
        selectedAccount = account
        isPresented = false
    }
    func didDismiss() -> TrackingAccount? {
        path = NavigationPath()
        defer { selectedAccount = nil }
        return selectedAccount
    }
    func requestFromAccounts() { requestedFromAccounts = true }
    func accountsDidDismiss() {
        guard requestedFromAccounts else { return }
        requestedFromAccounts = false
        open()
    }
}

/// Opens the setup guide over Settings, at one of its steps or from its first page.
private struct SetupGuideRequest: Identifiable {
    let step: SetupStep?
    var id: String { step?.rawValue ?? "start" }
}

/// What a row does when it isn't a plain link: iPad's list changes the page beside
/// it, and the setup guide opens over everything.
struct SettingsLinks {
    /// Nil where a row pushes its page.
    var open: ((SettingsRoute) -> Void)?
    /// The row whose page is showing beside the list.
    var shown: SettingsPage?
    var guide: (SetupStep?) -> Void = { _ in }
}
private struct SettingsLinksKey: EnvironmentKey { static let defaultValue = SettingsLinks() }
extension EnvironmentValues {
    var settingsLinks: SettingsLinks {
        get { self[SettingsLinksKey.self] }
        set { self[SettingsLinksKey.self] = newValue }
    }
}

/// A row that opens a Settings page, wherever Settings shows it.
struct SettingsLink<Label: View>: View {
    @Environment(\.settingsLinks) private var links
    let route: SettingsRoute
    @ViewBuilder let label: () -> Label
    var body: some View {
        if route.page == .setupGuide {
            Button { links.guide(nil) } label: { filled }.foregroundStyle(.primary)
        } else if let open = links.open {
            Button { open(route) } label: { filled }.foregroundStyle(.primary)
        } else {
            NavigationLink(value: route, label: label)
        }
    }
    private var filled: some View { label().frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle()) }
}

/// The look on the page itself, then rows that say what they are set to. On iPad
/// the list stays on the left and pages open beside it.
struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @Binding var path: NavigationPath
    let selectAccount: (TrackingAccount) -> Void
    @State private var beside = SettingsRoute(page: .appearance)
    @State private var guide: SetupGuideRequest?
    var body: some View {
        Group {
            if PhoneDesign.onTablet {
                GeometryReader { area in
                    if area.size.width >= 700 { columns(list: min(380, max(320, area.size.width * 0.36))) } else { stack }
                }
            } else { stack }
        }
        .fullScreenCover(item: $guide) { request in
            FirstRunSetupView(revisiting: true, startingAt: request.step) { guide = nil }
        }
        .asksAboutOpenedBackups(when: guide == nil)
    }
    private var stack: some View {
        AppNavigationStack(path: $path) {
            SettingsDirectoryView(close: { dismiss() }).navigationDestination(for: SettingsRoute.self, destination: page)
        }.environment(\.settingsLinks, SettingsLinks(guide: open))
    }
    private func columns(list: CGFloat) -> some View {
        HStack(spacing: 0) {
            AppNavigationStack(rootBack: {}) { SettingsDirectoryView(close: nil) }
                .environment(\.settingsLinks, SettingsLinks(open: show, shown: beside.page, guide: open))
                .frame(width: list)
            Divider().ignoresSafeArea()
            AppNavigationStack(path: $path, rootBack: {}) {
                page(beside).toolbar { ToolbarItem(placement: .confirmationAction) { SettingsDoneButton { dismiss() } } }
                    .navigationDestination(for: SettingsRoute.self, destination: page)
            }.environment(\.settingsLinks, SettingsLinks(guide: open))
        }
    }
    private func page(_ route: SettingsRoute) -> some View {
        SettingsHighlighter(anchor: route.anchor) {
            SettingsPageContent(page: route.page, close: { dismiss() }, selectAccount: selectAccount)
        }.id(route)
    }
    /// A page inside a row's page opens on top of that row's page.
    private func show(_ route: SettingsRoute) {
        path = NavigationPath()
        guard let row = route.page.category else { beside = route; return }
        beside = SettingsRoute(page: row)
        path.append(route)
    }
    private func open(_ step: SetupStep?) { guide = SetupGuideRequest(step: step) }
}

private struct SettingsDoneButton: View {
    let action: () -> Void
    var body: some View { Button("Done", action: action).accessibilityIdentifier("settings-done") }
}

struct SettingsDirectoryView: View {
    @State private var query = ""
    /// Nil on iPad, where Done is over the page beside the list.
    let close: (() -> Void)?
    private var searching: Bool { !query.trimmingCharacters(in: .whitespaces).isEmpty }
    var body: some View {
        Group {
            if searching { SettingsSearchResults(query: query) } else { SettingsDirectoryList() }
        }.navigationTitle("Settings").navigationBarTitleDisplayMode(.large)
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search settings")
            .autocorrectionDisabled()
            .toolbar { if let close { ToolbarItem(placement: .confirmationAction) { SettingsDoneButton(action: close) } } }
    }
}

private struct SettingsDirectoryList: View {
    @Environment(\.settingsLinks) private var links
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var mangaBaka: MangaBakaStore
    @EnvironmentObject private var playback: PlaybackStore
    @EnvironmentObject private var seanime: SeanimeStore
    @EnvironmentObject private var manga: MangaExtensionStore
    @EnvironmentObject private var reading: MangaReadingStore
    @EnvironmentObject private var sync: DeviceSyncStore
    @ObservedObject private var downloads = OfflineDownloadStore.shared
    @ObservedObject private var updates = AppUpdateStore.shared
    @AppStorage(LibraryLook.storageKey) private var libraryLook = ""
    @AppStorage(SetupInterests.storageKey) private var interests = ""
    @AppStorage(SetupNeed.hiddenKey) private var hiddenNeeds = ""
    /// On iPad the page beside the list has room for the look.
    private var beside: Bool { links.open != nil }

    var body: some View {
        Form {
            Section { SettingsLink(route: SettingsRoute(page: .accounts)) { account }.accessibilityIdentifier("settings-accounts").listRowBackground(ground(.accounts)) }
            if let need = missing.first { Section { left(need) } }
            if beside {
                Section { row(.appearance, id: "settings-personalization") }
            } else {
                Section("Look") {
                    QuickLookControls().padding(.vertical, 6)
                    SettingsLink(route: SettingsRoute(page: .appearance)) { Text("Background, covers and pages") }.accessibilityIdentifier("settings-personalization")
                    if UIApplication.shared.supportsAlternateIcons {
                        SettingsLink(route: SettingsRoute(page: .appearance, anchor: .appIcon)) {
                            HStack { Text("App icon"); Spacer(); CurrentAppIcon() }
                        }.accessibilityIdentifier("settings-app-icon")
                    }
                }
            }
            Section("Watch and read") {
                row(.videoSources, videoSources, id: "settings-video-sources")
                row(.player, playback.player.label, id: "settings-player")
                row(.readingExtensions, mangaSources, id: "settings-manga-extensions")
                row(.reader, tr(reading.state.preferences.background.rawValue.capitalized), id: "settings-reader")
            }
            Section("Pages") {
                row(.homeExplore, id: "settings-discovery")
                row(.library, PhoneDesign.library(libraryLook).title, id: "settings-library")
                row(.content, id: "settings-browsing")
            }
            Section("Your data") {
                row(.sync, lastSaved, id: "settings-device-sync")
                row(.storage, downloaded, id: "settings-storage")
            }
            Section {
                row(.language, AppLanguage.current.title, id: "settings-language")
                row(.setupGuide, id: "settings-setup-guide")
                DiscordLink().accessibilityIdentifier("settings-discord")
                row(.about, updates.available == nil ? "" : L("Update available"), id: "settings-about")
            } footer: {
                Text("AniNext \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "") · Build \(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "")")
                    .font(.caption).frame(maxWidth: .infinity).padding(.top, 8)
            }
        }.headerProminence(.increased).accessibilityIdentifier("settings-directory")
            .task { await sync.refreshBackups() }
            .task { await manga.load(refreshCatalog: false) }
            .task { await reading.load() }
    }

    // MARK: Rows

    private func ground(_ page: SettingsPage) -> Color? { links.shown == page ? Theme.accent.opacity(0.2) : nil }
    private func row(_ page: SettingsPage, _ value: String = "", id: String) -> some View {
        SettingsLink(route: SettingsRoute(page: page)) {
            Label {
                if value.isEmpty { name(page) } else {
                    // Beside the name, or under it where a long word or a narrow list leaves no room.
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 12) { name(page).lineLimit(1); Spacer(minLength: 0); shown(value) }
                        VStack(alignment: .leading, spacing: 2) { name(page); shown(value).font(.footnote) }.frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            } icon: { Image(systemName: page.symbol).foregroundStyle(Theme.accent) }
        }.listRowBackground(ground(page)).accessibilityIdentifier(id)
    }
    private func name(_ page: SettingsPage) -> some View { Text(page.title).foregroundStyle(Color.primary) }
    private func shown(_ value: String) -> some View { Text(value).foregroundStyle(Color.secondary).lineLimit(1) }
    private var account: some View {
        HStack(spacing: 14) {
            ArtworkImage(url: store.viewer?.avatar?.large.flatMap { URL(string: $0) }, pointSize: 60) { $0.resizable().scaledToFill() } placeholder: {
                Image(systemName: "person.crop.circle.fill").resizable().foregroundStyle(Color.secondary)
            }.frame(width: 56, height: 56).clipShape(Circle()).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(accountName).font(.title3.weight(.semibold)).foregroundStyle(Color.primary).lineLimit(1)
                Text(connections).font(.subheadline).foregroundStyle(Color.secondary)
            }
        }.padding(.vertical, 4).privacySensitive()
    }
    private var accountName: String { store.viewer?.name ?? mangaBaka.profile?.name ?? L("Your accounts") }
    private var connections: String {
        switch (store.isSignedIn, mangaBaka.connected) {
        case (true, true): return L("AniList and MangaBaka connected")
        case (true, false): return L("AniList connected")
        case (false, true): return L("MangaBaka connected")
        case (false, false): return L("Connect AniList or MangaBaka")
        }
    }

    // MARK: What each row is set to

    private var videoSources: String {
        let on = playback.enabledAddons.filter { $0.addon.supportsAnime }
        if on.count == 1 { return on[0].addon.manifest.name }
        if on.count > 1 { return L("\(on.count) on") }
        return status.seanimeConfigured ? L("Torrents") : L("Not set up")
    }
    private var mangaSources: String {
        if manga.loading { return "" }
        let updates = manga.updates.count
        if updates > 0 { return updates == 1 ? L("1 update") : L("\(updates) updates") }
        let count = manga.state.installations.filter(\.enabled).count
        return count == 0 ? L("None yet") : L(count, "1 on", "\(count) on")
    }
    private var lastSaved: String {
        guard let date = sync.connected ? sync.lastChecked : sync.backups.first?.date else { return sync.connected ? L("On") : L("Off") }
        let time = date.formatted(date: .omitted, time: .shortened)
        if Calendar.current.isDateInToday(date) { return beside ? time : L("Today, \(time)") }
        return Calendar.current.isDateInYesterday(date) ? L("Yesterday") : date.formatted(.dateTime.month(.abbreviated).day())
    }
    private var downloaded: String {
        let bytes = downloads.items.reduce(Int64(0)) { $0 + $1.received }
        return bytes == 0 ? "" : bytes.formatted(.byteCount(style: .file))
    }

    // MARK: Left to set up

    private var status: SourceSetupStatus { SourceSetupStatus(playback: playback, seanime: seanime, manga: manga, allowAdult: store.includeAdult) }
    /// Nothing is missing until the sources and accounts are known.
    private var needs: [SetupNeed] {
        guard !manga.loading, sync.ready else { return [] }
        return SetupNeed.missing(SetupInterests(saved: interests), status: status, hasAccount: store.isSignedIn || mangaBaka.connected, syncs: sync.connected)
    }
    private var missing: [SetupNeed] { needs.filter { !SetupNeed.hidden(saved: hiddenNeeds).contains($0) } }
    private func left(_ need: SetupNeed) -> some View {
        HStack(spacing: 14) {
            Button { if let step = need.step { links.guide(step) } else { openSync() } } label: {
                HStack(spacing: 14) {
                    ZStack {
                        Circle().stroke(Color.primary.opacity(0.14), lineWidth: 4)
                        Circle().trim(from: 0, to: 1 - Double(needs.count) / Double(SetupNeed.allCases.count))
                            .stroke(Theme.accent, style: StrokeStyle(lineWidth: 4, lineCap: .round)).rotationEffect(.degrees(-90))
                    }.frame(width: 34, height: 34).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(missing.count == 1 ? "One thing left to set up" : "\(missing.count) things left to set up").font(.headline).foregroundStyle(Color.primary)
                        Text(need.title).font(.subheadline).foregroundStyle(Color.secondary)
                    }.multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                }.contentShape(Rectangle())
            }.accessibilityIdentifier("settings-setup-left")
            Button { hiddenNeeds = SetupNeed.saved(SetupNeed.hidden(saved: hiddenNeeds).union([need])) } label: {
                Image(systemName: "xmark").font(.footnote.weight(.bold)).foregroundStyle(Color.secondary).frame(width: 36, height: 44).contentShape(Rectangle())
            }.accessibilityLabel("Don't remind me about this").accessibilityIdentifier("settings-setup-left-hide")
        }.buttonStyle(.borderless)
    }
    @Environment(\.stackNavigator) private var navigator
    private func openSync() {
        let route = SettingsRoute(page: .sync)
        if let open = links.open { open(route) } else { navigator?.open(route) }
    }
}

/// The screen for each page a row or a search result opens.
private struct SettingsPageContent: View {
    let page: SettingsPage
    let close: () -> Void
    let selectAccount: (TrackingAccount) -> Void
    var body: some View {
        switch page {
        case .accounts: AccountsSettingsView()
        case .appearance: AppearanceSettingsView()
        case .videoSources: VideoSourcesSettingsView()
        case .player: PlayerSettingsView()
        case .readingExtensions: MangaExtensionsView()
        case .reader: ReaderSettingsView()
        case .homeExplore: HomeExploreSettingsView()
        case .library: LibraryPreferencesView()
        case .content: ContentPreferencesView(inSettings: true)
        case .sync: DeviceSyncSettingsView()
        case .storage: StorageSettingsView()
        case .language: LanguageSettingsView()
        case .setupGuide: EmptyView() // Opens over Settings.
        case .about: AboutSettingsView()
        case .aniList: AniListSettingsView()
        case .mangaBaka: MangaBakaAccountView()
        case .switchAccount: AccountSwitcherView(showsSettings: false, close: close, select: selectAccount)
        case .gridDensity: GridDensitySettingsView()
        case .seriesAppearance: SeriesAppearanceSettingsView()
        case .tabletLayout: TabletLayoutSettingsView()
        case .pageDesigns: PageDesignsSettingsView()
        case .stremio: PlaybackSettingsView()
        case .torrentExtensions: SeanimeSettingsView()
        case .torBox: TorBoxSettingsView()
        case .safari: SafariVideoSettingsView()
        case .cloudstream: CloudstreamTrialView()
        case .tv: TVSettingsView()
        case .homeSections: HomeCustomizationView()
        case .explore: ExploreOptionsSettingsView()
        case .navigation: TabCustomizationView()
        case .importLibrary: LibraryImportView(presented: false)
        case .exportLibrary: LibraryExportView(presented: false)
        case .downloads: DownloadsSettingsView()
        }
    }
}

private struct HomeExploreSettingsView: View {
    var body: some View {
        Form {
            Section {
                NavigationLink(value: SettingsRoute(page: .homeSections)) {
                    SettingsCategoryLabel(title: L("Home sections"), detail: L("What Home shows, and in what order"), symbol: "house", tint: Theme.accent)
                }.accessibilityIdentifier("settings-home-sections")
                NavigationLink(value: SettingsRoute(page: .explore)) {
                    SettingsCategoryLabel(title: L("Explore settings"), detail: L("Rows and filters"), symbol: "safari", tint: Theme.accent)
                }.accessibilityIdentifier("settings-explore-design")
                NavigationLink(value: SettingsRoute(page: .navigation)) {
                    SettingsCategoryLabel(title: L("Navigation"), detail: L("Which tabs show, and their order"), symbol: SettingsPage.navigation.symbol, tint: Theme.accent)
                }.accessibilityIdentifier("settings-bottom-tabs")
            }
        }.navigationTitle(SettingsPage.homeExplore.title).navigationBarTitleDisplayMode(.inline)
    }
}

private struct AccountsSettingsView: View {
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var mangaBaka: MangaBakaStore
    var body: some View {
        Form {
            Section {
                NavigationLink(value: SettingsRoute(page: .aniList)) {
                    SettingsCategoryLabel(title: L("AniList"), detail: store.viewer.map { $0.name } ?? (store.isSignedIn ? L("Connected") : L("Connect your anime library")), symbol: "play.rectangle", tint: .blue)
                }.accessibilityIdentifier("settings-account")
                NavigationLink(value: SettingsRoute(page: .mangaBaka)) {
                    SettingsCategoryLabel(title: L("MangaBaka"), detail: mangaBaka.profile?.name ?? (mangaBaka.connected ? L("Connected") : L("Connect manga & novels")), symbol: "checklist", tint: .teal)
                }.accessibilityIdentifier("settings-mangabaka-account")
                NavigationLink(value: SettingsRoute(page: .switchAccount)) {
                    SettingsCategoryLabel(title: L("Switch account"), detail: L("Your connected libraries"), symbol: "person.2.crop.square.stack", tint: Theme.accent)
                }.accessibilityIdentifier("settings-account-switcher")
            } footer: { Text("Each series' own page links it to MangaBaka and turns automatic progress on or off.") }
            Section {
                Picker("Airing catch-up comparison", selection: $store.airingProgressSource) {
                    ForEach(AiringProgressSource.allCases) { Text($0.label).tag($0) }
                }.settingsAnchor(.airingCatchUp).accessibilityIdentifier("settings-airing-progress-source")
            } header: { Text("Anime you're watching") } footer: {
                Text("Green means caught up; yellow means behind. Only ongoing airings show this status. English dub compares reported dub releases, not original broadcasts.")
            }
            Section {
                Toggle("Complete at the final episode", isOn: $store.automaticallyComplete).settingsAnchor(.autoComplete).accessibilityIdentifier("settings-auto-complete")
            } footer: {
                Text("Marking the final known episode watched moves the title to Completed. Finishing a rewatch also increases its count. You can undo the last saved change.")
            }
        }.navigationTitle(SettingsPage.accounts.title).navigationBarTitleDisplayMode(.inline)
    }
}

/// One presenter above the tab hosts owns the modal for every Settings entry.
struct AppSettingsPresenter: ViewModifier {
    @EnvironmentObject private var navigation: AppNavigationStore
    @ObservedObject var presentation: SettingsPresentationState
    var enabled = true
    func body(content: Content) -> some View {
        // One of the two for as long as the app runs: an iPad doesn't become an iPhone.
        if PhoneDesign.onTablet { content.fullScreenCover(isPresented: shown, onDismiss: closed) { settings } }
        else { content.sheet(isPresented: shown, onDismiss: closed) { settings } }
    }
    private var shown: Binding<Bool> {
        Binding(get: { enabled && presentation.isPresented }, set: { presentation.isPresented = $0 })
    }
    private var settings: some View { SettingsView(path: $presentation.path, selectAccount: presentation.select) }
    private func closed() {
        let selectedAccount = presentation.didDismiss()
        navigation.applyLayoutPreference(); navigation.applyTabPreferences()
        if let selectedAccount { navigation.openAccountLibrary(selectedAccount) }
    }
}

/// Tab-local buttons only request presentation; they do not own a second sheet.
private struct AppSettingsRequest: ViewModifier {
    @EnvironmentObject private var navigation: AppNavigationStore
    @Binding var isPresented: Bool
    func body(content: Content) -> some View {
        content.onChange(of: isPresented) { _, presented in
            guard presented else { return }
            isPresented = false
            navigation.settings.open()
        }
    }
}

extension View {
    func appSettingsSheet(isPresented: Binding<Bool>) -> some View {
        modifier(AppSettingsRequest(isPresented: isPresented))
    }
}

/// Which device's pages the app shows here, and where an iPad's navigation stands.
struct TabletLayoutSettingsView: View {
    @AppStorage(TabletLayout.preferenceKey) private var layoutValue = TabletLayout.fullWidth.rawValue
    @AppStorage(DeviceView.storageKey) private var view = ""
    private var layout: TabletLayout { TabletLayout(preference: layoutValue) }
    private var shown: DeviceView { DeviceView(saved: view, isTablet: PhoneDesign.onTablet) }
    private var device: String { PhoneDesign.onTablet ? "iPad" : "iPhone" }
    var body: some View {
        Form {
            Section {
                Picker("View", selection: Binding(get: { shown }, set: { view = $0.rawValue })) {
                    Text("iPhone").tag(DeviceView.phone); Text("iPad").tag(DeviceView.tablet)
                }.pickerStyle(.segmented).accessibilityIdentifier("settings-device-view")
            } header: { Text("View") } footer: {
                Text("Home, Anime in Explore, My Library, Sources and Anime search look the way they do on that device. Only this \(device) changes, once Settings closes.")
            }
            if PhoneDesign.onTablet && shown == .tablet {
                Section {
                    Picker("Navigation", selection: Binding(get: { layout == .sidebar }, set: { left in
                        if left != (layout == .sidebar) { layoutValue = (left ? TabletLayout.sidebar : .fullWidth).rawValue }
                    })) {
                        Text("Top").tag(false); Text("Left side").tag(true)
                    }.pickerStyle(.segmented).accessibilityIdentifier("settings-ipad-navigation")
                    Toggle("Side-by-side browsing", isOn: Binding(get: { layout == .sideBySide }, set: { layoutValue = ($0 ? TabletLayout.sideBySide : .fullWidth).rawValue }))
                        .accessibilityIdentifier("settings-ipad-split-view")
                } header: { Text("Navigation") } footer: {
                    Text("Side-by-side browsing keeps anime results beside details, with the navigation at the top. Narrow windows adapt by themselves. Changes apply when Settings closes.")
                }
            }
        }.navigationTitle(SettingsPage.tabletLayout.title).navigationBarTitleDisplayMode(.inline)
    }
}

struct SettingsCategoryLabel: View {
    let title: String
    let detail: String
    let symbol: String
    let tint: Color
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol).font(.body.weight(.semibold)).foregroundStyle(tint)
                .frame(width: 34, height: 34).background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).foregroundStyle(.primary)
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }.padding(.vertical, 3)
        }
    }
}

struct AniListSettingsView: View {
    @EnvironmentObject private var store: AppStore
    @State private var clientID = AppConfiguration.ownClientID ?? ""
    @State private var showOwnID = false
    @State private var confirmation = false
    var useAccount: (() -> Void)? = nil
    var body: some View {
        Form {
            Section("Connection") {
                if store.isSignedIn {
                    Label(store.viewer.map { L("Signed in as \($0.name)") } ?? L("Connected to AniList"), systemImage: "checkmark.circle.fill").foregroundStyle(.mint)
                    if let useAccount {
                        Button(action: useAccount) { Label("Open AniList library", systemImage: "play.rectangle") }
                            .foregroundStyle(.mint).accessibilityIdentifier("account-use-anilist")
                    }
                    Button("Refresh library") { Task { await store.reloadLibrary() } }.disabled(store.loadingLibrary || !store.savingMedia.isEmpty)
                    if store.loadingLibrary { ProgressView("Refreshing library…") }
                    Button("Disconnect", role: .destructive) { confirmation = true }.disabled(!store.savingMedia.isEmpty)
                } else {
                    if !hasBundledID { ownID }
                    Button("Connect AniList") {
                        AppConfiguration.ownClientID = clientID
                        Task { await store.connect() }
                    }.disabled(!canConnect || store.connecting).accessibilityIdentifier("anilist-connect")
                    if store.connecting { ProgressView("Opening AniList…") }
                }
                if let error = store.accountError { Text(error).foregroundStyle(.orange) }
            }
            if !store.isSignedIn {
                if hasBundledID {
                    Section {
                        DisclosureGroup(isExpanded: $showOwnID) {
                            ownID
                            registration
                        } label: { Text("Use my own AniList app").accessibilityIdentifier("anilist-own-app") }
                    } footer: { Text("You don't need this. Connect AniList opens AniList's own sign-in page, and your password stays there.") }
                } else {
                    Section { registration } header: { Text("App registration") } footer: { Text("Enter the client ID only. Your AniList password stays on AniList.") }
                }
            }
        }.navigationTitle("AniList account").navigationBarTitleDisplayMode(.inline)
            .confirmationDialog("Disconnect from AniList?", isPresented: $confirmation) {
                Button("Disconnect", role: .destructive) { store.disconnect() }
            } message: { Text("Your lists stay on AniList. This removes the connection from this device.") }
            .onAppear { showOwnID = AppConfiguration.ownClientID != nil }
    }
    private var hasBundledID: Bool { AppConfiguration.bundledClientID != nil }
    /// An empty field means AniNext's own ID.
    private var canConnect: Bool {
        let typed = clientID.trimmingCharacters(in: .whitespacesAndNewlines)
        return typed.isEmpty ? hasBundledID : Int(typed) != nil
    }
    private var ownID: some View { TextField("AniList app ID", text: $clientID).keyboardType(.numberPad) }
    @ViewBuilder private var registration: some View {
        Link("Register an app on AniList", destination: URL(string: "https://anilist.co/settings/developer")!)
        LabeledContent("Redirect URL") { Text(AppConfiguration.callback.absoluteString).font(.caption.monospaced()).textSelection(.enabled) }
    }
}

struct PlayerSettingsView: View {
    @EnvironmentObject private var playback: PlaybackStore
    var body: some View {
        Form {
            Section {
                VideoPlayerSelection()
                Link("\(playback.player.label) help", destination: playback.player.helpURL)
            } footer: { Text("Used by native Watch, installed add-on catalogs and TorBox files. The separate Safari → VidHub extension continues to use VidHub.") }
            Section {
                NavigationLink { TVSettingsView() } label: {
                    LabeledContent { Text(playback.tv.tv?.name ?? L("Not set up")) } label: { Label("Play on TV", systemImage: "tv") }
                }.accessibilityIdentifier("settings-tv")
            } footer: { Text("Send streams to an Android TV or Google TV on the same Wi-Fi.") }
            if playback.player != .infuse || playback.tv.tv != nil {
            Section {
                Toggle("Automatically mark episodes watched", isOn: $playback.autoMarkEpisodes)
                    .accessibilityIdentifier("settings-auto-mark-watched")
                if playback.autoMarkEpisodes {
                    Picker("Completion threshold", selection: $playback.completionThreshold) {
                        ForEach([80, 85, 90, 95, 100], id: \.self) { value in
                            Text("\(value)%").tag(value)
                        }
                    }.accessibilityIdentifier("settings-playback-completion-threshold")
                }
            } header: { Text("Episode completion") } footer: {
                Text("Default: 90% of the actual episode runtime (21:36 for a 24-minute episode). Marking occurs when the player reports completion or returns a position and runtime. Fast jumps to the ending do not automatically count when detected.")
            }
            }
            Section("Tracking & privacy") {
                Text("Native anime Watch saves resume on this device. When connected, completed episodes also sync to AniList. Catalog/exact-ID playback remains untracked.")
                Text("Playing a TorBox file shares its private playback address with your selected player. Keep that address private.")
            }.font(.subheadline).foregroundStyle(.secondary)
        }.navigationTitle("Video player").navigationBarTitleDisplayMode(.inline)
    }
}

private struct AboutSettingsView: View {
    @EnvironmentObject private var reset: AppResetCoordinator
    @State private var confirmReset = false
    var body: some View {
        Form {
            Section("AniNext") {
                Text("Anime discovery, manga & novels · AniList & MangaBaka tracking")
                Text("Broadcast times and dub dates may change. Times use your device timezone. Japanese broadcasts do not guarantee local subtitle availability.").font(.caption).foregroundStyle(.secondary)
            }
            AppUpdateSettingsSection()
            Section("Community") {
                DiscordLink().settingsAnchor(.discord).accessibilityIdentifier("about-discord")
                Link("All versions on GitHub", destination: AppLinks.releases)
            }
            Section("Metadata & lists") {
                Link("AniList", destination: URL(string: "https://anilist.co")!)
                MangaBakaAttribution()
                Link("MangaBaka data license · CC BY-NC-SA 4.0", destination: URL(string: "https://creativecommons.org/licenses/by-nc-sa/4.0/")!)
            }
            Section("English dub data") {
                Link("AniSchedule by RockinChaos", destination: DubProvider.current.repositoryURL)
                Link("Fallback · AniSchedule by Bas1874", destination: DubProvider.legacy.repositoryURL)
                Link("Data © MyDubList · CC BY 4.0", destination: URL(string: "https://mydublist.com")!)
                Link("MyDubList dataset license", destination: URL(string: "https://creativecommons.org/licenses/by/4.0/")!)
                Text("Data is matched by IDs and formatted for display; no source records are edited.").font(.caption).foregroundStyle(.secondary)
                Link("Report inaccurate dub data", destination: URL(string: "https://github.com/Joelis57/MyDubList/issues/new/choose")!)
            }
            Section("Artwork galleries") {
                Text("LiveChart visual galleries and AniList artwork. Image copyrights belong to their respective owners.").font(.caption)
                Link("LiveChart.me", destination: URL(string: "https://www.livechart.me")!)
                Link("TMDB · textless Spotlight artwork", destination: URL(string: "https://www.themoviedb.org")!)
                Text("AniNext is not endorsed or certified by TMDB.").font(.caption).foregroundStyle(.secondary)
                Link("AnimeAPI · ID mapping data", destination: URL(string: "https://github.com/nattadasu/animeApi")!)
                Text("Contains information from AnimeAPI, available under ODbL 1.0 and DbCL 1.0. The source mapping data is not modified.").font(.caption).foregroundStyle(.secondary)
                Link("Mapping database license · ODbL 1.0", destination: URL(string: "https://opendatacommons.org/licenses/odbl/1-0/")!)
                Link("Mapping contents license · DbCL 1.0", destination: URL(string: "https://opendatacommons.org/licenses/dbcl/1-0/")!)
                NavigationLink("Artwork software credits") {
                    ScrollView {
                        Text((Bundle.main.url(forResource: "VisualGalleryLicenses", withExtension: "txt").flatMap { try? String(contentsOf: $0, encoding: .utf8) }) ?? L("License notices are unavailable in this build."))
                            .font(.caption.monospaced()).textSelection(.enabled).padding()
                    }.navigationTitle("Artwork credits").navigationBarTitleDisplayMode(.inline)
                }
            }
            Section("News") {
                Link("Anime News Network", destination: URL(string: "https://www.animenewsnetwork.com")!)
                Link("Crunchyroll", destination: URL(string: "https://www.crunchyroll.com/news")!)
                Link("Anime Corner", destination: URL(string: "https://animecorner.me")!)
                Link("LiveChart.me headlines", destination: NewsSource.liveChart.feedURL)
            }
            PageTranslationCredits()
            Section("Cloudstream") {
                Link("Engine · SkyStream", destination: URL(string: "https://github.com/akashdh11/skystream")!)
                Link("Cloudstream", destination: URL(string: "https://github.com/recloudstream/cloudstream")!)
                NavigationLink("Cloudstream licenses") { CloudstreamLicensesView() }
            }
            Section("Manga extensions") {
                Link("Keiyoushi repository", destination: URL(string: "https://keiyoushi.github.io")!)
                Link("On-device interpreter · dexvm", destination: URL(string: "https://github.com/tachibana-shin/dexvm")!)
                NavigationLink("Runtime licenses") {
                    ScrollView {
                        Text((Bundle.main.url(forResource: "MangaRuntimeLicenses", withExtension: "txt").flatMap { try? String(contentsOf: $0, encoding: .utf8) }) ?? L("License notices are unavailable in this build."))
                            .font(.caption.monospaced()).textSelection(.enabled).padding()
                    }.navigationTitle("Runtime licenses").navigationBarTitleDisplayMode(.inline)
                }
            }
            Section {
                Button(role: .destructive) { confirmReset = true } label: {
                    Label("Reset App & Sign Out of Everything", systemImage: "arrow.counterclockwise")
                }.settingsAnchor(.resetApp).accessibilityIdentifier("settings-reset-app")
            } footer: {
                Text("Remove saved accounts, keys, extensions, downloads, reading history and settings from this app on this device, then start setup again. Your sync folder is kept and this device disconnects.")
            }
        }.navigationTitle(SettingsPage.about.title).navigationBarTitleDisplayMode(.inline)
            .confirmationDialog("Reset AniNext completely?", isPresented: $confirmReset, titleVisibility: .visible) {
                Button("Erase Local Data & Restart Setup", role: .destructive) { reset.start() }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("This removes every saved account, API key, installed extension, local download, reading position and preference on this device. Your sync folder and AniList and MangaBaka online libraries stay intact. Reconnect your folder after setup to restore synced data. Local erasure cannot be undone.")
            }
    }
}
