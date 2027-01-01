import SwiftUI
import UIKit
import AnimeCore

@main
struct AnimeCompanionApp: App {
    @UIApplicationDelegateAdaptor(OfflineDownloadAppDelegate.self) private var downloadDelegate
    // Before any page reads the choices it changes.
    init() { DesignUpdate.apply(.standard); MangaSessionKeeper.start() }
    var body: some Scene {
        WindowGroup { AppSessionHost() }
            .backgroundTask(.appRefresh(NewsAlertCenter.task)) { await NewsAlertCenter.shared.checkInBackground() }
    }
}

struct AppSessionView: View {
    // Declare before all stores: classify fresh vs. upgraded installations before
    // AppStore writes its initialization defaults.
    @StateObject private var firstRun = FirstRunSetupState(showOnLaunch: FirstRunSetupState.prepare())
    @StateObject private var store = AppStore()
    @StateObject private var discoveryFilters = DiscoveryFilterStore()
    @StateObject private var playback = PlaybackStore()
    @StateObject private var seanime = SeanimeStore()
    @StateObject private var navigation = AppNavigationStore()
    @StateObject private var weeklySchedule = WeeklyScheduleStore()
    @StateObject private var mangaExtensions = MangaExtensionStore()
    @StateObject private var mangaReading = MangaReadingStore()
    @StateObject private var mangaSourceLinks = MangaSourceLinkStore()
    @StateObject private var mangaBaka = MangaBakaStore()
    @StateObject private var deviceSync = DeviceSyncStore()
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @EnvironmentObject private var reset: AppResetCoordinator
    @State private var newsTaps = 0
    @State private var launchFinished = false
    @State private var launchRevealing = false
    @State private var launchContentReady = false
    @AppStorage(AppAppearance.storageKey) private var appearance = AppAppearance.system.rawValue
    @AppStorage(AppThemePreferences.storageKey) private var themeSaved = AppThemePreferences().saved
    private var sessionStores: CompanionSessionStores {
        CompanionSessionStores(app: store, filters: discoveryFilters, playback: playback, seanime: seanime,
            navigation: navigation, weekly: weeklySchedule, extensions: mangaExtensions, reading: mangaReading,
            links: mangaSourceLinks, mangaBaka: mangaBaka, reset: reset, deviceSync: deviceSync)
    }
    var body: some View {
            launchRoot.background(Theme.background).scrollContentBackground(.hidden).environment(\.companionSessionStores, sessionStores)
                .background { SavedCatalogWorker() }
                .environmentObject(store).environmentObject(store.exploreDubs).environmentObject(discoveryFilters).tint(Theme.accent)
                .onAppear {
                    ThemeSelection.shared.reload()
                    _ = OfflineDownloadStore.shared
                    reset.prepareForReset = { [weak store, weak mangaBaka, weak deviceSync] in
                        deviceSync?.stop()
                        store?.prepareForAppReset(); mangaBaka?.prepareForAppReset()
                    }
                }
                .environmentObject(playback).onOpenURL { url in
                    // A backup opened with AniNext from Files or a share sheet.
                    if url.isFileURL { Task { await deviceSync.openBackup(url) }; return }
                    if TVPairing.isPairing(url) { playback.tv.offered = TVPairing(url: url); return }
                    if let completed = playback.handle(url) {
                        Task { await syncCompletedEpisode(completed) }
                    }
                }
                .modifier(TVPairingPrompt(tv: playback.tv))
                .onAppear { playback.offerTVSetup = { [weak playback] in if let playback { TVPages.offerSetup(playback.tv) } } }
                .onReceive(playback.watchedOnTV) { episode in Task { await syncCompletedEpisode(episode) } }
                .onReceive(EpisodeReminders.shared.$opened) { id in
                    guard let id else { return }
                    navigation.openAnime(id); EpisodeReminders.shared.opened = nil
                }
                .onReceive(NewsAlertCenter.shared.$taps) { count in
                    // News itself opens the story once its headlines are there.
                    guard count > newsTaps else { return }
                    newsTaps = count; navigation.openNews(.forYou)
                }
                .environmentObject(seanime)
                .environmentObject(navigation)
                .environmentObject(weeklySchedule)
                .environmentObject(mangaExtensions).environmentObject(mangaReading).environmentObject(mangaReading.catalog).environmentObject(mangaReading.categories)
                .environmentObject(mangaSourceLinks)
                .environmentObject(mangaBaka)
                .modifier(OutsideBackups(settings: navigation.settings)).environmentObject(deviceSync)
                .onReceive(NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification)) { _ in
                    Task { await ArtworkPipeline.shared.clearMemory() }
                    Task {
                        await MangaImagePipeline.shared.clearMemory()
                        await MangaImagePipeline.covers.clearMemory()
                    }
                    MangaRuntime.releaseKeptSources()
                }
                .onChange(of: themeSaved) { _, _ in ThemeSelection.shared.reload() }
                .preferredColorScheme(Theme.scheme(appearance)).task { if !artworkPreview { await store.restore() } }
                .task { if !artworkPreview { await mangaBaka.restore() } }
                .task { if !artworkPreview { await mangaSourceLinks.load() } }
                .task { if !artworkPreview { await mangaReading.load() } }
                #if DEBUG
                .task { await MangaTrackingPreview.seed(reading: mangaReading, links: mangaSourceLinks) }
                .task { await FrameMeter.shared.run(navigation) }
                .task {
                    let stores: [any ObservableObject] = [store, store.exploreDubs, discoveryFilters, playback, seanime, navigation, navigation.tabSelection, weeklySchedule,
                                                          mangaExtensions, mangaReading, mangaReading.catalog, mangaReading.categories, mangaSourceLinks, mangaBaka, deviceSync]
                    let shared: [any ObservableObject] = [LinkedSeriesRecords.shared, SeriesGridWidths.shared, LibraryBarPresence.shared, BottomPlace.shared, LibraryRefreshCenter.shared,
                                                          ArtworkRevisions.shared, OfflineDownloadStore.shared, EpisodeReminders.shared, NewsListening.shared]
                    StoreChangeLog.shared.watch(stores + shared)
                }
                #endif
                .keepsLibraryCovers(anime: store, reading: mangaBaka, saved: mangaReading, extensions: mangaExtensions, enabled: !artworkPreview && !skipsLaunch)
                .task {
                    if !skipsLaunch { await warmLaunchContent() }
                    launchContentReady = true
                }
                .task { await revealLaunchWhenReady() }
                .task { if !artworkPreview { await deviceSync.start(session: sessionStores) } }
                .onChange(of: scenePhase, initial: true) { _, phase in
                    guard !artworkPreview else { return }
                    OfflineDownloadStore.shared.setActive(phase == .active)
                    deviceSync.setActive(phase == .active)
                    if phase != .inactive { playback.setActive(phase == .active) }
                    if phase == .background {
                        MangaSessionKeeper.shared.flush()
                        NewsAlertCenter.shared.schedule()
                        Task { await deviceSync.pause() }
                        Task { await mangaBaka.api.persistCache() }
                    }
                }
                .task(id: scenePhase) {
                    guard scenePhase == .active, !artworkPreview else { return }
                    Task { await AppUpdateStore.shared.check() }
                    async let library: Void = store.refreshLibraryIfNeeded()
                    async let dubbed: Void = store.exploreDubs.keepUpdated(using: store.dubs)
                    _ = await (library, dubbed)
                    guard NewsAlertCenter.shared.isOn, !Task.isCancelled else { return }
                    let content = store.mangaBakaContent
                    let titles = store.visibleEntries.filter { $0.status != .dropped }.compactMap(\.media).map(NewsLibraryTitle.init(anime:))
                        + mangaBaka.library.filter { $0.state != "dropped" }.compactMap(\.series).filter { $0.isVisible(contentFilter: content) }
                            .map { NewsLibraryTitle(title: $0.displayTitle, aliases: $0.searchTitles) }
                    await NewsAlertCenter.shared.check(using: store.news, library: titles)
                }
    }
    @MainActor private func syncCompletedEpisode(_ completed: PlaybackEpisode) async {
        guard store.isSignedIn, let entry = store.entry(for: completed.animeID),
              let anime = entry.media, entry.progressValue < completed.episode else { return }
        do { try await store.markWatched(anime: anime, through: completed.episode) }
        catch { playback.playerMessage = L("Watched locally, but AniList could not sync: \(error.localizedDescription)") }
    }
    private var skipsLaunch: Bool {
        #if DEBUG
        ProcessInfo.processInfo.arguments.contains(where: { $0.hasPrefix("--ui-") })
        #else
        false
        #endif
    }
    private var launchRoot: some View {
        ZStack {
            root.opacity(launchRevealing || launchFinished ? 1 : 0)
                .allowsHitTesting(launchFinished).accessibilityHidden(!launchFinished)
            if launchFinished { FloatingWebsiteCheck().zIndex(1) }
            if !launchFinished { LaunchLoadingView().opacity(launchRevealing ? 0 : 1).zIndex(1) }
        }.background(Theme.background.ignoresSafeArea())
            .environment(\.browseInteractionReady, launchFinished)
            #if DEBUG
            .task { await MangaSiteCheckPreview.run() }
            #endif
    }
    @MainActor private func revealLaunchWhenReady() async {
        guard !launchFinished else { return }
        if skipsLaunch { launchRevealing = true; launchFinished = true; return }
        // Start after the splash mounts. Store initialization must not consume
        // the fade's time budget before there is even a visible logo frame.
        let started = ProcessInfo.processInfo.systemUptime
        while !Task.isCancelled {
            let restored = !store.restoring && !mangaBaka.restoring && !mangaReading.loading && !mangaSourceLinks.loading
            let showsReady = !store.loadingLibrary || store.savedAt != nil
            let booksReady = !mangaBaka.loadingLibrary || !mangaBaka.library.isEmpty
            let week = ScheduleWeek(containing: ScheduleClock.now, firstWeekday: 1)
            let weekReady = !weeklySchedule.snapshot(in: week.window).loading
            if StartupPresentation.shouldReveal(elapsed: ProcessInfo.processInfo.systemUptime - started,
                localReady: restored, contentReady: launchContentReady && showsReady && booksReady && weekReady) {
                let remaining = max(0, StartupPresentation.maximumDuration - (ProcessInfo.processInfo.systemUptime - started))
                withAnimation(.easeInOut(duration: min(StartupPresentation.revealDuration(reduceMotion: reduceMotion), remaining)),
                              completionCriteria: .removed) {
                    launchRevealing = true
                } completion: {
                    launchFinished = true
                }
                return
            }
            let remaining = max(0.001, StartupPresentation.maximumDuration - (ProcessInfo.processInfo.systemUptime - started))
            do { try await Task.sleep(for: .seconds(min(0.05, remaining))) } catch { return }
        }
    }
    @MainActor private func warmLaunchContent() async {
        guard !firstRun.showOnLaunch else { return }
        async let home: Void = warmHomeContent()
        async let explore: Void = warmExploreContent()
        _ = await (home, explore)
    }
    @MainActor private func warmHomeContent() async {
        let preferences = HomePreferences(saved: UserDefaults.standard.string(forKey: HomePreferences.storageKey) ?? "")
        async let news: Void = warmLaunchNews(enabled: preferences.visible.contains(.news))
        async let community: Void = warmLaunchCommunity(enabled: preferences.visible.contains(.community))
        _ = await (news, community)
    }
    @MainActor private func warmLaunchNews(enabled: Bool) async {
        guard enabled else { return }
        _ = try? await store.news.snapshot()
    }
    @MainActor private func warmLaunchCommunity(enabled: Bool) async {
        guard enabled, CommunityDestination(preference: UserDefaults.standard.string(forKey: CommunityDestination.storageKey) ?? "") == .aniList,
              let season = try? await store.homeCatalog.season(.current(), includeAdult: store.includeAdult), !Task.isCancelled else { return }
        _ = try? await store.homeCommunity.feed(mediaIDs: season.value.filter { store.isVisible($0) }.map(\.id), includeAdult: store.includeAdult)
    }
    @MainActor private func warmExploreContent() async {
        let preferences = ExplorePreferences(surface: .animePage, saved: UserDefaults.standard.string(forKey: ExploreSurface.animePage.storageKey) ?? "")
        let selection = SeasonSelection.current(), adult = store.includeAdult
        // Read the saved catalogs while the logo shows: Anime Explore draws its
        // remembered catalog on its first frame, and Manga Explore its saved rows.
        let saved = await store.exploreCache.load(selection, includeAdult: adult)
        await store.readingExplore.restoreCached(api: mangaBaka.api, contentFilter: store.mangaBakaContent)
        guard preferences.visible.contains(.catalog(.spotlight)) else { return }
        let response: ExploreResponse
        if let saved { response = saved.response }
        else {
            guard let fresh = try? await store.aniList.explore(selection, includeAdult: adult), !Task.isCancelled else { return }
            await store.exploreCache.save(ExploreSnapshot(response: fresh, selection: selection, includeAdult: adult))
            response = fresh
        }
        var seen = Set<Int>()
        let lineup = Array(((response.trending.media ?? []) + (response.seasonal.media ?? []) + (response.upcoming.media ?? [])).filter {
            store.isVisible($0) && seen.insert($0.id).inserted && discoveryFilters.includes($0, dubs: store.exploreDubs, library: store)
        }.prefix(2))
        let artworkPreferences = SeriesArtworkPreferences(
            banner: UserDefaults.standard.bool(forKey: SeriesArtworkPreferences.bannerKey),
            poster: UserDefaults.standard.bool(forKey: SeriesArtworkPreferences.posterKey))
        let api = store.seriesArtwork
        await withTaskGroup(of: Void.self) { group in
            for item in lineup {
                group.addTask {
                    let artwork = await api.spotlightArtwork(for: item)
                    async let logo: Void = Self.warmLaunchImage(artwork.logo, pixels: 1024)
                    async let poster: Void = Self.warmLaunchImage(artworkPreferences.spotlightURL(artwork: artwork, anime: item, landscape: false), pixels: 2560)
                    async let backdrop: Void = Self.warmLaunchImage(artworkPreferences.spotlightURL(artwork: artwork, anime: item, landscape: true), pixels: 2560)
                    _ = await (logo, poster, backdrop)
                }
            }
        }
    }
    private static func warmLaunchImage(_ url: URL?, pixels: Int) async {
        guard let url, !Task.isCancelled else { return }
        _ = try? await ArtworkPipeline.shared.image(at: url, pixels: pixels)
    }
    private var artworkPreview: Bool {
        #if DEBUG
        ProcessInfo.processInfo.arguments.contains("--ui-phase3-artwork-preview")
        #else
        false
        #endif
    }
    @ViewBuilder private var root: some View {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("--ui-open-reader") { ReaderLaunchPreview() }
        else if artworkPreview { ArtworkPerformancePreview() }
        else if firstRun.showOnLaunch { FirstRunSetupView { firstRun.finish() } }
        else { AppTabs() }
        #else
        if firstRun.showOnLaunch { FirstRunSetupView { firstRun.finish() } }
        else { AppTabs() }
        #endif
    }
}

struct AnimeRoute: Identifiable, Hashable {
    let id: Int
    var preview: Anime? = nil
    static func == (lhs: Self, rhs: Self) -> Bool { lhs.id == rhs.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}
struct AnimeVisualsRoute: Hashable { let anime: Anime? }
struct MangaSearchRoute: Hashable {
    let id = UUID()
    /// Every name to offer, in the order to try them.
    let options: [SeriesTitleOption]
    let linkingTo: MangaSourceLinkTarget?
    /// The series this search is for, when it came from a series page: results
    /// can then be compared with it, linked to it or replace its source.
    let origin: MangaTitleReference?
    init(options: [SeriesTitleOption], linkingTo: MangaSourceLinkTarget? = nil, origin: MangaTitleReference? = nil) {
        self.options = options; self.linkingTo = linkingTo; self.origin = origin
    }
    init(titles: [String], linkingTo: MangaSourceLinkTarget? = nil, origin: MangaTitleReference? = nil) {
        self.init(options: titles.first.map { SeriesTitleOptions.make(title: $0, known: Array(titles.dropFirst())) } ?? [],
                  linkingTo: linkingTo, origin: origin)
    }
    /// Finding a source for a MangaBaka series, with all its catalog names.
    init(series: MangaBakaSeries, linkingTo: MangaSourceLinkTarget? = nil, origin: MangaTitleReference? = nil) {
        self.init(options: SeriesTitleOptions.make(title: series.displayTitle, series: series), linkingTo: linkingTo, origin: origin)
    }
    static func == (left: Self, right: Self) -> Bool { left.id == right.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}
struct LinkedMangaRoute: Hashable {
    let id = UUID()
    let link: MangaSourceLink
    static func == (lhs: Self, rhs: Self) -> Bool { lhs.id == rhs.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}
struct DiscoveryRoute: Hashable {
    let category: DiscoveryCategory
    var selection = SeasonSelection.current()
    var titleOverride: String? = nil
    var genre: String? = nil
    var formats: [String] = []
    var shortcutID: UUID? = nil
    var initialQuery = ""
    /// The whole anime catalog, to search and filter.
    static let search = DiscoveryRoute(category: .trending, titleOverride: L("Anime search"))
}

struct SupplementaryDestination: Identifiable {
    enum Kind { case schedule, library, tab(AppTab), search }
    let id = UUID()
    let kind: Kind
}

enum ScheduleLanding: String, Hashable { case airing, weekly }
struct ScheduleHomeRoute: Hashable {
    let day: Date
    let id = UUID()
    var page: ScheduleLanding = .weekly
}
enum HomeDestination: Hashable {
    case schedule(ScheduleHomeRoute)
    case news(NewsCollection)
    case readingHistory
}

@MainActor
final class TabNavigationState: ObservableObject {
    @Published var path = NavigationPath()
    @Published var detailPath = NavigationPath()
    @Published var animeID: Int?
    private(set) var animePreview: Anime?
    @Published var column: NavigationSplitViewColumn = .sidebar
    @Published var visibility: NavigationSplitViewVisibility = .all

    func open(_ id: Int, preview: Anime? = nil) {
        animePreview = preview
        detailPath = NavigationPath(); animeID = id; column = .detail
    }
}

/// Selection has its own narrow publisher. Routing consumers elsewhere in the
/// app should not rebuild entire catalogs whenever the user taps the dock.
@MainActor
final class AppTabSelection: ObservableObject {
    @Published private(set) var value: AppTab = .home
    func select(_ value: AppTab) {
        guard self.value != value else { return }
        self.value = value
    }
}
struct AppTabSelectionReader<Content: View>: View {
    @ObservedObject var selection: AppTabSelection
    @ViewBuilder let content: () -> Content
    var body: some View { let _ = selection.value; content() }
}

/// Tabs, their stacks and the pages that switch tabs on purpose. A page opened
/// from another page goes through `StackNavigator` instead, which keeps Back.
@MainActor
final class AppNavigationStore: ObservableObject {
    let settings = SettingsPresentationState()
    var settingsPresented: Bool { settings.isPresented }
    let tabSelection = AppTabSelection()
    var selectedTab: AppTab {
        get { tabSelection.value }
        set { tabSelection.select(newValue) }
    }
    /// Goes up when Home is tapped four times quickly.
    @Published private(set) var quickHomeTaps = 0
    private var homeTaps = QuickTaps(4)
    /// The tabs a person taps, also when that tab is open already.
    var tapped: Binding<AppTab> {
        Binding(get: { self.selectedTab }, set: { self.noteTap($0); self.selectedTab = $0 })
    }
    func noteTap(_ tab: AppTab) {
        guard tab == .home else { homeTaps.reset(); return }
        if homeTaps.tap(at: ProcessInfo.processInfo.systemUptime) { quickHomeTaps += 1 }
    }
    @Published private(set) var tabPreferences = AppTabPreferences(saved: UserDefaults.standard.string(forKey: AppTabPreferences.storageKey))
    @Published var supplementary: SupplementaryDestination?
    func open(_ tab: AppTab) {
        if tab == .schedule { openSchedule(); return }
        if tab == .news { openNews(); return }
        if tab == .manga { openReading(); return }
        if tabPreferences.visible.contains(tab) { selectedTab = tab }
        else { supplementary = .init(kind: .tab(tab)) }
    }
    func openSearch() { supplementary = .init(kind: .search) }
    func applyTabPreferences() {
        let value = AppTabPreferences(saved: UserDefaults.standard.string(forKey: AppTabPreferences.storageKey))
        selectedTab = value.selection(for: selectedTab)
        if tabPreferences != value { tabPreferences = value }
    }
    func openSchedule(on day: Date? = nil, page: ScheduleLanding = .weekly) {
        openHomeDestination(HomeDestination.schedule(ScheduleHomeRoute(day: day ?? ScheduleClock.now, page: page)))
    }
    func openNews(_ collection: NewsCollection = .latest) { openHomeDestination(HomeDestination.news(collection)) }
    func openReadingHistory() { openHomeDestination(HomeDestination.readingHistory) }
    /// The series of a reminder that was tapped, with Home behind it.
    func openAnime(_ id: Int) { openHomeDestination(AnimeRoute(id: id)) }
    private func openHomeDestination(_ destination: some Hashable) {
        // Explicit feature links get a normal Back path within Home. Calls
        // from another tab start fresh instead of reviving an unrelated detail.
        if selectedTab != .home || supplementary != nil { home.path = NavigationPath() }
        supplementary = nil
        home.animeID = nil; home.detailPath = NavigationPath()
        home.path.append(destination)
        selectedTab = .home
    }
    @Published private(set) var tabletLayout = TabletLayout.current(.standard)
    /// Goes up when the other device's view was chosen: every page is built anew.
    @Published private(set) var viewChanges = 0
    let explore = TabNavigationState()
    let home = TabNavigationState()
    let schedule = TabNavigationState()
    let library = TabNavigationState()
    /// What My Library is showing, kept while other tabs are open.
    let libraryPage = LibraryPageState()
    let news = TabNavigationState()
    let downloads = TabNavigationState()
    var manga: TabNavigationState { explore } // Compatibility for older reading routes.

    /// My Library's Saved section: series saved on this device from installed sources.
    func openSavedSeries() {
        UserDefaults.standard.set(LibrarySection.saved.rawValue, forKey: LibrarySection.storageKey)
        library.path = NavigationPath(); library.detailPath = NavigationPath()
        library.animeID = nil; library.column = .sidebar; library.visibility = .all
        if tabPreferences.visible.contains(.library) { supplementary = nil; selectedTab = .library }
        else if case .library? = supplementary?.kind { return }
        else { supplementary = .init(kind: .library) }
    }
    func openAccountLibrary(_ account: TrackingAccount) {
        UserDefaults.standard.set(account.rawValue, forKey: TrackingAccount.storageKey)
        UserDefaults.standard.set(account.librarySection, forKey: "library.mediaSection")
        library.path = NavigationPath(); library.detailPath = NavigationPath()
        library.animeID = nil; library.column = .sidebar; library.visibility = .all
        if tabPreferences.visible.contains(.library) { selectedTab = .library }
        else if case .library? = supplementary?.kind { return }
        else { supplementary = .init(kind: .library) }
    }

    /// Apply on settings dismissal so changing topology cannot tear down its
    /// presenting sheet while the user is still editing preferences.
    func applyLayoutPreference() {
        let value = TabletLayout.current(.standard), otherView = PhoneDesign.refresh()
        guard value != tabletLayout || otherView else { return }
        for state in [home, explore, schedule, library, news, downloads] {
            state.path = NavigationPath(); state.detailPath = NavigationPath()
            state.animeID = nil; state.column = .sidebar; state.visibility = .all
        }
        tabletLayout = value
        if otherView { ExploreSurface.startPages(); libraryPage.endSearch(); viewChanges += 1 }
    }

    func state(for tab: AppTab) -> TabNavigationState {
        switch tab {
        case .home: return home
        case .explore: return explore
        case .schedule: return schedule
        case .library: return library
        case .news: return news
        case .downloads: return downloads
        case .manga: return explore
        }
    }

    private func prepareReading() {
        UserDefaults.standard.set("written", forKey: "app.mediaSection")
        explore.path = NavigationPath(); explore.detailPath = NavigationPath()
        explore.animeID = nil; explore.column = .sidebar; explore.visibility = .all
    }
    func openReading() {
        prepareReading()
        if tabPreferences.visible.contains(.explore) { supplementary = nil; selectedTab = .explore }
        else { supplementary = .init(kind: .tab(.explore)) }
    }
}

/// Four quick taps on Home hide everything 18+, and four more bring it back.
/// The note says only "Hidden" or "Shown": someone else may be looking.
private struct AdultContentTaps: ViewModifier {
    let taps: Int
    @EnvironmentObject private var store: AppStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown: Bool?
    /// Tests need longer to see the note.
    private static let pause = ProcessInfo.processInfo.arguments.contains("--ui-adult-content") ? 8 : 1.6
    func body(content: Content) -> some View {
        content.overlay(alignment: .top) {
            if let shown {
                Label(shown ? "Shown" : "Hidden", systemImage: shown ? "eye" : "eye.slash").font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 16).frame(minHeight: 40).background(.regularMaterial, in: Capsule()).padding(.top, 8)
                    .transition(.opacity).allowsHitTesting(false)
                    .accessibilityElement(children: .ignore).accessibilityLabel(shown ? "Shown" : "Hidden").accessibilityIdentifier("adult-content-note")
            }
        }
        .onChange(of: taps) { _, _ in
            guard let now = store.flipAdultContent() else { return }
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            UIAccessibility.post(notification: .announcement, argument: now ? L("Shown") : L("Hidden"))
            withAnimation(AppMotion.content(reduceMotion)) { shown = now }
        }
        .task(id: shown) {
            guard shown != nil, (try? await Task.sleep(for: .seconds(Self.pause))) != nil else { return }
            withAnimation(AppMotion.content(reduceMotion)) { shown = nil }
        }
    }
}

struct AppTabs: View {
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var navigation: AppNavigationStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @StateObject private var dock = CompanionDockPresentation()
    @State private var loadedLayout = false
    @AppStorage("app.mediaSection") private var mediaSection = "anime"
    @AppStorage("library.mediaSection") private var librarySection = LibrarySection.anime.rawValue
    @State private var sidebarSettings = false
    /// Folded, the sidebar keeps its icons, so every area stays one tap away.
    @AppStorage("navigation.sidebarFolded.v1") private var sidebarFolded = false
    @Environment(\.horizontalSizeClass) private var sizeClass
    var body: some View {
        AppTabSelectionReader(selection: navigation.tabSelection) { tabs }.task {
            guard !loadedLayout else { return }
            loadedLayout = true
            #if DEBUG
            if ProcessInfo.processInfo.arguments.contains(where: { $0.hasPrefix("--ui-") }) {
                navigation.selectedTab = ProcessInfo.processInfo.arguments.contains("--ui-redesign-preview") ? .home : .explore
            }
            if ProcessInfo.processInfo.arguments.contains("--ui-reset-content-preferences") {
                var hidden: Set<AppTab> = ProcessInfo.processInfo.arguments.contains("--ui-customization-preview") ? [.manga, .downloads] : [.downloads]
                if ProcessInfo.processInfo.arguments.contains("--ui-account-hidden-library") { hidden.insert(.library) }
                if !ProcessInfo.processInfo.arguments.contains("--ui-redesign-preview") { hidden.insert(.home) }
                UserDefaults.standard.removeObject(forKey: TrackingAccount.storageKey)
                for page in SeriesDetailPage.allCases { UserDefaults.standard.removeObject(forKey: page.storageKey) }
                for surface in ExploreSurface.allCases { UserDefaults.standard.removeObject(forKey: surface.storageKey) }
                if PerformancePreview.seedFeeds { for feed in DiscoveryFeedActions.feeds.items { DiscoveryFeedPins.setExplore(feed.id, true) } }
                if ProcessInfo.processInfo.arguments.contains("--ui-countdown-first") {
                    for surface in [ExploreSurface.anime, .phoneAnime] {
                        var value = ExplorePreferences(surface: surface)
                        for _ in value.order { value.move(ExploreBlock([.widget(.seasonCountdown)]), by: -1, feeds: []) }
                        UserDefaults.standard.set(value.saved, forKey: surface.storageKey)
                    }
                }
                UserDefaults.standard.removeObject(forKey: AnimeEpisodeFilter.storageKey)
                UserDefaults.standard.removeObject(forKey: RecentSearches.storageKey)
                var preferences = ProcessInfo.processInfo.arguments.contains("--ui-redesign-preview") ? AppTabPreferences() : AppTabPreferences(hidden: hidden)
                if ProcessInfo.processInfo.arguments.contains("--ui-account-hidden-library") { preferences.setVisible(.library, false) }
                if DesignTourPreview.active { preferences.setVisible(.downloads, true) }
                UserDefaults.standard.set(preferences.saved, forKey: AppTabPreferences.storageKey)
                UserDefaults.standard.set("anime", forKey: "library.mediaSection")
                UserDefaults.standard.set("anime", forKey: "app.mediaSection")
                // Each test starts from every page's default Grid or List and titles per row.
                for collection in SeriesCollection.allCases {
                    var keys = [collection.layoutKey, collection.columnsKey(regular: false), collection.columnsKey(regular: true)]
                    keys += [collection.legacyLayoutKey, collection.legacyColumnsKey(regular: false), collection.legacyColumnsKey(regular: true)].compactMap { $0 }
                    for key in keys { UserDefaults.standard.removeObject(forKey: key) }
                }
            } else if !LibraryCustomizationPreview.active && !ProcessInfo.processInfo.arguments.contains("--ui-onboarding-preview") && (MangaReaderPreview.active || ProcessInfo.processInfo.arguments.contains("--ui-phase2-preview")) {
                UserDefaults.standard.set(AppTabPreferences(hidden: [.home, .downloads]).saved, forKey: AppTabPreferences.storageKey)
                UserDefaults.standard.set("anime", forKey: "library.mediaSection")
            }
            // The anime library preview is about AniList's list: open My Library
            // on Anime whatever an earlier test left selected.
            if ProcessInfo.processInfo.arguments.contains("--ui-library-preview") && !LibraryCustomizationPreview.active {
                UserDefaults.standard.set(LibrarySection.anime.rawValue, forKey: LibrarySection.storageKey)
            }
            #endif
            navigation.applyLayoutPreference(); ExploreSurface.startPages(); navigation.applyTabPreferences()
        }
    }
    private var tabs: some View {
        navigationSurface.modifier(AdultContentTaps(taps: navigation.quickHomeTaps)).modifier(AppSettingsPresenter(presentation: navigation.settings, enabled: navigation.supplementary == nil))
            .sheet(item: $navigation.supplementary) { destination in
            AppNavigationStack {
                supplementary(destination.kind)
                    .environment(\.animeSplitPresentation, false)
                    .environment(\.closePage, { navigation.supplementary = nil })
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { navigation.supplementary = nil } } }
            }.environment(\.companionDockPresentation, nil)
                .modifier(AppSettingsPresenter(presentation: navigation.settings))
        }.onChange(of: navigation.selectedTab) { _, tab in
            guard navigation.tabPreferences.visible.contains(tab) else {
                navigation.selectedTab = navigation.tabPreferences.selection(for: tab); return
            }
            if tab == .schedule {
                navigation.schedule.path = NavigationPath()
                navigation.schedule.animeID = nil
                navigation.schedule.detailPath = NavigationPath()
                navigation.schedule.column = .sidebar
                navigation.schedule.visibility = .all
            }
        }
    }
    @ViewBuilder private var navigationSurface: some View {
        // Nothing here may depend on the room there is: a keyboard changes it, and
        // on iOS 26 that built every tab again, under a sheet that was open.
        Group {
            if PhoneDesign.wide && navigation.tabletLayout == .sidebar && sizeClass != .compact { sidebar }
            else { destinationTabs(showDock: true).enlargedPhoneView() }
        }.id(navigation.viewChanges).frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    @ViewBuilder private func destinationTabs(showDock: Bool) -> some View {
        if #available(iOS 26.0, *), showDock {
            CompanionNativeTabs(presentation: dock, tabs: navigation.tabPreferences.visible,
                                selection: navigation.tapped, reduceMotion: reduceMotion,
                                contentKey: { PhoneDesign.wide ? paneLayout($0).rawValue : "phone" }) { tab in
                pane(tab)
            }.ignoresSafeArea()
        } else {
            nativeTabs(showsBar: showDock).toolbarBackground(.ultraThinMaterial, for: .tabBar)
        }
    }
    private func nativeTabs(showsBar: Bool) -> some View {
        TabView(selection: navigation.tapped) {
            ForEach(navigation.tabPreferences.visible) { tab in
                pane(tab)
                    .environment(\.companionDockTab, tab)
                    .background(CompanionDockScrollToTopBridge(reduceMotion: reduceMotion))
                    .modifier(TabBarHidden(hidden: !showsBar))
                    .tabItem { Label(tab.title, systemImage: tab.symbol) }.tag(tab)
            }
        }
    }
    /// The iPad sidebar beside the tabs. Not a NavigationSplitView: around a
    /// TabView it empties the stack of each tab being left, which closed the
    /// search or page the person had open there.
    private var sidebar: some View {
        HStack(spacing: 0) {
            AppNavigationStack { sidebarList }
                .frame(width: sidebarFolded ? 84 : 260)
            Divider().ignoresSafeArea()
            destinationTabs(showDock: false).frame(maxWidth: .infinity)
        }
        .appSettingsSheet(isPresented: $sidebarSettings)
    }
    private var sidebarList: some View {
        List {
            Section {
                ForEach(navigation.tabPreferences.visible) { tab in
                    let selected = navigation.selectedTab == tab
                    sidebarRow(tab.title, tab.symbol, selected: selected) { navigation.noteTap(tab); navigation.open(tab) }
                        .listRowBackground(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(selected ? Theme.accent.opacity(0.14) : .clear))
                        .accessibilityAddTraits(selected ? .isSelected : [])
                        .accessibilityIdentifier("sidebar-tab-" + tab.rawValue)
                }
            } header: { if !sidebarFolded { Text("Your world") } }
            if !navigation.tabPreferences.hidden.isEmpty && !sidebarFolded {
                DisclosureGroup("More") {
                    ForEach(navigation.tabPreferences.order.filter { navigation.tabPreferences.hidden.contains($0) }) { tab in
                        Button { navigation.open(tab) } label: { Label(tab.title, systemImage: tab.symbol) }
                    }
                }
            }
            Section {
                sidebarRow(L("Search all stories"), "magnifyingglass") { navigation.openSearch() }
                sidebarRow(L("Settings"), "gearshape") { sidebarSettings = true }
            }
        }.listStyle(.sidebar).navigationTitle(sidebarFolded ? "" : "AniNext").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { withAnimation(reduceMotion ? nil : .snappy(duration: 0.25)) { sidebarFolded.toggle() } } label: { Image(systemName: "sidebar.leading") }
                        .accessibilityLabel(sidebarFolded ? "Show sidebar names" : "Fold sidebar").accessibilityIdentifier("ToggleSidebar")
                }
            }
            .accessibilityIdentifier("companion-sidebar")
    }
    private func sidebarRow(_ title: String, _ symbol: String, selected: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Group {
                if sidebarFolded { Image(systemName: symbol).frame(maxWidth: .infinity) }
                else { Label(title, systemImage: symbol).frame(maxWidth: .infinity, alignment: .leading) }
            }
            .fontWeight(selected ? .semibold : .regular)
            .foregroundStyle(selected ? Theme.accent : Color.primary)
            .frame(minHeight: 28).contentShape(Rectangle())
        }.accessibilityLabel(title)
    }
    private func paneLayout(_ tab: AppTab) -> TabletLayout {
        switch tab {
        case .explore: return mediaSection != "written" ? navigation.tabletLayout : .fullWidth
        case .library: return LibrarySection(saved: librarySection) == .anime ? navigation.tabletLayout : .fullWidth
        case .schedule: return navigation.tabletLayout
        default: return .fullWidth
        }
    }
    @ViewBuilder private func pane(_ tab: AppTab) -> some View {
        switch tab {
        case .home: AnimeTabPane(state: navigation.home, layout: .fullWidth) { HomeView() }
        case .explore:
            AnimeTabPane(state: navigation.explore, layout: paneLayout(tab)) { MediaExploreView() }
        case .library:
            AnimeTabPane(state: navigation.library, layout: paneLayout(tab)) { MediaLibraryView() }
        case .manga: AnimeTabPane(state: navigation.explore, layout: .fullWidth) { MediaExploreView() }
        case .schedule: AnimeTabPane(state: navigation.schedule, layout: navigation.tabletLayout) { ScheduleView() }
        case .downloads: AnimeTabPane(state: navigation.downloads, layout: .fullWidth) { DownloadsView() }
        case .news: AnimeTabPane(state: navigation.news, layout: .fullWidth) { NewsView() }
        }
    }
    @ViewBuilder private func supplementary(_ kind: SupplementaryDestination.Kind) -> some View {
        switch kind {
        case .schedule: ScheduleView()
        case .library: MediaLibraryView()
        case .search: UnifiedExploreSearchView()
        case .tab(let tab):
            switch tab {
            case .home: HomeView()
            case .explore: MediaExploreView()
            case .library: MediaLibraryView()
            case .manga: MediaExploreView()
            case .schedule: ScheduleView()
            case .downloads: DownloadsView()
            case .news: NewsView()
            }
        }
    }

}

/// The video on the TV, the news being read and the website being checked: right above the
/// tab bar, the series pages' own bar or My Library's bar, and at the very bottom of a page with none.
private struct FloatingWebsiteCheck: View {
    @EnvironmentObject private var playback: PlaybackStore
    @ObservedObject private var libraryBar = LibraryBarPresence.shared
    @ObservedObject private var place = BottomPlace.shared
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        GeometryReader { geometry in
            // On an iPad it stays out of the middle, at the right.
            let wide = geometry.size.width >= 700
            VStack(alignment: wide ? .trailing : .center, spacing: 8) { WebsiteCheckPill(); NewsListeningBar(); TVPlayingBar(tv: playback.tv, wide: wide) }
                .frame(maxWidth: wide ? 460 : .infinity, alignment: wide ? .trailing : .center)
                .padding(.leading, wide ? 0 : place.corner.map { $0.width + 18 } ?? 0).padding(.trailing, wide ? 6 : 0)
                .padding(.bottom, lift(geometry))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: wide ? .bottomTrailing : .bottom)
        }.ignoresSafeArea(.keyboard)
            .animation(AppMotion.content(reduceMotion), value: libraryBar.shown)
            .animation(AppMotion.content(reduceMotion), value: place.page).animation(AppMotion.content(reduceMotion), value: place.corner)
    }
    /// How far above the bottom of the safe area.
    private func lift(_ geometry: GeometryProxy) -> CGFloat {
        // In one row with the page's button, which can be lower than that.
        if let corner = place.corner { return geometry.frame(in: .global).maxY - corner.end }
        let base: CGFloat
        switch place.page {
        case .tabs: base = tabsAreBelow ? 56 : 8
        case .empty: base = 8
        case .bar: base = 74
        }
        return base + (libraryBar.shown ? 64 : 0)
    }
    /// An iPad has its tabs at the top, unless the window is narrow or it shows the iPhone's pages.
    private var tabsAreBelow: Bool {
        if !PhoneDesign.onTablet || PhoneDesign.enlarged || sizeClass == .compact { return true }
        if #available(iOS 18.0, *) { return false } else { return true }
    }
}

/// Leaves the tab bar to each page unless the sidebar replaces it.
private struct TabBarHidden: ViewModifier {
    let hidden: Bool
    func body(content: Content) -> some View {
        if hidden { content.toolbar(.hidden, for: .tabBar) } else { content }
    }
}

private struct AnimeTabPane<Content: View>: View {
    @Environment(\.horizontalSizeClass) private var sizeClass
    @ObservedObject var state: TabNavigationState
    let layout: TabletLayout
    let content: Content
    init(state: TabNavigationState, layout: TabletLayout, @ViewBuilder content: () -> Content) {
        self.state = state; self.layout = layout; self.content = content()
    }
    private var usesSplit: Bool { PhoneDesign.wide && layout == .sideBySide }
    @ViewBuilder
    var body: some View {
        if usesSplit {
            GeometryReader { geometry in
                split(browseWidth: TabletLayout.browseWidth(windowWidth: geometry.size.width))
            }.environment(\.animeSplitPresentation, true)
        } else {
            AppNavigationStack(path: $state.path) { content }
                .environment(\.animeSplitPresentation, false)
        }
    }
    private func backToBrowsing() {
        state.detailPath = NavigationPath(); state.animeID = nil; state.column = .sidebar; state.visibility = .all
    }
    private func split(browseWidth: Double) -> some View {
        NavigationSplitView(columnVisibility: $state.visibility, preferredCompactColumn: $state.column) {
            AppNavigationStack(path: $state.path) { content }
                .navigationSplitViewColumnWidth(min: 480, ideal: browseWidth, max: 820)
        } detail: {
            AppNavigationStack(path: $state.detailPath, rootBack: state.animeID == nil ? nil : backToBrowsing) {
                Group {
                    if let id = state.animeID {
                        AnimeDetailView(mediaID: id, preview: state.animePreview).id(id)
                            .navigationBarBackButtonHidden(sizeClass == .regular)
                            .toolbar {
                                if sizeClass == .regular {
                                    ToolbarItem(placement: .topBarLeading) {
                                        Button {
                                            backToBrowsing()
                                        } label: { Label("Browse", systemImage: "chevron.left") }
                                            .accessibilityLabel("Back to browsing").accessibilityIdentifier("back-to-browsing")
                                    }
                                }
                            }
                    }
                    else {
                        ContentUnavailableView("Choose an anime", systemImage: "play.rectangle",
                            description: Text("Browse a title to see its episodes, English dub information and tracking here."))
                            .accessibilityIdentifier("anime-detail-placeholder")
                    }
                }
            }.environment(\.animeDetailContext, true)
        }.navigationSplitViewStyle(.balanced)
    }
}

private struct AnimeDetailContextKey: EnvironmentKey { static let defaultValue = false }
private struct AnimeSplitPresentationKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    var animeSplitPresentation: Bool {
        get { self[AnimeSplitPresentationKey.self] }
        set { self[AnimeSplitPresentationKey.self] = newValue }
    }
    var animeDetailContext: Bool {
        get { self[AnimeDetailContextKey.self] }
        set { self[AnimeDetailContextKey.self] = newValue }
    }
}

/// Browse links select the split detail; related titles retain native detail
/// stack history. Both paths use the same destination on phone and tablet.
struct AnimeLink<Content: View>: View {
    @EnvironmentObject private var navigation: AppNavigationStore
    @Environment(\.animeDetailContext) private var inDetail
    @Environment(\.animeSplitPresentation) private var usesSplit
    let id: Int
    let content: Content
    let preview: Anime?
    init(id: Int, preview: Anime? = nil, @ViewBuilder label: () -> Content) {
        self.id = id; self.preview = preview; content = label()
    }
    var body: some View {
        if inDetail || !usesSplit { NavigationLink(value: AnimeRoute(id: id, preview: preview)) { content } }
        else { Button { navigation.state(for: navigation.selectedTab).open(id, preview: preview) } label: { content } }
    }
}

struct AnimeNavigation: ViewModifier {
    func body(content: Content) -> some View {
        content.navigationDestination(for: AnimeRoute.self) {
            AnimeDetailView(mediaID: $0.id, preview: $0.preview).id($0.id).environment(\.animeDetailContext, true).toolbar(.visible, for: .navigationBar)
        }
            .navigationDestination(for: RelatedMangaBakaRoute.self) { route in
                RelatedMangaBakaView(media: route.media).id(route.media.id)
                    .environment(\.animeDetailContext, true).toolbar(.visible, for: .navigationBar)
            }
            .navigationDestination(for: AnimeVisualsRoute.self) { route in
                AnimeVisualsView(anime: route.anime).id(route.anime?.id ?? 0)
            }
            .navigationDestination(for: DiscoveryRoute.self) { route in
                DiscoveryBrowseView(category: route.category, selection: route.selection, titleOverride: route.titleOverride, initialGenre: route.genre, initialFormats: route.formats, initialQuery: route.initialQuery)
                    // Replacing a path with the same destination type otherwise reuses its
                    // @State filters. Each genre tap must initialize a fresh result page;
                    // normal detail/back navigation keeps the same route and loaded pages.
                    .id(route)
                    .toolbar(.visible, for: .navigationBar)
            }
    }
}
extension View { func animeNavigation() -> some View { modifier(AnimeNavigation()) } }
