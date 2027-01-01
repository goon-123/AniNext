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
    /// A video stays on this device until someone says it may go to a TV.
    @State private var onTV = false

    private static let plain: Set<String> = ["mp4", "m4v", "mov", "m3u8"]
    /// YouTube has its own player and its own app.
    private var youTube: Trailer? { NewsTrailer.video(at: url) }
    private var isFile: Bool { Self.plain.contains(url.pathExtension.lowercased()) }

    var body: some View {
        if playing == url { player } else { card }
    }
    private var card: some View {
        Button { NewsListening.shared.stop(); problem = nil; handedOver = false; onTV = false; file = isFile ? url : nil; playing = url } label: {
            HStack(spacing: 12) {
                Image(systemName: "play.circle.fill").font(.title).foregroundStyle(paper.accent)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Play video").font(.callout.weight(.semibold))
                    Text(verbatim: youTube != nil ? "YouTube" : url.host ?? "").font(.footnote).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }.padding(14).background(Spotlight.panel, in: RoundedRectangle(cornerRadius: 16, style: .continuous)).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityIdentifier("news-reader-video")
    }
    private var player: some View {
        VStack(alignment: .leading, spacing: 4) {
            Group {
                if let id = youTube?.id { NewsVideoFrame(id: id, onTV: onTV) } else if isFile { NewsFilePlayer(url: url, onTV: onTV) } else { NewsEmbeddedPlayer(url: url, page: page, onTV: onTV, found: { file = $0 }) }
            }.id(onTV).aspectRatio(16 / 9, contentMode: .fit).background(.black)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous)).accessibilityIdentifier("news-reader-video-player")
            HStack(spacing: 18) {
                if let address = youTube?.url {
                    Button("Open in YouTube") { UIApplication.shared.open(address) }.accessibilityIdentifier("news-reader-video-youtube")
                } else {
                    Button { Task { await handOver() } } label: {
                        HStack(spacing: 6) { if checking { ProgressView().controlSize(.small) }; Text("Open in \(playback.player.label)") }
                    }.disabled(file == nil || checking).opacity(file == nil ? 0.5 : 1).accessibilityIdentifier("news-reader-video-open")
                    Button("Website") { playing = nil; openWebsite(url) }.accessibilityIdentifier("news-reader-video-website")
                }
                Spacer(minLength: 0)
                Button("Close") { playing = nil }.accessibilityIdentifier("news-reader-video-close")
            }.font(.subheadline.weight(.semibold)).foregroundStyle(paper.accent).buttonStyle(.plain).frame(minHeight: 44)
            VideoPlace(onTV: $onTV, accent: paper.accent)
            if let problem = problem ?? (handedOver ? playback.playerMessage : nil) {
                Text(problem).font(.footnote).foregroundStyle(.secondary)
            } else if file == nil, youTube == nil {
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

/// Says where a video plays, with the way to the other place.
struct VideoPlace: View {
    @Binding var onTV: Bool
    let accent: Color
    @StateObject private var sound = SoundRoute()
    private var pad: Bool { UIDevice.current.userInterfaceIdiom == .pad }
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: onTV ? "airplayvideo" : pad ? "ipad" : "iphone").accessibilityHidden(true)
            Group {
                if let name = sound.tv { onTV ? Text("Connected to \(name).") : Text("The picture stays here, but the sound goes to \(name).") }
                else if onTV { Text("Pick your TV with the AirPlay button in the video.") }
                else { Text("Plays only on this \(pad ? "iPad" : "iPhone").") }
            }.fixedSize(horizontal: false, vertical: true).accessibilityIdentifier("news-video-place")
            Spacer(minLength: 0)
            // Where the sound can be brought back.
            if sound.tv != nil { SoundRouteButton().frame(width: 44, height: 44).accessibilityLabel("Choose where it plays") }
            Button(onTV ? L("Keep it here") : L("Use a TV")) { onTV.toggle() }
                .fontWeight(.semibold).foregroundStyle(accent).frame(minHeight: 44).accessibilityIdentifier("news-video-tv")
        }.font(.footnote).foregroundStyle(.secondary).buttonStyle(.plain)
    }
}

/// The TV or speaker the sound goes to, when it isn't this device.
@MainActor private final class SoundRoute: ObservableObject {
    @Published private(set) var tv: String?
    private var watching: Task<Void, Never>?
    init() {
        look()
        watching = Task { [weak self] in
            for await _ in NotificationCenter.default.notifications(named: AVAudioSession.routeChangeNotification).map({ _ in () }) { self?.look() }
        }
    }
    deinit { watching?.cancel() }
    private func look() {
        let name = AVAudioSession.sharedInstance().currentRoute.outputs.first { $0.portType == .airPlay }?.portName
        if tv != name { tv = name }
    }
}
private struct SoundRouteButton: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView { let view = AVRoutePickerView(); view.prioritizesVideoDevices = true; return view }
    func updateUIView(_ view: AVRoutePickerView, context: Context) {}
}

private struct NewsFilePlayer: View {
    let url: URL
    let onTV: Bool
    @State private var player: AVPlayer?
    var body: some View {
        ZStack { Color.black; if let player { VideoPlayer(player: player) } }
            .onAppear {
                guard player == nil else { return }
                try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
                let next = AVPlayer(url: url); next.allowsExternalPlayback = onTV; player = next; next.play()
            }
            .onDisappear { player?.pause() }
    }
}

/// The website's own player, without the windows it would like to open.
private struct NewsEmbeddedPlayer: UIViewRepresentable {
    let url: URL
    let page: URL
    let onTV: Bool
    let found: (URL) -> Void
    func makeCoordinator() -> Coordinator { Coordinator(host: url.host ?? "") }
    func makeUIView(context: Context) -> WKWebView {
        let settings = WKWebViewConfiguration()
        settings.allowsInlineMediaPlayback = true
        settings.allowsAirPlayForMediaPlayback = onTV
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
