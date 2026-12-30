#if DEBUG
import Combine
import Foundation

/// Notes which of the app's shared lists change, and from where, while
/// `ScrollProfileUITests` scrolls. Every change has the pages that use the list
/// worked out again, also on tabs that aren't showing.
@MainActor
final class StoreChangeLog {
    static let shared = StoreChangeLog()
    static let isOn = ProcessInfo.processInfo.arguments.contains("--ui-log-store-changes")
    private let file = URL(fileURLWithPath: "/tmp/aninext-scroll/changes.txt")
    private var watching: Set<AnyCancellable> = []

    func watch(_ stores: [any ObservableObject]) {
        guard Self.isOn, watching.isEmpty else { return }
        for store in stores { watch(store) }
        NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification).sink { [weak self] _ in
            let stack = Thread.callStackSymbols
            Task { @MainActor in self?.write("UserDefaults", stack) }
        }.store(in: &watching)
    }
    private func watch<Store: ObservableObject>(_ store: Store) {
        let name = String(describing: Store.self)
        store.objectWillChange.sink { [weak self] _ in
            let stack = Thread.callStackSymbols
            MainActor.assumeIsolated { self?.write(name, stack) }
        }.store(in: &watching)
    }
    private func write(_ name: String, _ stack: [String]) {
        // "3   AnimeCompanion.debug.dylib   0x0000 $s14AnimeCompanion… + 12"
        var callers: [String] = []
        for line in stack {
            let parts = line.split(separator: " ", omittingEmptySubsequences: true)
            guard parts.count > 3, parts[1].hasPrefix("AnimeCompanion"), !parts[3].contains("StoreChangeLog") else { continue }
            callers.append(String(parts[3]))
            if callers.count == 4 { break }
        }
        let line = "\(name) < \(callers.joined(separator: " < "))\n"
        guard let handle = try? FileHandle(forWritingTo: file) else {
            try? Data(line.utf8).write(to: file)
            return
        }
        defer { try? handle.close() }
        _ = try? handle.seekToEnd()
        try? handle.write(contentsOf: Data(line.utf8))
    }
}
#endif
