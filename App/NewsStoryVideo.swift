import SwiftUI
import WebKit
import AVKit
import AnimeCore

/// A video in a story. It plays where it stands, with the player of the website
/// that has it, and can go on in the video player chosen in Settings when that
/// website lets other apps have the file.
struct NewsStoryVideo: View {
    @EnvironmentObject private var playback: PlaybackStore
    let url: URL
    /// The story, which the website is told the video is opened from.
    let page: URL
    let title: String
    let paper: NewsPaper
    /// The one video of the story that plays.
    @Binding var playing: URL?
    let openWebsite: (URL) -> Void
    @State private var file: URL?
    @State private var checking = false
    @State private var problem: String?
    @State private var handedOver = false

    private static let plain: Set<String> = ["mp4", "m4v", "mov", "m3u8"]
    private var isFile: Bool { Self.plain.contains(url.pathExtension.lowercased()) }

    var body: some View {
        if playing == url { player } else { card }
    }
    private var card: some View {
        Button { NewsListening.shared.stop(); problem = nil; handedOver = false; file = isFile ? url : nil; playing = url } label: {
            HStack(spacing: 12) {
                Image(systemName: "play.circle.fill").font(.title).foregroundStyle(paper.accent)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Play video").font(.callout.weight(.semibold))
                    Text(verbatim: url.host ?? "").font(.footnote).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }.padding(14).background(Spotlight.panel, in: RoundedRectangle(cornerRadius: 16, style: .continuous)).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityIdentifier("news-reader-video")
    }
    private var player: some View {
        VStack(alignment: .leading, spacing: 4) {
            Group {
                if isFile { NewsFilePlayer(url: url) } else { NewsEmbeddedPlayer(url: url, page: page, found: { file = $0 }) }
            }.aspectRatio(16 / 9, contentMode: .fit).background(.black)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous)).accessibilityIdentifier("news-reader-video-player")
            HStack(spacing: 18) {
                Button { Task { await handOver() } } label: {
                    HStack(spacing: 6) { if checking { ProgressView().controlSize(.small) }; Text("Open in \(playback.player.label)") }
                }.disabled(file == nil || checking).opacity(file == nil ? 0.5 : 1).accessibilityIdentifier("news-reader-video-open")
                Button("Website") { playing = nil; openWebsite(url) }.accessibilityIdentifier("news-reader-video-website")
                Spacer(minLength: 0)
                Button("Close") { playing = nil }.accessibilityIdentifier("news-reader-video-close")
            }.font(.subheadline.weight(.semibold)).foregroundStyle(paper.accent).buttonStyle(.plain).frame(minHeight: 44)
            if let problem = problem ?? (handedOver ? playback.playerMessage : nil) {
                Text(problem).font(.footnote).foregroundStyle(.secondary)
            } else if file == nil {
                Text("Start the video first, then it can open in \(playback.player.label) if the website allows it.").font(.footnote).foregroundStyle(.secondary)
            }
        }
    }
    private func handOver() async {
        guard let file, !checking else { return }
        checking = true; problem = nil; handedOver = false
        defer { checking = false }
        guard await Self.opensElsewhere(file) else {
            problem = L("\(url.host ?? "") only lets this video play here."); return
        }
        guard let data = try? JSONEncoder().encode(["url": file.absoluteString]), let stream = try? JSONDecoder().decode(StremioStream.self, from: data) else { return }
        await playback.playUntracked(stream: stream, title: title)
        handedOver = true
    }
    /// Asks for the first two bytes the way another app would, without saying which page it is for.
    private static func opensElsewhere(_ file: URL) async -> Bool {
        var request = URLRequest(url: file); request.timeoutInterval = 15
        request.setValue("bytes=0-1", forHTTPHeaderField: "Range")
        guard let (bytes, response) = try? await URLSession.shared.bytes(for: request) else { return false }
        bytes.task.cancel()
        guard let answer = response as? HTTPURLResponse else { return false }
        // A page that says no is not a video.
        return (200..<300).contains(answer.statusCode) && answer.mimeType?.hasPrefix("text/html") != true
    }
}

private struct NewsFilePlayer: View {
    let url: URL
    @State private var player: AVPlayer?
    var body: some View {
        ZStack { Color.black; if let player { VideoPlayer(player: player) } }
            .onAppear {
                guard player == nil else { return }
                try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
                let next = AVPlayer(url: url); player = next; next.play()
            }
            .onDisappear { player?.pause() }
    }
}

/// The website's own player, without the windows it would like to open.
private struct NewsEmbeddedPlayer: UIViewRepresentable {
    let url: URL
    let page: URL
    let found: (URL) -> Void
    func makeCoordinator() -> Coordinator { Coordinator(host: url.host ?? "") }
    func makeUIView(context: Context) -> WKWebView {
        let settings = WKWebViewConfiguration()
        settings.allowsInlineMediaPlayback = true
        settings.mediaTypesRequiringUserActionForPlayback = []
        settings.preferences.isElementFullscreenEnabled = true
        settings.websiteDataStore = .nonPersistent()
        let view = WKWebView(frame: .zero, configuration: settings)
        view.navigationDelegate = context.coordinator; view.uiDelegate = context.coordinator
        view.isOpaque = false; view.backgroundColor = .black; view.scrollView.isScrollEnabled = false
        var request = URLRequest(url: url)
        if let host = page.host { request.setValue("https://" + host + "/", forHTTPHeaderField: "Referer") }
        #if DEBUG
        if url.host == "catalog-preview.invalid" {
            view.loadHTMLString("<body style='margin:0;background:#123'><video controls playsinline style='width:100%' src='https://catalog-preview.invalid/harbor.mp4'></video>", baseURL: url)
        } else { view.load(request) }
        #else
        view.load(request)
        #endif
        context.coordinator.look(in: view, found: found)
        return view
    }
    func updateUIView(_ view: WKWebView, context: Context) {}
    static func dismantleUIView(_ view: WKWebView, coordinator: Coordinator) {
        coordinator.looking?.cancel(); view.stopLoading(); view.loadHTMLString("", baseURL: nil)
    }

    @MainActor final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
        /// Where the player is. Its first page can lead to another address, later ones only to the same website.
        private var host: String
        private var arrived = false
        var looking: Task<Void, Never>?
        init(host: String) { self.host = host }
        /// The address of the video that plays, which the page knows once it was started.
        func look(in view: WKWebView, found: @escaping (URL) -> Void) {
            looking = Task { [weak view] in
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(1))
                    guard !Task.isCancelled, let view else { return }
                    let script = "(function(){var all=document.querySelectorAll('video');for(var i=0;i<all.length;i++){var s=all[i].currentSrc||all[i].src;if(s){return s}}return ''})()"
                    guard let value = try? await view.evaluateJavaScript(script) as? String, value.hasPrefix("https://"),
                          let file = URL(string: value), file.host?.isEmpty == false, file.user == nil, file.password == nil else { continue }
                    if !Task.isCancelled { found(file) }
                    return
                }
            }
        }
        /// The page stays the player. Ads that would take its place are stopped.
        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
            guard action.targetFrame?.isMainFrame != false else { return decisionHandler(.allow) }
            let next = action.request.url?.host ?? ""
            let same = !arrived || action.request.url?.scheme == "about" || Self.site(next) == Self.site(host)
            decisionHandler(same && action.targetFrame != nil ? .allow : .cancel)
        }
        func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? { nil }
        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { host = webView.url?.host ?? host; arrived = true }
        private static func site(_ host: String) -> String { host.split(separator: ".").suffix(2).joined(separator: ".") }
    }
}
