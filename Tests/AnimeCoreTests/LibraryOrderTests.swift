import XCTest
@testable import AnimeCore

/// The library's orders and titles, against the plain way they used to be worked out.
final class LibraryOrderTests: XCTestCase {
    private let languages = ["fr", "zh", "ja", "en", "ko-Latn", "ja-Latn", "ko", "zh-Latn", ""]
    /// Made-up series with other names in several languages, some without any the app knows.
    private func reading(_ count: Int, names: Int = 9) throws -> [MangaBakaLibraryEntry] {
        var entries: [[String: Any]] = []
        for id in 0..<count {
            var titles: [[String: Any]] = []
            for place in 0..<(id % 11 == 0 ? 0 : id % names + 1) {
                let name: String = place % 7 == 6 ? "" : "Harbor \((id * 37 + place) % 97) \(place)"
                let traits: [String] = (id + place) % 3 == 0 ? ["official"] : []
                titles.append(["title": name, "language": languages[(id + place * 5) % languages.count], "is_primary": (id + place) % 5 == 0, "traits": traits])
            }
            let own: String = id % 13 == 0 ? "" : "Lantern \((id * 31) % 89)"
            var series: [String: Any] = ["id": id + 1, "title": own, "titles": titles, "type": "manga", "status": "releasing", "content_rating": "safe"]
            series["rating"] = Double(id * 7 % 30)
            if id % 6 != 0 { series["year"] = 2000 + id % 20 }
            var entry: [String: Any] = ["series_id": id + 1, "series": series, "state": ["reading", "completed", "paused"][id % 3]]
            entry["progress_chapter"] = Double(id % 15)
            entry["rating"] = id % 10 * 10
            let day = String(format: "%02d", id % 27 + 1)
            if id % 17 != 0 { entry["updated_at"] = id % 2 == 0 ? "2026-03-\(day)T10:00:00Z" : "2026-03-\(day)T10:00:00.250Z" }
            entries.append(entry)
        }
        return try JSONDecoder().decode([MangaBakaLibraryEntry].self, from: JSONSerialization.data(withJSONObject: entries))
    }
    private func plainTitle(_ series: MangaBakaSeries) -> String {
        for language in ["en", "ja-Latn", "ja", "ko-Latn", "ko", "zh-Latn", "zh"] {
            let found = series.titles.filter { $0.language == language && !$0.title.isEmpty }
            if let best = found.first(where: \.primary) ?? found.first(where: { $0.traits.contains("official") }) ?? found.first { return best.title }
        }
        return !series.title.isEmpty ? series.title : series.titles.first?.title ?? "Untitled series"
    }

    func testTheTitleShownIsTheSameOneAsBefore() throws {
        let series = try reading(400).compactMap(\.series)
        XCTAssertEqual(series.count, 400)
        for value in series { XCTAssertEqual(value.displayTitle, plainTitle(value)) }
        XCTAssertGreaterThan(Set(series.map(\.displayTitle)).count, 100)
    }

    func testEveryReadingOrderIsTheSameAsBefore() throws {
        let entries = try reading(300)
        let seconds: (MangaBakaLibraryEntry) -> Double? = { entry in
            guard let text = entry.updatedAt else { return nil }
            let format = ISO8601DateFormatter()
            format.formatOptions = text.contains(".") ? [.withInternetDateTime, .withFractionalSeconds] : [.withInternetDateTime]
            return format.date(from: text)?.timeIntervalSince1970
        }
        let numbers: [(ReadingLibrarySort, (MangaBakaLibraryEntry) -> Double?)] = [
            (.updated, seconds), (.title, { _ in nil }), (.rating, { $0.series?.rating }), (.progress, { $0.chapter }),
            (.score, { entry in entry.rating.flatMap { $0 > 0 ? Double($0) : nil } }), (.year, { $0.series?.year.map(Double.init) })]
        for (sort, number) in numbers {
            for ascending in [true, false] {
                let expected = entries.sorted { first, second in
                    let a = number(first), b = number(second)
                    if (a == nil) != (b == nil) { return a != nil }
                    if let a, let b, a != b { return ascending ? a < b : a > b }
                    let order = plainTitle(first.series!).localizedStandardCompare(plainTitle(second.series!))
                    if order == .orderedSame { return "mangabaka:\(first.id)" < "mangabaka:\(second.id)" }
                    return sort == .title && !ascending ? order == .orderedDescending : order == .orderedAscending
                }
                XCTAssertEqual(sort.sorted(entries, ascending: ascending).map(\.id), expected.map(\.id), "\(sort) \(ascending)")
            }
        }
    }

    func testMergingWithoutAnOrderKeepsTheSameTitles() throws {
        let entries = try reading(120)
        var records: [[String: Any]] = []
        for id in 1...40 {
            let media: [String: Any] = ["id": id, "title": ["english": "Relay \(id % 9)"]]
            records.append(["id": id, "mediaId": id, "status": "CURRENT", "progress": 2, "media": media])
        }
        let anime = try JSONDecoder().decode([LibraryEntry].self, from: JSONSerialization.data(withJSONObject: records))
        let ordered = CombinedLibraryItem.merge(anime: anime, reading: entries, includeAdult: false)
        let plain = CombinedLibraryItem.merge(anime: anime, reading: entries, includeAdult: false, ordered: false)
        XCTAssertEqual(ordered.count, 160)
        XCTAssertEqual(plain.map(\.id), anime.map { "anilist:\($0.mediaId)" } + entries.map { "mangabaka:\($0.id)" })
        XCTAssertEqual(ReadingLibrarySort.title.sorted(plain, ascending: true).map(\.id), ordered.map(\.id))
        let found = CombinedLibraryItem.merge(anime: anime, reading: entries, includeAdult: false, query: " relay 3 ")
        XCTAssertEqual(Set(found.map(\.title)), ["Relay 3"])
    }

    /// Reading a title goes through all of a series' names, so an order reads each title once.
    func testAnOrderReadsEachValueOnce() {
        var reads = 0
        let values = (0..<500).map { ($0 * 193) % 500 }
        XCTAssertEqual(values.ordered { value -> Int in reads += 1; return value } before: { $0 < $1 }, Array(0..<500))
        XCTAssertEqual(reads, 500)
    }
}
