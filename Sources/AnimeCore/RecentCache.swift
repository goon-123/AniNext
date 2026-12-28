import Foundation

/// Values kept in memory by how lately they were used, within a count and a
/// cost. Unlike `NSCache` it isn't emptied when the app goes to the background,
/// so pictures are still there when the person comes back. Finding, adding and
/// dropping a value take the same short time however many there are, because
/// views ask for pictures while the page scrolls. Safe to use from any thread.
public final class RecentCache<Key: Hashable, Value>: @unchecked Sendable {
    private final class Node {
        let key: Key
        let value: Value
        let cost: Int
        var newer: Node?
        weak var older: Node?
        init(key: Key, value: Value, cost: Int) { self.key = key; self.value = value; self.cost = cost }
    }
    private let lock = NSLock()
    private let maximumCount: Int
    private let maximumCost: Int
    private var nodes: [Key: Node] = [:]
    private var newest: Node?
    private var oldest: Node?
    private var total = 0

    public init(maximumCount: Int, maximumCost: Int) {
        self.maximumCount = max(0, maximumCount); self.maximumCost = max(0, maximumCost)
    }
    public var count: Int { lock.withLock { nodes.count } }
    public var totalCost: Int { lock.withLock { total } }

    public func value(for key: Key) -> Value? {
        lock.withLock {
            guard let node = nodes[key] else { return nil }
            if node !== newest { unlink(node); link(node) }
            return node.value
        }
    }
    public func insert(_ value: Value, for key: Key, cost: Int) {
        lock.withLock {
            if let old = nodes[key] { drop(old) }
            guard maximumCount > 0, cost >= 0, cost <= maximumCost else { return }
            let node = Node(key: key, value: value, cost: cost)
            nodes[key] = node; total += cost; link(node)
            shrink(count: maximumCount, cost: maximumCost)
        }
    }
    public func remove(_ key: Key) { lock.withLock { if let node = nodes[key] { drop(node) } } }
    public func removeAll() { lock.withLock { shrink(count: 0, cost: 0) } }
    /// Keeps the latest values up to this cost, for example while the app is in the background.
    public func trim(toCost cost: Int) { lock.withLock { shrink(count: maximumCount, cost: max(0, cost)) } }

    // MARK: Under the lock

    private func shrink(count: Int, cost: Int) {
        while nodes.count > count || total > cost, let last = oldest { drop(last) }
    }
    private func drop(_ node: Node) { unlink(node); nodes[node.key] = nil; total -= node.cost }
    private func link(_ node: Node) {
        node.older = newest; newest?.newer = node; newest = node
        if oldest == nil { oldest = node }
    }
    private func unlink(_ node: Node) {
        let newer = node.newer, older = node.older
        older?.newer = newer; newer?.older = older
        if newest === node { newest = older }
        if oldest === node { oldest = newer }
        node.newer = nil; node.older = nil
    }
}
