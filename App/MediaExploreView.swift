import SwiftUI
import AnimeCore

/// Explore: the anime catalog and the manga catalog, each with its own page.
/// The two share a tab, not identities or tracking credentials.
struct MediaExploreView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.colorScheme) private var scheme
    @EnvironmentObject private var preferences: AppStore
    @EnvironmentObject private var reading: MangaBakaStore
    @EnvironmentObject private var navigation: AppNavigationStore
    @AppStorage("app.mediaSection") private var mode = "anime"
    @AppStorage(ExplorePageColor.anime) private var animeColor = ""
    @AppStorage(ExplorePageColor.reading) private var readingColor = ""
    @AppStorage(HomePageColor.storageKey) private var takesColor = true
    @AppStorage(ReadingPageLook.storageKey) private var readingLook = ""
    @State private var visitedCatalogs = Set<String>()
    @State private var animePage = ExplorePageState()
    @State private var readingPage = ExplorePageState()
    @State private var customizing = false
    @State private var settings = false
    @State private var ratings = false
    /// Picked in the options, opened when they have closed.
    @State private var request: ExploreOptionsRequest?
    @State private var filters = false
    @State private var display = false
    private var written: Bool { mode == "written" }
    private var phoneReading: Bool { PhoneDesign.phoneReading(readingLook) }

    var body: some View {
        catalogs
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.background.ignoresSafeArea())
        .task(id: preferences.mangaBakaContent.saved, priority: .utility) {
            do { try await Task.sleep(for: .milliseconds(700)) } catch { return }
            await preferences.readingExplore.load(api: reading.api, contentFilter: preferences.mangaBakaContent)
        }
        .appSettingsSheet(isPresented: $settings)
        .sheet(isPresented: $customizing, onDismiss: optionsClosed) {
            AppNavigationStack {
                ExploreCustomizationView(surface: written ? .readingPage : .animePage) { request = $0; customizing = false }
                    // Page style changes which page this is about while it is open.
                    .id(written ? ExploreSurface.readingPage : .animePage)
            }.presentationDragIndicator(.visible).presentationCornerRadius(32)
        }
        .sheet(isPresented: $ratings) {
            AppNavigationStack { MangaBakaContentSettingsView().toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { ratings = false } } } }
        }
    }

    /// Once visited, both pages stay as they are, with their place kept.
    private var catalogs: some View {
        let page = written ? readingPage : animePage
        let fill = (written ? phoneReading : PhoneDesign.isOn) && !page.hasPicture ? Theme.background : ExplorePageColor.fill(page.accent, remembered: written ? readingColor : animeColor, takesColor: takesColor, dark: scheme == .dark)
        return GeometryReader { geometry in
            let viewport = SpotlightViewport(geometry)
            ZStack {
                if !written || visitedCatalogs.contains("anime") {
                    ExploreView(viewport: viewport, page: $animePage, showDisplay: $display, showDubFilters: $filters) { customizing = true }
                        .opacity(written ? 0 : 1).allowsHitTesting(!written).accessibilityHidden(written)
                        .environment(\.scenePhase, written ? .inactive : scenePhase)
                }
                if written || visitedCatalogs.contains("written") {
                    MangaBakaExploreView(viewport: viewport, page: $readingPage) { customizing = true }
                        .opacity(written ? 1 : 0).allowsHitTesting(written).accessibilityHidden(!written)
                        .environment(\.scenePhase, written ? scenePhase : .inactive)
                }
            }.animation(AppMotion.catalogSwitch(reduceMotion), value: mode)
        }
        .onAppear { visitedCatalogs.insert(mode) }
        .onChange(of: mode) { _, value in visitedCatalogs.insert(value) }
        .overlay(alignment: .top) {
            HeaderPlaceReader(place: page.header) { passed in
                SpotlightHeader(onPicture: page.hasPicture && !passed, fill: fill) {
                    if PhoneDesign.isOn { PhoneExploreTabs(written: written, change: switchMedia) } else { ExploreCatalogSwitch(mode: mode, change: switchMedia) }
                } actions: {
                    Group {
                        // Each side searches its own catalog first. For anime that is the page with its filters.
                        if !written { NavigationLink(value: DiscoveryRoute.search) { SpotlightHeaderIcon(symbol: "magnifyingglass") } }
                        else { NavigationLink(value: ExploreSearchRoute(scope: .reading)) { SpotlightHeaderIcon(symbol: "magnifyingglass") } }
                    }.buttonStyle(.plain).accessibilityLabel("Search").accessibilityIdentifier(written ? "explore-search" : "unified-explore-search")
                    options
                }
            }
        }
        .navigationTitle("Explore").navigationBarTitleDisplayMode(.inline).toolbar(.hidden, for: .navigationBar)
    }
    /// Everything about the page that is showing, on one sheet.
    private var options: some View {
        Button { customizing = true } label: { SpotlightHeaderIcon(symbol: "slider.horizontal.3") }
            .buttonStyle(.plain).accessibilityLabel("Explore options").accessibilityIdentifier("explore-customize")
    }
    private func optionsClosed() {
        guard let request else { return }
        self.request = nil
        switch request {
        case .dubFilters: filters = true
        case .display: display = true
        case .ratings: ratings = true
        case .settings: settings = true
        }
    }
    private func switchMedia() {
        var transaction = Transaction(animation: nil); transaction.disablesAnimations = true
        withTransaction(transaction) {
            let state = navigation.explore
            state.path = NavigationPath(); state.detailPath = NavigationPath()
            state.animeID = nil; state.column = .sidebar; state.visibility = .all
        }
        let next = written ? "anime" : "written"
        // Mount the destination inside the same transaction as its opacity.
        // Once visited, both catalogs keep their model and scroll identity.
        withAnimation(AppMotion.catalogSwitch(reduceMotion)) {
            visitedCatalogs.insert(next)
            mode = next
        }
    }
}
