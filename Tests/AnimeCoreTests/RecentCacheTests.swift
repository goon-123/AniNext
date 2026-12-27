import XCTest
@testable import AnimeCore

final class RecentCacheTests: XCTestCase {
    func testTheLeastRecentlyUsedValuesLeaveFirst() {
        let cache = RecentCache<String, Int>(maximumCount: 3, maximumCost: 100)
        for (index, key) in ["a", "b", "c"].enumerated() { cache.insert(index, for: key, cost: 10) }
        XCTAssertEqual(cache.value(for: "a"), 0)
        cache.insert(3, for: "d", cost: 10)
        XCTAssertNil(cache.value(for: "b"), "the one not looked at the longest")
        XCTAssertEqual(["a", "c", "d"].compactMap { cache.value(for: $0) }, [0, 2, 3])
        XCTAssertEqual(cache.count, 3); XCTAssertEqual(cache.totalCost, 30)
    }
    func testCostIsBoundedAndCountedOnce() {
        let cache = RecentCache<Int, String>(maximumCount: 100, maximumCost: 25)
        cache.insert("one", for: 1, cost: 10); cache.insert("again", for: 1, cost: 12)
        XCTAssertEqual(cache.value(for: 1), "again"); XCTAssertEqual(cache.totalCost, 12)
        cache.insert("two", for: 2, cost: 20)
        XCTAssertNil(cache.value(for: 1)); XCTAssertEqual(cache.totalCost, 20)
        cache.insert("too large", for: 3, cost: 26)
        XCTAssertNil(cache.value(for: 3)); XCTAssertEqual(cache.value(for: 2), "two")
    }
    func testTrimmingKeepsTheLatestAndRemovingKeepsTheOrder() {
        let cache = RecentCache<Int, Int>(maximumCount: 100, maximumCost: 1000)
        for number in 0..<10 { cache.insert(number, for: number, cost: 10) }
        cache.remove(9); cache.remove(5); cache.remove(0); cache.remove(77)
        cache.trim(toCost: 30)
        XCTAssertEqual((0..<10).filter { cache.value(for: $0) != nil }, [6, 7, 8])
        cache.removeAll()
        XCTAssertEqual(cache.count, 0); XCTAssertEqual(cache.totalCost, 0)
        cache.insert(1, for: 1, cost: 1); XCTAssertEqual(cache.value(for: 1), 1)
    }
    func testManyThreadsAtOnce() {
        let cache = RecentCache<Int, Int>(maximumCount: 50, maximumCost: 10_000)
        DispatchQueue.concurrentPerform(iterations: 4_000) { number in
            cache.insert(number, for: number % 90, cost: 7)
            if let value = cache.value(for: number % 70) { XCTAssertEqual(value % 90, number % 70) }
            if number % 11 == 0 { cache.remove(number % 90) }
        }
        XCTAssertLessThanOrEqual(cache.count, 50); XCTAssertEqual(cache.totalCost, cache.count * 7)
    }
}
