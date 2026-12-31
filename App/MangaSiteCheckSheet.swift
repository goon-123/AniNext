import UIKit
import WebKit
import AnimeCore

/// A source's own site check, on screen for the person to complete.
///
/// Some extensions (MangaCloud, Comix) draw Cloudflare's check in a page of
/// their own and take the result from that page, so passing the check on the
/// website does not help them. The runtime marks such a page as a check; it
/// is never run out of sight. The page's own web view is shown here, and the
/// sheet closes when the source is done with it. Nothing here answers the
/// check: the person does, or Cloudflare lets them through.
@MainActor
enum MangaSiteCheckSheet {
    /// The screen to present over, while AniNext is in front.
    static func topController() -> UIViewController? {
        guard UIApplication.shared.applicationState == .active else { return nil }
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard let scene = scenes.first(where: { $0.activationState == .foregroundActive }),
              let window = scene.windows.first(where: \.isKeyWindow) ?? scene.windows.first,
              var top = window.rootViewController else { return nil }
        while let next = top.presentedViewController, !next.isBeingDismissed { top = next }
        return top
    }

    /// Shows the page; throws when no one could see it (AniNext in the
    /// background, or a check run that nobody is watching).
    ///
    /// `quiet`: the page stays empty until Cloudflare wants a tap, which is
    /// most of the time never. The sheet says so instead of showing a blank page.
    static func present(_ web: WKWebView, quiet: Bool = false, onClose: @escaping @MainActor () -> Void) throws -> UIViewController {
        guard let top = topController() else { throw MangaExtensionError.websiteVerification }
        let sheet = UINavigationController(rootViewController: MangaSiteCheckController(web: web, quiet: quiet, onClose: onClose))
        // Only Cancel closes it: a swipe would leave the source waiting.
        sheet.isModalInPresentation = true
        if quiet {
            sheet.sheetPresentationController?.detents = [.medium(), .large()]
            sheet.sheetPresentationController?.prefersScrollingExpandsWhenScrolledToEdge = false
        }
        sheet.view.accessibilityIdentifier = "manga-site-check"
        top.present(sheet, animated: true)
        return sheet
    }
    /// The page asks for a tap (true) or is busy by itself again (false).
    static func wantsTap(_ value: Bool, in sheet: UIViewController?) {
        ((sheet as? UINavigationController)?.viewControllers.first as? MangaSiteCheckController)?.setWantsTap(value)
    }
}

private final class MangaSiteCheckController: UIViewController {
    private let web: WKWebView
    private let quiet: Bool
    private let onClose: @MainActor () -> Void
    private let spinner = UIActivityIndicatorView(style: .large)
    private let headline = UILabel()
    private let detail = UILabel()
    private var wantsTap = false
    private var middle: NSLayoutConstraint?
    private var top: NSLayoutConstraint?
    init(web: WKWebView, quiet: Bool, onClose: @escaping @MainActor () -> Void) {
        self.web = web; self.quiet = quiet; self.onClose = onClose
        super.init(nibName: nil, bundle: nil)
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = L("Site check")
        view.backgroundColor = .systemBackground
        let cancel = UIBarButtonItem(systemItem: .cancel, primaryAction: UIAction { [weak self] _ in self?.onClose() })
        cancel.accessibilityIdentifier = "manga-site-check-cancel"
        navigationItem.leftBarButtonItem = cancel
        if quiet { layOutQuietly(); return }

        let notice = UILabel()
        notice.text = L("Tap the checkbox if one appears. This window closes when the source finishes verifying.")
        notice.font = .preferredFont(forTextStyle: .footnote)
        notice.adjustsFontForContentSizeCategory = true
        notice.numberOfLines = 0
        notice.textColor = .secondaryLabel
        notice.accessibilityIdentifier = "manga-site-check-notice"
        let banner = UIView()
        banner.backgroundColor = .secondarySystemBackground
        for item in [banner, notice, web] as [UIView] { item.translatesAutoresizingMaskIntoConstraints = false }
        banner.addSubview(notice)
        view.addSubview(banner)
        view.addSubview(web)
        let guide = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            banner.topAnchor.constraint(equalTo: guide.topAnchor),
            banner.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            banner.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            notice.topAnchor.constraint(equalTo: banner.topAnchor, constant: 12),
            notice.bottomAnchor.constraint(equalTo: banner.bottomAnchor, constant: -12),
            notice.leadingAnchor.constraint(equalTo: guide.leadingAnchor, constant: 16),
            notice.trailingAnchor.constraint(equalTo: guide.trailingAnchor, constant: -16),
            web.topAnchor.constraint(equalTo: banner.bottomAnchor),
            web.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            web.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            web.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
    }

    /// The page fills the sheet, see-through, and AniNext's words stand where it
    /// is empty: in the middle while nothing is asked, at the top once a box is there.
    private func layOutQuietly() {
        web.isOpaque = false
        web.backgroundColor = .clear
        web.scrollView.backgroundColor = .clear
        headline.font = UIFontMetrics(forTextStyle: .title3).scaledFont(for: .systemFont(ofSize: 20, weight: .semibold))
        detail.font = .preferredFont(forTextStyle: .subheadline)
        detail.textColor = .secondaryLabel
        for label in [headline, detail] { label.numberOfLines = 0; label.textAlignment = .center; label.adjustsFontForContentSizeCategory = true }
        headline.accessibilityIdentifier = "manga-site-check-notice"
        spinner.startAnimating()
        let words = UIStackView(arrangedSubviews: [spinner, headline, detail])
        words.axis = .vertical; words.alignment = .center; words.spacing = 8
        words.setCustomSpacing(18, after: spinner)
        // Taps always reach the page.
        words.isUserInteractionEnabled = false
        for item in [web, words] as [UIView] { item.translatesAutoresizingMaskIntoConstraints = false; view.addSubview(item) }
        let guide = view.safeAreaLayoutGuide
        middle = words.centerYAnchor.constraint(equalTo: guide.centerYAnchor)
        top = words.topAnchor.constraint(equalTo: guide.topAnchor, constant: 14)
        NSLayoutConstraint.activate([
            web.topAnchor.constraint(equalTo: guide.topAnchor),
            web.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            web.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            web.bottomAnchor.constraint(equalTo: guide.bottomAnchor),
            words.leadingAnchor.constraint(equalTo: guide.leadingAnchor, constant: 28),
            words.trailingAnchor.constraint(equalTo: guide.trailingAnchor, constant: -28),
        ])
        say()
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(8))
            guard let self, !self.wantsTap else { return }
            self.detail.text = L("Still checking. A slow connection makes this take longer. There is nothing to tap yet.")
        }
    }
    private func say() {
        headline.text = wantsTap ? L("Tap the box to go on") : L("The site is checking your connection")
        detail.text = wantsTap ? L("This closes by itself right after.") : L("There is nothing to tap yet. This closes by itself when it's done.")
        spinner.isHidden = wantsTap
        middle?.isActive = false; top?.isActive = false
        (wantsTap ? top : middle)?.isActive = true
    }
    func setWantsTap(_ value: Bool) {
        guard quiet, isViewLoaded, value != wantsTap else { return }
        wantsTap = value
        UIView.animate(withDuration: UIAccessibility.isReduceMotionEnabled ? 0 : 0.25) { self.say(); self.view.layoutIfNeeded() }
        UIAccessibility.post(notification: .screenChanged, argument: value ? web : headline)
    }
}

#if DEBUG
/// `--ui-site-check-preview`: a check of our own, drawn by a page of our own, in the
/// window a source's check comes in. It asks for a tap after fifteen seconds.
@MainActor
enum MangaSiteCheckPreview {
    static func run() async {
        guard ProcessInfo.processInfo.arguments.contains("--ui-site-check-preview") else { return }
        // A slow simulator isn't in front yet when the app has drawn its first page.
        repeat { try? await Task.sleep(for: .seconds(2)) } while MangaSiteCheckSheet.topController() == nil && !Task.isCancelled
        let page = """
        <!doctype html><meta name=viewport content='width=device-width, initial-scale=1'>
        <style>html,body{margin:0;width:100%;height:100%;background:transparent;display:flex;justify-content:center;align-items:center}
        button{font:17px -apple-system;padding:20px 60px 20px 22px;background:#fafafa;color:#222;border:1px solid #ddd;border-radius:3px}</style>
        <div id=box data-appearance='interaction-only'></div>
        <script>setTimeout(() => {
          const box = document.createElement('button'); box.textContent = 'Owned test box';
          box.onclick = () => window.turnstileBridge.postMessage('token:owned');
          document.getElementById('box').append(box); window.turnstileBridge.postMessage('show');
        }, 15000)</script>
        """
        let command = MangaBrowserCommand(op: "load", id: 1, url: "https://example.org/", html: page, bridges: ["turnstileBridge"], check: true)
        guard let url = URL(string: "https://example.org/"),
              let session = try? MangaBrowserSession(sourceKey: "owned-check-" + UUID().uuidString, command: command, url: url) else { return }
        try? session.presentCheck(onCheck: nil)
        for _ in 0..<1200 where !Task.isCancelled {
            if (await session.next())["message"] as? String == "token:owned" { break }
        }
        await session.close()
    }
}
#endif
