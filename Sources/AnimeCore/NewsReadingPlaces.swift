import Foundation

/// How far someone got in the stories they left half read. Kept on this device:
/// the rows of a story depend on the screen. Builds 304 and 305 had other rows, under v1 and v2.
public struct NewsReadingPlaces: Codable, Equatable, Sendable {
    public static let storageKey = "news.places.v3"
    private struct Place: Codable, Equatable { let story: String; let row: Int }
    private var places: [Place] = []
    public init() {}
    public func row(in story: NewsArticle) -> Int? { places.first { $0.story == story.id }?.row }
    /// The beginning and the end are not places to come back to.
    public mutating func keep(_ row: Int?, in story: NewsArticle, finished: Bool) {
        places.removeAll { $0.story == story.id }
        guard !finished, let row, row > 1 else { return }
        places.insert(Place(story: story.id, row: row), at: 0)
        if places.count > 100 { places.removeLast(places.count - 100) }
    }
}
