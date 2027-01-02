import SwiftUI
import AVKit
import AnimeCore

/// Apple's player, to see whether what an extension found plays. AniNext's own player follows.
struct CloudstreamTrialPlayer: View {
    let link: CloudstreamLink
    init(link: CloudstreamLink) { self.link = link }
    @Environment(\.dismiss) private var dismiss
    @State private var player: AVPlayer?
    @State private var problem: String?

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.black.ignoresSafeArea()
            if let player { VideoPlayer(player: player).ignoresSafeArea() }
            if let problem {
                Text(problem).multilineTextAlignment(.center).foregroundStyle(.white).padding(32).frame(maxWidth: .infinity, maxHeight: .infinity).accessibilityIdentifier("cloudstream-player-problem")
            }
            Button { dismiss() } label: { Image(systemName: "xmark").font(.headline).frame(width: 44, height: 44).background(.ultraThinMaterial, in: Circle()) }
                .foregroundStyle(.white).padding().accessibilityLabel("Close").accessibilityIdentifier("cloudstream-player-close")
        }
        .task { await play() }
        .onDisappear { player?.pause(); player = nil }
    }
    private func play() async {
        guard player == nil, let url = URL(string: link.url) else { return }
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
        // The key Apple doesn't document; every player that sends headers uses it.
        let item = AVPlayerItem(asset: AVURLAsset(url: url, options: link.headers.isEmpty ? nil : ["AVURLAssetHTTPHeaderFieldsKey": link.headers]))
        let next = AVPlayer(playerItem: item); next.allowsExternalPlayback = false
        player = next; next.play()
        do {
            _ = try await CloudstreamTrial.shared.measure("Start the video") {
                for _ in 0..<300 {
                    try await Task.sleep(for: .milliseconds(100))
                    if let error = item.error { throw error }
                    if next.currentTime().seconds > 0.05 { return true }
                }
                throw CloudstreamFailure(type: "Player", message: L("The video didn’t start within 30 seconds."))
            }
        } catch is CancellationError {} catch { problem = error.localizedDescription }
    }
}
