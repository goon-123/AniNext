import Foundation

/// Foreground sync is asynchronous work owned by the app session, rather than
/// by a screen's task. A pass runs when the app opens or returns, and when
/// something asks for one: nothing is checked by the clock. Returning while a
/// pass is still running queues one fresh check. Requests coalesce without
/// running overlapping file transfers.
@MainActor
public final class DeviceSyncScheduler {
    private let operation: @MainActor @Sendable () async -> Void
    private var active = false
    private var stopped = false
    private var requestedAgain = false
    private var running: Task<Void, Never>?

    public init(operation: @escaping @MainActor @Sendable () async -> Void) { self.operation = operation }
    public func activate() {
        guard !stopped else { return }
        active = true
        requestNow()
    }
    public func deactivate() {
        active = false; requestedAgain = false
        // Let an in-flight pass finish its journal safely. iOS may suspend the
        // process; its next activation resumes from the durable local journal.
    }
    public func requestNow() {
        guard active, !stopped else { return }
        guard running == nil else { requestedAgain = true; return }
        running = Task { [weak self] in
            guard let self else { return }
            repeat {
                self.requestedAgain = false
                await self.operation()
            } while self.active && !self.stopped && self.requestedAgain && !Task.isCancelled
            self.running = nil
        }
    }
    public func waitForCurrentSync() async { await running?.value }
    public func stop() {
        stopped = true; deactivate(); running?.cancel()
    }
}
