import SwiftUI
import WebKit
import AnimeCore

/// A story's video, played where the story is. YouTube's own player shows it.
struct NewsTrailerPlayer: View {
    @Environment(\.openURL) private var openURL
    let trailer: Trailer
    let close: () -> Void
    @State private var onTV = false
    var body: some View {
        VStack(spacing: 0) {
            NewsVideoFrame(id: trailer.id ?? "", onTV: onTV).id(onTV).aspectRatio(16 / 9, contentMode: .fit).background(.black)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous)).accessibilityLabel("Trailer").accessibilityIdentifier("news-trailer")
            HStack {
                if let url = trailer.url { Button("Open in YouTube") { openURL(url) } }
                Spacer()
                Button("Close", action: close).accessibilityIdentifier("news-trailer-close")
            }.font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accent).buttonStyle(.plain).frame(minHeight: 44)
            VideoPlace(onTV: $onTV, accent: Theme.accent)
        }.onAppear { NewsListening.shared.stop() }
    }
}

/// YouTube's player alone. It only goes to a TV when asked to.
struct NewsVideoFrame: UIViewRepresentable {
    let id: String
    var onTV = false
    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeUIView(context: Context) -> WKWebView {
        let settings = WKWebViewConfiguration()
        settings.allowsInlineMediaPlayback = true
        settings.allowsAirPlayForMediaPlayback = onTV
        settings.preferences.isElementFullscreenEnabled = true
        settings.mediaTypesRequiringUserActionForPlayback = []
        settings.websiteDataStore = .nonPersistent()
        let view = WKWebView(frame: .zero, configuration: settings)
        view.navigationDelegate = context.coordinator; view.uiDelegate = context.coordinator
        view.isOpaque = false; view.backgroundColor = .black; view.scrollView.isScrollEnabled = false
        guard id.range(of: "^[A-Za-z0-9_-]{6,20}$", options: .regularExpression) != nil else { return view }
        // YouTube only plays for an app that says which one it is.
        let home = URL(string: "https://" + (Bundle.main.bundleIdentifier ?? "com.animecompanion.ios").lowercased())
        view.loadHTMLString("""
        <!doctype html><meta name="viewport" content="width=device-width,initial-scale=1">
        <meta name="referrer" content="strict-origin-when-cross-origin">
        <style>html,body{margin:0;height:100%;background:#000}iframe{position:fixed;inset:0;width:100%;height:100%;border:0}</style>
        <iframe src="https://www.youtube-nocookie.com/embed/\(id)?playsinline=1&autoplay=1&rel=0" allow="autoplay; encrypted-media; picture-in-picture; fullscreen" allowfullscreen referrerpolicy="strict-origin-when-cross-origin"></iframe>
        """, baseURL: home)
        return view
    }
    func updateUIView(_ view: WKWebView, context: Context) {}
    static func dismantleUIView(_ view: WKWebView, coordinator: Coordinator) { view.stopLoading(); view.loadHTMLString("", baseURL: nil) }

    /// Links in the player open outside: this small frame only plays.
    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            if action.navigationType == .linkActivated, action.targetFrame?.isMainFrame != false {
                if let url = action.request.url { UIApplication.shared.open(url) }
                decisionHandler(.cancel)
            } else { decisionHandler(.allow) }
        }
        func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
            if let url = action.request.url, url.scheme == "https" { UIApplication.shared.open(url) }
            return nil
        }
    }
}
