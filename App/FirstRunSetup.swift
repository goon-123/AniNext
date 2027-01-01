import SwiftUI
import UIKit
import AnimeCore

/// A version-independent first-launch marker. It is evaluated before any store
/// initializes so defaults written by AppStore on a brand-new install do not
/// accidentally classify that install as an existing one.
@MainActor
final class FirstRunSetupState: ObservableObject {
    static let lifecycleKey = "setup.lifecycle"
    static let stepKey = "setup.wizard.step"
    static let resultsKey = "setup.wizard.results"

    @Published private(set) var showOnLaunch: Bool

    init(showOnLaunch: Bool) { self.showOnLaunch = showOnLaunch }

    static func prepare(defaults: UserDefaults = .standard, arguments: [String] = ProcessInfo.processInfo.arguments) -> Bool {
        #if DEBUG
        // Feed and chapter list tests start from nothing saved; relaunching
        // without this flag checks that what they saved is still there.
        if arguments.contains("--ui-fresh-feeds-and-chapters") {
            for key in [DiscoveryFeeds.storageKey, ChapterListPreferences.storageKey, ChapterListPreferences.legacyNewestFirstKey,
                        EpisodeOrderPreferences.storageKey, EpisodeLayoutPreferences.styleKey, EpisodeLayoutPreferences.numbersKey,
                        HomePreferences.storageKey] {
                defaults.removeObject(forKey: key)
            }
        }
        if arguments.contains("--ui-seed-feeds") { PerformancePreview.seed() }
        if arguments.contains("--ui-persist-explore-cache") && arguments.contains("--ui-reset-content-preferences") {
            try? FileManager.default.removeItem(at: PerformancePreview.cacheDirectory())
        }
        if arguments.contains("--ui-onboarding-preview") {
            defaults.set("inProgress", forKey: lifecycleKey)
            defaults.set(0, forKey: stepKey)
            defaults.removeObject(forKey: resultsKey)
            for key in [SetupStep.storageKey, SetupStep.olderKey, SetupInterests.storageKey, SetupNeed.hiddenKey, SetupPlaybackRoute.storageKey, AppTabPreferences.storageKey] {
                defaults.removeObject(forKey: key)
            }
            defaults.set(false, forKey: "content.includeAdult")
            defaults.removeObject(forKey: MangaBakaContentFilter.storageKey)
            return true
        }
        // Keep existing UI snapshots and interaction tests at their normal entry point.
        if arguments.contains(where: { $0.hasPrefix("--ui-") }) { return false }
        #endif

        if let saved = defaults.string(forKey: lifecycleKey) {
            return saved == "inProgress"
        }

        // This release introduces the marker. Earlier builds already persisted
        // the immersive Explore preference when they first launched. Check it
        // (and other legacy keys) BEFORE AppStore's initializer can set it.
        let legacyKeys = [
            "explore.poster.immersive-v2",
            "app.mediaSection", "library.mediaSection",
            "content.includeAdult", "tracking.automaticallyComplete",
            "playback.enabled", "playback.audioFilter",
            "schedule.airing.layout", "library.layout",
            "torbox.files.sort"
        ]
        let existingInstallation = legacyKeys.contains { defaults.object(forKey: $0) != nil }
        defaults.set(existingInstallation ? "finished" : "inProgress", forKey: lifecycleKey)
        return !existingInstallation
    }

    func finish() {
        UserDefaults.standard.set("finished", forKey: Self.lifecycleKey)
        showOnLaunch = false
    }
}

/// One question on each page, and only the ones that matter for what someone picked.
/// Settings opens it again, from the first page or for one thing that is missing.
struct FirstRunSetupView: View {
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var mangaBaka: MangaBakaStore
    @EnvironmentObject private var sync: DeviceSyncStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let revisiting: Bool
    /// Set when Settings asks for one page only.
    let only: SetupStep?
    let onFinish: () -> Void
    @AppStorage(SetupInterests.storageKey) private var savedInterests = ""
    @State private var interests: SetupInterests
    @State private var step: SetupStep
    @State private var covers: [URL] = []
    /// A backup or another device brought everything back.
    @State private var restored = false
    private var busy: Bool { store.connecting || mangaBaka.connecting }

    init(revisiting: Bool = false, startingAt only: SetupStep? = nil, onFinish: @escaping () -> Void) {
        self.revisiting = revisiting; self.only = only; self.onFinish = onFinish
        let defaults = UserDefaults.standard
        _interests = State(initialValue: SetupInterests(saved: defaults.string(forKey: SetupInterests.storageKey)))
        _step = State(initialValue: only ?? (revisiting ? .welcome : SetupStep.restoring(
            saved: defaults.string(forKey: SetupStep.storageKey), older: defaults.object(forKey: SetupStep.olderKey) as? Int)))
    }

    var body: some View {
        GeometryReader { area in
            let wide = area.size.width >= 700
            HStack(spacing: 0) {
                if wide {
                    SetupCovers(urls: covers, fade: .trailing).frame(width: min(420, area.size.width * 0.42)).ignoresSafeArea()
                }
                NavigationStack { page(wide: wide).appRoutes() }
            }
        }.background(Theme.background.ignoresSafeArea())
            .interactiveDismissDisabled(!revisiting)
            .asksAboutOpenedBackups(when: revisiting)
            .task { await loadCovers() }
    }

    // MARK: Pages

    private func page(wide: Bool) -> some View {
        Group {
            if step == .welcome { welcome(wide: wide) } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 22) {
                        VStack(alignment: .leading, spacing: 7) {
                            Text(title).font(.largeTitle.bold()).accessibilityAddTraits(.isHeader).accessibilityIdentifier("setup-title")
                            Text(subtitle).font(.body).foregroundStyle(.secondary)
                        }.fixedSize(horizontal: false, vertical: true)
                        question
                    }.padding(.horizontal, 20).padding(.vertical, 16).frame(maxWidth: 560, alignment: .leading).frame(maxWidth: .infinity)
                }.id(step).scrollDismissesKeyboard(.interactively)
                    .safeAreaInset(edge: .bottom, spacing: 0) { if step != .restore { footer } }
            }
        }.background(Theme.background.ignoresSafeArea())
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { bar }
            .toolbar(step == .welcome && !revisiting ? .hidden : .automatic, for: .navigationBar)
    }
    @ToolbarContentBuilder private var bar: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            if let previous, only == nil {
                Button { go(previous) } label: { Label("Back", systemImage: "chevron.left") }.disabled(busy).accessibilityIdentifier("setup-back")
            } else if revisiting {
                Button(action: onFinish) { Label("Close", systemImage: "xmark") }.disabled(busy).accessibilityIdentifier("setup-close")
            }
        }
        if only == nil, let index = questions.firstIndex(of: step) {
            ToolbarItem(placement: .principal) {
                HStack(spacing: 5) {
                    ForEach(questions.indices, id: \.self) { item in
                        Capsule().fill(item <= index ? Theme.accent : Color.primary.opacity(0.16)).frame(width: 26, height: 5)
                    }
                }.accessibilityElement(children: .ignore).accessibilityLabel("Question \(index + 1) of \(questions.count)").accessibilityIdentifier("setup-progress")
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button("Skip") { go(step.next(for: used)) }.disabled(busy).accessibilityIdentifier("setup-skip")
            }
        }
    }
    private func welcome(wide: Bool) -> some View {
        VStack(spacing: 0) {
            if wide { Spacer(minLength: 0) } else {
                SetupCovers(urls: covers, fade: .bottom).frame(maxWidth: .infinity, minHeight: 120, maxHeight: .infinity).ignoresSafeArea(edges: .top)
            }
            VStack(alignment: .leading, spacing: 0) {
                Text("Welcome to AniNext").font(.system(.largeTitle, weight: .heavy)).accessibilityAddTraits(.isHeader)
                Text("Your anime, manga and novels in one place. Setting up takes a few taps.")
                    .font(.title3).foregroundStyle(.secondary).padding(.top, 8).padding(.bottom, 26)
                primary(L("Set up"), id: "setup-start") { go(.interests) }
                quiet(L("I already use AniNext"), id: "setup-restore") { go(.restore) }.padding(.top, 6)
                quiet(L("Look around first"), id: "setup-later") { go(.ready) }
            }.fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 24).padding(.bottom, 12).frame(maxWidth: 560)
            if wide { Spacer(minLength: 0) }
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    private var title: String {
        switch step {
        case .welcome: return L("Welcome to AniNext")
        case .restore: return L("Welcome back")
        case .interests: return L("What are you here for?")
        case .accounts: return L("Bring your lists")
        case .adult: return L("Show adult content?")
        case .video: return L("Where do videos come from?")
        case .reading: return L("Add a place to read")
        case .look: return L("Make it yours")
        case .ready: return restored ? L("Welcome back") : L("You’re ready")
        }
    }
    private var subtitle: String {
        switch step {
        case .welcome: return ""
        case .restore: return L("Bring your library, sources and settings to this \(SetupDevice.name). You sign in to your accounts again.")
        case .interests: return L("Pick one or both. You only see the steps you need.")
        case .accounts: return L("Optional. Everything can be browsed without an account.")
        case .adult: return L("For adults only (18+). It also decides which sources you can pick next. Change it anytime in Settings.")
        case .video: return L("AniNext has no videos of its own. Pick one way to find them.")
        case .reading: return L("Sources from Keiyoushi. You can add more anytime.")
        case .look: return L("Change any of this later in Settings.")
        case .ready: return restored ? L("Your things are back. Accounts and keys are never in a backup, so sign in to those again.") : L("Anything you skipped waits in Settings, Setup guide.")
        }
    }
    @ViewBuilder private var question: some View {
        switch step {
        case .welcome: EmptyView()
        case .restore:
            SetupRestoreStep { nextStep in restored = true; go(nextStep) }
        case .interests:
            VStack(spacing: 12) {
                SetupChoice(title: L("Anime"), detail: L("Episodes, dubs and what airs next."), symbol: "tv", on: interests.anime) { interests.anime.toggle(); keepInterests() }
                    .accessibilityIdentifier("setup-want-anime")
                SetupChoice(title: L("Manga and novels"), detail: L("Read here, with your place saved."), symbol: "book", on: interests.reading) { interests.reading.toggle(); keepInterests() }
                    .accessibilityIdentifier("setup-want-reading")
                if interests.anime { SetupDownloadsTab().padding(.top, 10) }
            }
        case .accounts: SetupAccountsStep(interests: used)
        case .adult: SetupAdultStep()
        case .video: SetupVideoStep()
        case .reading: SetupReadingStep()
        case .look: SetupLookStep(covers: covers)
        case .ready: SetupSummary(interests: used)
        }
    }

    // MARK: Buttons

    @ViewBuilder private var footer: some View {
        VStack(spacing: 4) {
            if only != nil {
                primary(L("Done"), id: "setup-done", action: onFinish)
            } else if step == .ready {
                primary(revisiting ? L("Done") : L("Start exploring"), id: "setup-start-exploring", action: finish)
                quiet(L("See the guide again"), id: "setup-again") { restored = false; go(.welcome) }
            } else {
                primary(step == questions.last ? L("Finish") : L("Continue"), id: "setup-continue") { go(step.next(for: used)) }
                    .disabled(step == .interests && interests.isEmpty)
            }
        }.padding(.horizontal, 20).padding(.vertical, 10).frame(maxWidth: 560).frame(maxWidth: .infinity).background(Theme.background)
    }
    private func primary(_ title: String, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Text(title).font(.headline).frame(maxWidth: .infinity, minHeight: 40) }
            .buttonStyle(.borderedProminent).buttonBorderShape(.capsule).controlSize(.large).foregroundStyle(Theme.onAccent)
            .disabled(busy).accessibilityIdentifier(id)
    }
    private func quiet(_ title: String, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Text(title).font(.body.weight(.medium)).frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle()) }
            .buttonStyle(.plain).foregroundStyle(Theme.accent).disabled(busy).accessibilityIdentifier(id)
    }

    // MARK: Moving

    /// Nothing picked, and Skip on the first question, both mean both.
    private var used: SetupInterests { interests.isEmpty ? SetupInterests() : interests }
    private var questions: [SetupStep] { SetupStep.questions(for: used) }
    private var previous: SetupStep? { step.previous(for: used) }
    private func keepInterests() { if !interests.isEmpty { savedInterests = interests.saved } }
    private func go(_ next: SetupStep) {
        guard !busy else { return }
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) { step = next }
        if !revisiting { UserDefaults.standard.set(next.rawValue, forKey: SetupStep.storageKey) }
    }
    private func finish() {
        guard !busy else { return }
        onFinish()
    }
    private func loadCovers() async {
        guard covers.isEmpty else { return }
        let season = SeasonSelection.current()
        var response = await store.exploreCache.load(season, includeAdult: false)?.response
        if response == nil { response = try? await store.aniList.explore(season, includeAdult: false) }
        guard let response, !Task.isCancelled else { return }
        var seen = Set<URL>()
        covers = Array(((response.trending.media ?? []) + (response.seasonal.media ?? [])).filter { $0.isAdult != true }
            .compactMap(\.coverURL).filter { seen.insert($0).inserted }.prefix(12))
    }
}

enum SetupDevice {
    @MainActor static var name: String { UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone" }
}

/// Covers in tilted columns that fade into the page. Colors until they load,
/// and all there is without a connection.
struct SetupCovers: View {
    let urls: [URL]
    let fade: Edge
    private static let colors: [Color] = [.indigo, .orange, .teal, .pink, .blue, .purple, .mint, .red]
    var body: some View {
        GeometryReader { area in
            let width = max(100, area.size.width / 3), height = width * 1.5
            let rows = Int(area.size.height / height) + 3
            HStack(alignment: .top, spacing: 10) {
                ForEach(0..<4, id: \.self) { column in
                    VStack(spacing: 10) {
                        ForEach(0..<rows, id: \.self) { row in cover(column + row * 4).frame(width: width, height: height) }
                    }.offset(y: column.isMultiple(of: 2) ? 0 : -height * 0.45)
                }
            }.rotationEffect(.degrees(-9)).frame(width: area.size.width, height: area.size.height)
        }.clipped()
            .mask { LinearGradient(stops: [.init(color: .black, location: 0.5), .init(color: .clear, location: 1)],
                                   startPoint: fade == .bottom ? .top : .leading, endPoint: fade == .bottom ? .bottom : .trailing) }
            .allowsHitTesting(false).accessibilityHidden(true)
    }
    private func cover(_ index: Int) -> some View {
        SetupCover(url: urls.isEmpty ? nil : urls[index % urls.count], color: Self.colors[index % Self.colors.count])
    }
}
struct SetupCover: View {
    let url: URL?
    let color: Color
    var body: some View {
        Color.clear.overlay {
            ArtworkImage(url: url, pointSize: 200) { $0.resizable().scaledToFill() } placeholder: {
                LinearGradient(colors: [color.opacity(0.55), color.opacity(0.25)], startPoint: .top, endPoint: .bottom)
            }
        }.clipShape(RoundedRectangle(cornerRadius: 14))
    }
}
