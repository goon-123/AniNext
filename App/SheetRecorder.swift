#if DEBUG
import SwiftUI
import UIKit

/// What happens around an open sheet, for the UI tests that ask with
/// `--ui-sheet-recorder <file>`: pages that start over, windows and sheets
/// that come and go, tabs that are built again.
@MainActor enum SheetRecorder {
    private static let file: URL? = {
        let all = CommandLine.arguments
        guard let at = all.firstIndex(of: "--ui-sheet-recorder"), all.indices.contains(at + 1) else { return nil }
        return URL(fileURLWithPath: all[at + 1])
    }()
    private static var lines: [String] = []
    private static var last: [String] = []
    private static var pages = 0
    private static var watcher: Timer?

    static func nextPage() -> Int { pages += 1; return pages }
    static func note(_ text: String) {
        guard let file else { return }
        lines.append(String(format: "%.2f ", CACurrentMediaTime()) + text)
        try? lines.joined(separator: "\n").write(to: file, atomically: true, encoding: .utf8)
        guard watcher == nil else { return }
        let timer = Timer(timeInterval: 0.05, repeats: true) { _ in MainActor.assumeIsolated { look() } }
        RunLoop.main.add(timer, forMode: .common); watcher = timer
    }
    static func difference(_ first: Any, _ second: Any) -> String {
        let pairs = zip(Mirror(reflecting: first).children, Mirror(reflecting: second).children)
        return pairs.map { ($0.0.label ?? "", "\($0.0.value)", "\($0.1.value)") }.filter { $0.1 != $0.2 }
            .map { "\($0.0) \($0.1) > \($0.2)" }.joined(separator: ", ")
    }
    private static func name(_ thing: Any) -> String { String(String(describing: type(of: thing)).prefix(44)) }
    private static func look() {
        var now: [String] = []
        for scene in UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }) {
            now.append("scene \(scene.activationState.rawValue)")
            for window in scene.windows {
                var chain: [String] = [], next = window.rootViewController
                while let controller = next {
                    let state = controller.isBeingPresented ? " coming" : controller.isBeingDismissed ? " going" : ""
                    chain.append(name(controller) + state); next = controller.presentedViewController
                }
                now.append("\(name(window))\(window.isKeyWindow ? " key" : "")\(window.isHidden ? " hidden" : ""): \(chain.joined(separator: " / ")) + \(window.subviews.map { name($0) }.joined(separator: ", "))")
            }
        }
        guard now != last else { return }
        for line in now where !last.contains(line) { note("  now " + line) }
        for line in last where !now.contains(line) { note("  gone " + line) }
        last = now
    }
}
/// Gets a new number when the page it's on starts over.
struct SheetRecorderMark: ViewModifier {
    @State private var number = 0
    func body(content: Content) -> some View {
        content.onAppear {
            if number == 0 { number = SheetRecorder.nextPage() }
            SheetRecorder.note("page \(number) appears")
        }.onDisappear { SheetRecorder.note("page \(number) disappears") }
    }
}
#endif
