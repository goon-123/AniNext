#if DEBUG && targetEnvironment(simulator) && arch(x86_64)
import Darwin
import UIKit

/// Names the code that keeps the main thread busy, for the UI tests that ask
/// with `--ui-main-thread-sampler`. While the main thread doesn't answer for a
/// quarter of a second, its call stack is noted every few milliseconds. The
/// tests read the longest stretch from a label too small to see.
enum MainThreadSampler {
    static let isOn = CommandLine.arguments.contains("--ui-main-thread-sampler")
    private static let depth = 160, limit = 400
    private static let stacks = UnsafeMutablePointer<UInt64>.allocate(capacity: depth * limit)
    private static let depths = UnsafeMutablePointer<Int>.allocate(capacity: limit)
    nonisolated(unsafe) private static var beat = 0
    nonisolated(unsafe) private static var main: thread_t = 0
    @MainActor private static var started = false
    @MainActor private static let label: UILabel = {
        let label = UILabel(frame: CGRect(x: 4, y: 0, width: 2, height: 2))
        label.font = .systemFont(ofSize: 1); label.alpha = 0.02
        label.isAccessibilityElement = true; label.accessibilityIdentifier = "main-thread-sampler"
        return label
    }()

    @MainActor static func start(in window: UIWindow?) {
        guard isOn, let window else { return }
        if label.window !== window { window.addSubview(label) }
        guard !started else { return }
        started = true; main = mach_thread_self()
        let thread = Thread { watch() }
        thread.qualityOfService = .userInteractive; thread.start()
    }
    private static func watch() {
        var asked = 0
        while true {
            asked += 1
            let ask = asked, began = CACurrentMediaTime()
            DispatchQueue.main.async { beat = ask }
            var count = 0
            while beat != ask {
                usleep(4_000)
                if CACurrentMediaTime() - began > 0.06, count < limit { sample(count); count += 1 }
            }
            let blocked = CACurrentMediaTime() - began
            if blocked > 0.25 { report(count, blocked) }
            usleep(15_000)
        }
    }
    /// Nothing here may take a lock: the main thread stands still and may hold it.
    private static func sample(_ index: Int) {
        guard thread_suspend(main) == KERN_SUCCESS else { depths[index] = 0; return }
        var state = x86_thread_state64_t()
        var size = mach_msg_type_number_t(MemoryLayout<x86_thread_state64_t>.size / MemoryLayout<natural_t>.size)
        let read = withUnsafeMutablePointer(to: &state) { pointer in
            pointer.withMemoryRebound(to: natural_t.self, capacity: Int(size)) { thread_get_state(main, x86_THREAD_STATE64, $0, &size) }
        }
        var count = 0
        if read == KERN_SUCCESS {
            let row = stacks + index * depth
            row[0] = state.__rip; count = 1
            var frame = state.__rbp
            var pair: (UInt64, UInt64) = (0, 0)
            while count < depth, frame > 4096 {
                var copied: vm_size_t = 0
                let result = withUnsafeMutablePointer(to: &pair) { vm_read_overwrite(mach_task_self_, vm_address_t(frame), 16, vm_address_t(UInt(bitPattern: $0)), &copied) }
                guard result == KERN_SUCCESS, copied == 16, pair.1 != 0 else { break }
                row[count] = pair.1; count += 1
                guard pair.0 > frame else { break }
                frame = pair.0
            }
        }
        depths[index] = count
        thread_resume(main)
    }
    private static func report(_ samples: Int, _ blocked: Double) {
        var names: [UInt64: String] = [:], counts: [String: Int] = [:]
        for index in 0..<samples {
            var seen = Set<String>()
            for level in 0..<depths[index] {
                let address = stacks[index * depth + level]
                let name = names[address] ?? {
                    var info = Dl_info()
                    guard dladdr(UnsafeRawPointer(bitPattern: UInt(address)), &info) != 0 else { return "?" }
                    let image = info.dli_fname.map { String(cString: $0).split(separator: "/").last.map(String.init) ?? "" } ?? ""
                    return image + " " + (info.dli_sname.map { String(cString: $0) } ?? "?")
                }()
                names[address] = name
                if seen.insert(name).inserted { counts[name, default: 0] += 1 }
            }
        }
        // AniNext's own code first, then the system's, each with how many of the samples it was in.
        let own = counts.filter { $0.key.hasPrefix("AnimeCompanion") || $0.key.hasPrefix("AniNext") }.sorted { $0.value > $1.value }.prefix(45)
        let system = counts.filter { !$0.key.hasPrefix("AnimeCompanion") && !$0.key.hasPrefix("AniNext") && $0.value < samples }.sorted { $0.value > $1.value }.prefix(45)
        let text = "BLOCKED \(Int(blocked * 1000)) ms, \(samples) samples\n" + (Array(own) + Array(system)).map { "\($0.value) \($0.key.prefix(260))" }.joined(separator: "\n")
        DispatchQueue.main.async { label.accessibilityLabel = String(((label.accessibilityLabel ?? "") + "\n" + text).suffix(24_000)) }
    }
}
#endif
