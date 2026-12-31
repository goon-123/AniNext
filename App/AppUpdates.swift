import SwiftUI
import AnimeCore

/// Asks the downloads on GitHub for a newer AniNext, twice a day while the app is
/// used. Nothing about the person or the device is sent.
@MainActor final class AppUpdateStore: ObservableObject {
    static let shared = AppUpdateStore()
    @Published private(set) var state: AppUpdateState { didSet { UserDefaults.standard.set(try? JSONEncoder().encode(state), forKey: AppUpdateState.storageKey) } }
    @Published private(set) var checking = false
    /// The last check asked for by hand got no answer.
    @Published private(set) var failed = false
    let installed = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
    var notice: AppRelease? { state.notice(installed: installed) }
    var available: AppRelease? { state.available(installed: installed) }

    #if DEBUG
    /// UI tests never ask GitHub. One of them meets a version from the future.
    private static let isPreview = ProcessInfo.processInfo.arguments.contains { $0.hasPrefix("--ui-") }
    private static let preview: Data? = ProcessInfo.processInfo.arguments.contains("--ui-app-update") ? Data(#"{"tag_name":"v99.0.0","html_url":"https://github.com/goon-123/AnimeCompanion/releases/tag/v99.0.0","assets":[{"name":"AniNext.ipa","browser_download_url":"https://github.com/goon-123/AnimeCompanion/releases/download/v99.0.0/AniNext.ipa"}]}"#.utf8) : nil
    #else
    private static let isPreview = false
    private static let preview: Data? = nil
    #endif

    private init() {
        let saved = Self.isPreview ? nil : UserDefaults.standard.data(forKey: AppUpdateState.storageKey)
        state = saved.flatMap { try? JSONDecoder().decode(AppUpdateState.self, from: $0) } ?? AppUpdateState()
    }
    /// `asked` is a tap on "Check now", which doesn't wait for the next time.
    func check(asked: Bool = false) async {
        let on = UserDefaults.standard.object(forKey: AppUpdateState.checksKey) as? Bool ?? true
        guard !checking, asked || (on && state.isDue(at: .now)) else { return }
        checking = true; defer { checking = false }
        var answer = Self.preview
        if !Self.isPreview {
            var request = URLRequest(url: AppLinks.latestRelease, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
            request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            if let (data, response) = try? await URLSession.shared.data(for: request), (response as? HTTPURLResponse)?.statusCode == 200 { answer = data }
        }
        guard let release = answer.flatMap({ AppRelease(answer: $0) }) else { failed = asked; return }
        failed = false
        var next = state
        next.release = release; next.checked = .now
        state = next
    }
    func ignore(_ release: AppRelease) { state.ignored = release.version }
}

/// On top of Home when there is a newer version: get it, or don't hear of it again.
struct HomeAppUpdateBanner: View {
    @ObservedObject private var updates = AppUpdateStore.shared
    @Environment(\.openURL) private var openURL
    var body: some View {
        if let release = updates.notice {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 14) {
                    Image(systemName: "arrow.down.app").font(.title2).foregroundStyle(Theme.accent).frame(width: 28).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("AniNext \(release.version) is out").font(.headline).foregroundStyle(.primary)
                        Text("You have \(updates.installed)").font(.footnote).foregroundStyle(.secondary)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }.accessibilityElement(children: .combine).accessibilityIdentifier("home-app-update-title")
                HStack(spacing: 8) {
                    Button { openURL(release.file ?? release.page) } label: { label(L("Download"), filled: true) }.accessibilityIdentifier("home-app-update-download")
                    Button { openURL(release.page) } label: { label(L("What's new")) }.accessibilityIdentifier("home-app-update-notes")
                    Button { withAnimation(.easeOut(duration: 0.2)) { updates.ignore(release) } } label: { label(L("Ignore")) }
                        .accessibilityHint("Hides this until the next version").accessibilityIdentifier("home-app-update-ignore")
                }.buttonStyle(.plain)
            }.padding(14).panelBackground(20).padding(.horizontal, -4)
        }
    }
    private func label(_ title: String, filled: Bool = false) -> some View {
        Text(title).font(.subheadline.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.75)
            .foregroundStyle(filled ? Theme.onAccent : Color.primary).padding(.horizontal, 15).frame(minHeight: 44)
            .background(filled ? Theme.accent : Color.primary.opacity(0.12), in: Capsule()).contentShape(Capsule())
    }
}

/// About: the installed version, a newer one, and the checks themselves.
struct AppUpdateSettingsSection: View {
    @ObservedObject private var updates = AppUpdateStore.shared
    @AppStorage(AppUpdateState.checksKey) private var checks = true
    var body: some View {
        Section {
            if let release = updates.available {
                Link(destination: release.file ?? release.page) { Label("Download AniNext \(release.version)", systemImage: "arrow.down.app") }
                    .settingsAnchor(.updates).accessibilityIdentifier("settings-update-download")
                Link("What's new in \(release.version)", destination: release.page)
            } else {
                LabeledContent("Installed", value: updates.installed).settingsAnchor(.updates).accessibilityIdentifier("settings-update-installed")
            }
            Toggle("Tell me about new versions", isOn: $checks).accessibilityIdentifier("settings-update-checks")
            Button { Task { await updates.check(asked: true) } } label: {
                HStack { Text("Check now"); if updates.checking { Spacer(); ProgressView() } }
            }.disabled(updates.checking).accessibilityIdentifier("settings-update-check")
        } header: { Text("Updates") } footer: { Text(status) }
    }
    private var status: String {
        if updates.failed { return L("GitHub didn't answer. Try again later.") }
        guard updates.available == nil, let checked = updates.state.checked else { return L("AniNext looks at its downloads on GitHub. Sign and install a new version over this one to keep your library.") }
        return L("You have the newest version. Checked \(checked.formatted(date: .abbreviated, time: .shortened)).")
    }
}

/// The way to the people who use and make AniNext.
struct DiscordLink: View {
    var body: some View {
        Link(destination: AppLinks.discord) {
            HStack(spacing: 12) {
                Label { Text("Join the Discord").foregroundStyle(Color.primary) } icon: { Image(systemName: "person.2.wave.2").foregroundStyle(Theme.accent) }
                Spacer()
                Image(systemName: "arrow.up.right").font(.footnote.weight(.semibold)).foregroundStyle(Color.secondary).accessibilityHidden(true)
            }
        }.accessibilityHint("Opens the invite")
    }
}
