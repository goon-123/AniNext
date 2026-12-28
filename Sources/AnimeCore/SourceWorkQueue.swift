import Foundation

/// Runs the work of installed sources. One source does one thing at a time,
/// so its cache files and website session keep their order; different sources
/// run together. What someone is waiting for has places of its own and goes
/// first: covers, searches and refreshes of other sources never hold it up.
public final class SourceWorkQueue: @unchecked Sendable {
    public enum Urgency: Int, Comparable, Sendable {
        /// Covers and refreshes behind the scenes.
        case quiet
        /// A search through many sources.
        case search
        /// The next chapter of the one being read.
        case reading
        /// Someone opened it and is waiting.
        case waiting
        public static func < (one: Urgency, other: Urgency) -> Bool { one.rawValue < other.rawValue }
    }
    private struct Job {
        let id: Int
        let source: String?
        let urgency: Urgency
        let work: @Sendable () -> Void
    }
    private let lock = NSLock()
    private let quietAtOnce: Int
    private let waitingAtOnce: Int
    private let run: @Sendable (@escaping @Sendable () -> Void) -> Void
    private var jobs: [Job] = []
    private var busy = Set<String>()
    private var quiet = 0, waiting = 0, next = 0

    /// `run` starts work away from the caller.
    public init(quietAtOnce: Int = 4, waitingAtOnce: Int = 3,
                run: @escaping @Sendable (@escaping @Sendable () -> Void) -> Void = { DispatchQueue.global(qos: .userInitiated).async(execute: $0) }) {
        self.quietAtOnce = quietAtOnce; self.waitingAtOnce = waitingAtOnce; self.run = run
    }

    /// A job without a source waits for no other. Returns what `cancel` takes.
    @discardableResult
    public func add(source: String?, urgency: Urgency, work: @escaping @Sendable () -> Void) -> Int {
        lock.lock()
        next += 1
        let id = next
        jobs.append(Job(id: id, source: source, urgency: urgency, work: work))
        lock.unlock()
        advance()
        return id
    }
    /// Work nobody wants any more doesn't wait for its turn: it runs at once,
    /// beside the others, to tell its caller that it was cancelled.
    public func cancel(_ id: Int) {
        lock.lock()
        let job = jobs.firstIndex { $0.id == id }.map { jobs.remove(at: $0) }
        lock.unlock()
        if let job { run(job.work) }
    }
    /// Jobs that haven't started.
    var pending: Int { lock.lock(); defer { lock.unlock() }; return jobs.count }

    private func advance() {
        while let job = take() {
            run { [self] in
                job.work()
                finished(job)
            }
        }
    }
    private func take() -> Job? {
        lock.lock(); defer { lock.unlock() }
        var best: Int?
        for (index, job) in jobs.enumerated() {
            if let source = job.source, busy.contains(source) { continue }
            guard job.urgency == .waiting ? waiting < waitingAtOnce : quiet < quietAtOnce else { continue }
            // The first of the most urgent.
            if let current = best, jobs[current].urgency >= job.urgency { continue }
            best = index
        }
        guard let best else { return nil }
        let job = jobs.remove(at: best)
        if let source = job.source { busy.insert(source) }
        if job.urgency == .waiting { waiting += 1 } else { quiet += 1 }
        return job
    }
    private func finished(_ job: Job) {
        lock.lock()
        if let source = job.source { busy.remove(source) }
        if job.urgency == .waiting { waiting -= 1 } else { quiet -= 1 }
        lock.unlock()
        advance()
    }
}
