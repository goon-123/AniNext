import SwiftUI
import UIKit
import AnimeCore

/// Observe the enclosing vertical scroll view, rather than a footer's estimated
/// SwiftUI frame. Also works on iOS 17 and with large lazy poster grids.
struct DiscoveryScrollObserver: UIViewRepresentable {
    /// How far above the end counts as near it, in points.
    var ahead: Double = 400
    let positionChanged: (Bool, Bool) -> Void

    func makeUIView(context: Context) -> Probe { let view = Probe(positionChanged: positionChanged); view.ahead = ahead; return view }
    func updateUIView(_ view: Probe, context: Context) {
        view.positionChanged = positionChanged; view.ahead = ahead
        // Completion of a page/filter scan may leave the viewport near the end
        // without changing its offset. Re-evaluate after SwiftUI lays out content.
        view.scheduleReport()
    }
    static func dismantleUIView(_ view: Probe, coordinator: ()) { view.detach() }

    final class Probe: UIView {
        var positionChanged: (Bool, Bool) -> Void
        var ahead = 400.0
        private weak var scroll: UIScrollView?
        private var observations: [NSKeyValueObservation] = []
        private var reportScheduled = false
        private var userContinued = false

        init(positionChanged: @escaping (Bool, Bool) -> Void) {
            self.positionChanged = positionChanged
            super.init(frame: .zero)
            isUserInteractionEnabled = false; isAccessibilityElement = false
        }
        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
        override func didMoveToWindow() {
            super.didMoveToWindow()
            if window == nil { detach() } else { scheduleReport() }
        }
        override func didMoveToSuperview() { super.didMoveToSuperview(); scheduleReport() }
        func detach() {
            scroll?.panGestureRecognizer.removeTarget(self, action: #selector(panChanged(_:)))
            observations.removeAll(); scroll = nil
        }
        func scheduleReport() {
            guard !reportScheduled else { return }
            reportScheduled = true
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.reportScheduled = false
                guard self.window != nil else { return }
                self.attachIfNeeded()
                guard let scroll = self.scroll else { return }
                let nearEnd = DiscoveryPaginationPolicy.isNearEnd(offset: Double(scroll.contentOffset.y),
                    viewport: Double(scroll.bounds.height), content: Double(scroll.contentSize.height),
                    bottomInset: Double(scroll.adjustedContentInset.bottom), ahead: self.ahead)
                let continued = self.userContinued; self.userContinued = false
                self.positionChanged(nearEnd, continued)
            }
        }
        private func attachIfNeeded() {
            var ancestor = superview
            while let view = ancestor {
                if let found = view as? UIScrollView {
                    guard scroll !== found else { return }
                    detach(); scroll = found
                    observations = [
                        found.observe(\.contentOffset, options: [.new]) { [weak self] _, _ in Task { @MainActor in self?.scheduleReport() } },
                        found.observe(\.contentSize, options: [.new]) { [weak self] _, _ in Task { @MainActor in self?.scheduleReport() } },
                        found.observe(\.bounds, options: [.new]) { [weak self] _, _ in Task { @MainActor in self?.scheduleReport() } }
                    ]
                    found.panGestureRecognizer.addTarget(self, action: #selector(panChanged(_:)))
                    return
                }
                ancestor = view.superview
            }
        }
        @objc private func panChanged(_ pan: UIPanGestureRecognizer) {
            if pan.state == .ended, pan.translation(in: scroll).y < -20 {
                userContinued = true; scheduleReport()
            }
        }
    }
}

/// Requests the next page once for each cursor near the end of a scroll view.
/// Showing a spinner or scrolling away leaves an in-flight request running.
struct AutomaticPageFooter<Cursor: Equatable>: View {
    let cursor: Cursor
    let ready: Bool
    /// Ask this far before the end, in points: early enough that the end is never seen.
    var ahead: Double = 400
    let load: @MainActor () async -> Void
    /// The page whose end was near when the list was last measured. A list that
    /// just grew is measured again before the next page is asked for: an empty
    /// one is always at its end, and used to ask for two pages at once.
    @State private var nearEnd: Cursor?
    @State private var requested: Cursor?
    @State private var task: Task<Void, Never>?

    var body: some View {
        Color.clear.frame(height: 1)
            .accessibilityHidden(true)
            .background {
                DiscoveryScrollObserver(ahead: ahead) { near, _ in
                    let measured: Cursor? = near ? cursor : nil
                    if nearEnd != measured { nearEnd = measured }
                }
            }
            .onChange(of: ready && nearEnd == cursor ? cursor : nil, initial: true) { _, next in
                guard let next, requested != next else { return }
                requested = next
                task?.cancel()
                task = Task { await load() }
            }
            .onDisappear {
                task?.cancel()
                task = nil
                requested = nil
                nearEnd = nil
            }
    }
}
