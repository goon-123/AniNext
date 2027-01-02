import SwiftUI
import AnimeCore

struct SourcesSettingsView: View {
    @EnvironmentObject private var manga: MangaExtensionStore
    @State private var query = ""
    var body: some View {
        Form { SourcesSettingsRows(query: query) }
            .navigationTitle("Sources & playback").navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query, prompt: "Find a source or service")
            .accessibilityIdentifier("sources-settings").task { await manga.load() }
    }
}

struct SourcesSettingsRows: View {
    @EnvironmentObject private var playback: PlaybackStore
    @EnvironmentObject private var seanime: SeanimeStore
    @EnvironmentObject private var manga: MangaExtensionStore
    var query = ""
    private func matches(_ text: String) -> Bool { query.isEmpty || text.localizedCaseInsensitiveContains(query) }
    var body: some View {
        Section("Watch") {
            if matches("Stremio AIOStreams add-ons manifests streaming") {
                NavigationLink { PlaybackSettingsView() } label: {
                    SettingsCategoryLabel(title: L("Stremio & AIOStreams"), detail: L("\(playback.installations.count) add-ons · Install & configure"), symbol: "puzzlepiece.extension", tint: Theme.accent)
                }.accessibilityIdentifier("playback-settings")
            }
            if matches("Seanime torrent extensions providers") {
                NavigationLink { SeanimeSettingsView() } label: {
                    SettingsCategoryLabel(title: L("Torrent extensions"), detail: L("\(seanime.installations.count) installed · Seanime providers"), symbol: "shippingbox", tint: .orange)
                }.accessibilityIdentifier("seanime-settings")
            }
            if matches("TorBox cloud files account") {
                NavigationLink { TorBoxSettingsView() } label: {
                    SettingsCategoryLabel(title: L("TorBox"), detail: seanime.hasTorBoxKey ? L("Connected · Cloud files & account") : L("Connect your cloud account"), symbol: "cloud", tint: .teal)
                }.accessibilityIdentifier("settings-torbox")
            }
            if matches("VidHub Outplayer Infuse video player playback resume") {
                NavigationLink { PlayerSettingsView() } label: {
                    SettingsCategoryLabel(title: L("Video player"), detail: L("\(playback.player.label) · Playback & resume"), symbol: "play.rectangle", tint: .pink)
                }.accessibilityIdentifier("settings-player")
            }
            if matches("Safari VidHub extension website videos") {
                NavigationLink { SafariVideoSettingsView() } label: {
                    SettingsCategoryLabel(title: L("Safari → VidHub"), detail: L("Play videos from websites"), symbol: "safari", tint: .blue)
                }.accessibilityIdentifier("settings-safari-vidhub")
            }

        }
        Section("Read") {
            if matches("Manga manhwa webtoon source extensions Keiyoushi") {
                PageLink { MangaExtensionsView() } label: {
                    SettingsCategoryLabel(title: L("Reading extensions"), detail: L("\(manga.state.installations.count) installed · Manga & webtoon sources"), symbol: "book.closed", tint: .teal)
                }.accessibilityIdentifier("settings-manga-extensions")
            }
        }
    }
}

/// Settings' own page for the ways to find videos.
struct VideoSourcesSettingsView: View {
    @EnvironmentObject private var playback: PlaybackStore
    @EnvironmentObject private var seanime: SeanimeStore
    var body: some View {
        Form {
            Section {
                row(.stremio, L("\(playback.installations.count) add-ons"), symbol: "puzzlepiece.extension", id: "playback-settings")
            } footer: { Text("The easiest to start with. One add-on is enough.") }
            Section {
                row(.torrentExtensions, L("\(seanime.installations.count) installed"), symbol: "shippingbox", id: "seanime-settings")
                row(.torBox, seanime.hasTorBoxKey ? L("Connected") : L("Connect your account"), symbol: "cloud", id: "settings-torbox")
            } footer: { Text("Another way: an extension finds torrents, and your TorBox account plays them. Both are needed.") }
            Section { row(.safari, L("Play videos from websites"), symbol: "safari", id: "settings-safari-vidhub") }
            Section { row(.cloudstream, L("Try how Cloudstream extensions run here"), symbol: "flask", id: "settings-cloudstream") }
        }.navigationTitle(SettingsPage.videoSources.title).navigationBarTitleDisplayMode(.inline)
    }
    private func row(_ page: SettingsPage, _ detail: String, symbol: String, id: String) -> some View {
        NavigationLink(value: SettingsRoute(page: page)) { SettingsCategoryLabel(title: page.title, detail: detail, symbol: symbol, tint: Theme.accent) }
            .accessibilityIdentifier(id)
    }
}

struct AppearanceSettingsView: View {
    var body: some View {
        Form {
            Section("Theme & colors") { ThemeSettingsControls().settingsAnchor(.theme) }
            AppIconSection()
            CardTitlesSection()
            Section("Layout") {
                row(.gridDensity, L("Titles per row and cover size"), id: "settings-grid-density")
                row(.pageDesigns, L("Source page, season tiles, Home picture"), id: "settings-page-designs")
                row(.seriesAppearance, L("How anime pages look"), id: "settings-series-appearance")
                row(.tabletLayout, PhoneDesign.onTablet ? L("iPhone or iPad pages, and navigation") : L("iPhone or iPad pages"), id: "settings-ipad-layout")
            }
        }.navigationTitle(SettingsPage.appearance.title).navigationBarTitleDisplayMode(.inline)
            .accessibilityIdentifier("appearance-settings")
    }
    private func row(_ page: SettingsPage, _ detail: String, id: String) -> some View {
        NavigationLink(value: SettingsRoute(page: page)) {
            SettingsCategoryLabel(title: page.title, detail: detail, symbol: page.symbol, tint: Theme.accent)
        }.accessibilityIdentifier(id)
    }
}
