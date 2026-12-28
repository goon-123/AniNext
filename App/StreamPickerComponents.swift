import SwiftUI
import AnimeCore

struct StreamPickerCard<Content: View>: View {
    let content: Content
    init(@ViewBuilder content: () -> Content) { self.content = content() }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) { content }
            .frame(maxWidth: .infinity, alignment: .leading).padding(16)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: 18))
    }
}

struct StreamPickerHelpView: View {
    var body: some View {
        Form {
            Section("Choose a release") {
                Text("The one on top is the closest to what you played last: the same language first, then the nearest quality, then the same add-on. The rest is sorted by quality.")
                Text("A play sign opens a stream in your selected video player. A cloud is a torrent release: it opens in place and shows its TorBox status and video files.")
                Text("Languages come from provider descriptions and filenames, not verified audio tracks. English subtitles alone do not mean an English dub.")
            }
            Section("Playback") {
                Text("The three dots, or touching and holding a stream, show its subtitles, the download, its full description and playing from the beginning.")
                Text("Choose the correct episode’s file in a batch. Adding or downloading a release requires your action and may use TorBox account limits. Status checks never add it again.")
            }
            Section("Tracking & privacy") {
                Text("Native anime playback can save resume position when your player returns it. Automatic watched updates follow your Video player settings. Catalog and independent playback remain untracked.")
                Text("Playing a TorBox file shares its private playback address with your selected player. Keep that address private.")
            }
        }.font(.subheadline).navigationTitle("Playback help").navigationBarTitleDisplayMode(.inline)
    }
}
