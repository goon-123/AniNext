import SwiftUI
import AnimeCore

struct SeriesAppearanceSettingsView: View {
    @AppStorage(AnimeSeriesStyle.storageKey) private var style = AnimeSeriesStyle.cinematic.rawValue
    @AppStorage(SeriesArtworkPreferences.logoKey) private var logo = false
    @AppStorage(SeriesArtworkPreferences.bannerKey) private var banner = false
    @AppStorage(SeriesArtworkPreferences.posterKey) private var poster = false
    @AppStorage(EpisodeLayoutPreferences.styleKey) private var episodes = ""
    @AppStorage(MangaBakaPageStyle.storageKey) private var mangaPage = ""
    private var episodeStyle: Binding<AnimeEpisodeLayout> {
        Binding(get: { EpisodeLayoutPreferences.style(saved: episodes, wide: PhoneDesign.wide) }, set: { episodes = $0.rawValue })
    }
    var body: some View {
        Form {
            Section {
                Picker("Series view", selection: $style) {
                    ForEach(AnimeSeriesStyle.allCases) { Text($0.title).tag($0.rawValue) }
                }.accessibilityIdentifier("series-style-picker")
            } header: { Text("Anime page") } footer: {
                Text("Cinematic is the default. Classic AniList restores the previous header and Info-first layout. Switching layouts keeps your section settings and library progress.")
            }
            Section {
                Picker("Page style", selection: Binding(get: { MangaBakaPageStyle(saved: mangaPage, wide: PhoneDesign.wide) }, set: { mangaPage = $0.rawValue })) {
                    ForEach(MangaBakaPageStyle.allCases, id: \.self) { Text($0.title).tag($0) }
                }.accessibilityIdentifier("series-mangabaka-picker")
            } header: { Text("MangaBaka series page") } footer: {
                Text("Tidy looks for a series in your own sources, keeps details in rows and similar series in one grid. Also in the page's … menu.")
            }
            Section {
                Picker("Episodes", selection: episodeStyle) {
                    ForEach(AnimeEpisodeLayout.styles) { Text($0.title).tag($0) }
                }.accessibilityIdentifier("series-episodes-picker")
            } header: { Text("Episode list") } footer: {
                Text("A long anime can also show its episodes as numbers: tap the grid button above its episodes, or choose Numbers in their filters.")
            }
            Section {
                Toggle("Show title while logo loads", isOn: $logo).accessibilityIdentifier("series-logo-fallback")
                Toggle("AniList banner fallback", isOn: $banner).accessibilityIdentifier("series-banner-fallback")
                Toggle("AniList poster fallback", isOn: $poster).accessibilityIdentifier("series-poster-fallback")
            } header: { Text("Optional cinematic artwork fallback") } footer: {
                Text("Source fallbacks are off by default and can be enabled independently. When cinematic artwork is unavailable, the series cover supplies a blurred backdrop and a missing logo uses the title as text. Existing banners and logos are preserved. Classic AniList uses its original artwork.")
            }
        }.navigationTitle("Series appearance").navigationBarTitleDisplayMode(.inline)
    }
}
