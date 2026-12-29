#if DEBUG
import SwiftUI
import UIKit
import AnimeCore

/// Scrolls Home, Explore and My Library by itself, a fixed step for each frame,
/// and writes down how much of the main thread's time every frame took. Started
/// by `scripts/check-simulator.sh` with `--ui-measure-frames <file>`, without a
/// UI test: a test's questions about the screen cost more than the scrolling.
@MainActor final class FrameMeter: NSObject {
    static let shared = FrameMeter()
    static let file: String? = {
        let arguments = ProcessInfo.processInfo.arguments
        guard let place = arguments.firstIndex(of: "--ui-measure-frames"), arguments.indices.contains(place + 1) else { return nil }
        return arguments[place + 1]
    }()
    private weak var scroll: UIScrollView?
    private var link: CADisplayLink?
    private var costs: [Double] = []
    private var last: UInt64 = 0
    private var down = true
    private var finished: CheckedContinuation<Void, Never>?

    /// `--ui-slow-motion`: every movement at a fifth of its speed, for tests that take pictures of one.
    static func slowDown() {
        guard ProcessInfo.processInfo.arguments.contains("--ui-slow-motion") else { return }
        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes { scene.windows.forEach { $0.layer.speed = 0.2 } }
    }
    func run(_ navigation: AppNavigationStore) async {
        Self.slowDown()
        guard let file = Self.file else { return }
        var report = [String]()
        await rest(15)
        let short = ["Home", "Explore-Anime", "Explore-Manga", "Library"], long = ["Shelves-Anime", "Shelves-Local", "Anime", "Reading", "Local", "Source"]
        if DesignTourPreview.long { for seed in 0..<24 { _ = DesignTourPreview.picture(seed) } }
        for page in DesignTourPreview.long ? long : short {
            switch page {
            case "Home": navigation.selectedTab = .home
            case "Library": navigation.selectedTab = .library
            case "Shelves-Anime", "Shelves-Local":
                UserDefaults.standard.set((page == "Shelves-Anime" ? LibrarySection.anime : .saved).rawValue, forKey: LibrarySection.storageKey)
                navigation.selectedTab = .library
            case "Anime": open(navigation) { PhoneLibraryList(section: .anime, list: LibraryStatus.watching.rawValue) }
            case "Reading": open(navigation) { PhoneLibraryList(section: .written, list: MangaBakaReadingStatus.reading.rawValue) }
            case "Local": open(navigation) { PhoneLibraryList(section: .saved, list: "") }
            case "Source": open(navigation) { MangaSourceBrowseView(source: MangaTrackingPreview.title(0).source) }
            default:
                UserDefaults.standard.set(page == "Explore-Manga" ? "written" : "anime", forKey: "app.mediaSection")
                navigation.selectedTab = .explore
            }
            await rest(10)
            guard let scroll = longestPage() else { report.append("\(page): no page to scroll"); continue }
            self.scroll = scroll
            try? page.write(toFile: file + "." + page, atomically: true, encoding: .utf8)
            // The first way down shows what is only built once, the others what every frame costs.
            var first = [Double](), later = [Double]()
            for pass in 0..<(DesignTourPreview.long ? 3 : 4) {
                let costs = await sweep(down: pass % 2 == 0)
                if pass == 0 { first = costs } else { later += costs }
                await rest(1)
            }
            report.append("\(page), \(Int(scroll.contentSize.height)) pt: first \(summary(first)); then \(summary(later))")
        }
        try? (report.joined(separator: "\n") + "\n").write(toFile: file, atomically: true, encoding: .utf8)
    }
    /// A list or a source on My Library's stack, as a tap opens it.
    private func open(_ navigation: AppNavigationStore, @ViewBuilder _ page: @escaping () -> some View) {
        navigation.selectedTab = .library
        navigation.library.path = NavigationPath()
        navigation.library.path.append(PageRoute(id: UUID(), inDetail: false, split: false, page: { AnyView(page()) }))
    }
    private func rest(_ seconds: Double) async { try? await Task.sleep(for: .seconds(seconds)) }
    private func sweep(down: Bool) async -> [Double] {
        self.down = down; costs = []; last = 0
        await withCheckedContinuation { done in
            finished = done
            let link = CADisplayLink(target: self, selector: #selector(step))
            link.add(to: .main, forMode: .common); self.link = link
        }
        return costs
    }
    /// The processor time since the frame before, so a busy Mac doesn't count.
    @objc private func step() {
        let now = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
        if last > 0 { costs.append(Double(now - last) / 1_000_000) }
        last = now
        guard let scroll else { return stop() }
        let top = -scroll.adjustedContentInset.top, bottom = max(top, scroll.contentSize.height + scroll.adjustedContentInset.bottom - scroll.bounds.height)
        let next = min(bottom, max(top, scroll.contentOffset.y + (down ? 30 : -30)))
        if next == scroll.contentOffset.y || costs.count > (DesignTourPreview.long ? 400 : 900) { return stop() }
        scroll.contentOffset.y = next
    }
    private func stop() {
        link?.invalidate(); link = nil
        finished?.resume(); finished = nil
    }
    private func longestPage() -> UIScrollView? {
        let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
        var found: [UIScrollView] = []
        func look(_ view: UIView) {
            guard !view.isHidden, view.alpha > 0.01 else { return }
            if let scroll = view as? UIScrollView, scroll.bounds.width > 250, scroll.contentSize.height > scroll.bounds.height + 100 { found.append(scroll) }
            view.subviews.forEach(look)
        }
        windows.forEach(look)
        return found.max { $0.contentSize.height < $1.contentSize.height }
    }
    private func summary(_ costs: [Double]) -> String {
        guard !costs.isEmpty else { return "nothing" }
        let sorted = costs.sorted()
        func text(_ value: Double) -> String { String(format: "%.1f", value) }
        let mean = costs.reduce(0, +) / Double(costs.count)
        return "\(costs.count) frames, mean \(text(mean)) ms, half under \(text(sorted[costs.count / 2])), 95% under \(text(sorted[costs.count * 95 / 100])), "
            + "longest \(text(sorted[costs.count - 1])), \(costs.filter { $0 > 8 }.count) over 8 ms, \(costs.filter { $0 > 16 }.count) over 16 ms"
    }
}
#endif
