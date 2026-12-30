import Foundation

/// Hides everything marked 18+ in one go and brings back exactly what was
/// shown before. Home's tab does this when it's tapped four times quickly.
///
/// It only brings back what it hid. Someone who never allowed 18+ titles in
/// Settings can't turn them on by tapping.
public struct AdultContentSwitch: Codable, Equatable, Sendable {
    public static let storageKey = "content.hiddenAdult.v1"
    let anime: Bool
    let ratings: [String]
    let unrated: Bool

    /// What to use after the switch, and what to remember until the next one. Nil when there's nothing to hide or bring back.
    public static func flipped(anime: Bool, reading: MangaBakaContentFilter, saved: String?) -> (anime: Bool, reading: MangaBakaContentFilter, saved: String?, shown: Bool)? {
        var filter = reading
        if anime || reading.allowsMatureSources {
            let kept = AdultContentSwitch(anime: anime, ratings: MangaBakaContentRating.allCases.filter { $0.isMature && reading.ratings.contains($0) }.map(\.rawValue),
                                          unrated: reading.includeUnrated)
            filter.setAdultContentEnabled(false)
            // Titles without a rating can be 18+ too.
            filter.includeUnrated = false
            guard let data = try? JSONEncoder().encode(kept) else { return nil }
            return (false, filter, String(decoding: data, as: UTF8.self), false)
        }
        guard let data = saved?.data(using: .utf8), let kept = try? JSONDecoder().decode(AdultContentSwitch.self, from: data) else { return nil }
        filter.ratings.formUnion(kept.ratings.compactMap(MangaBakaContentRating.init(rawValue:)).filter(\.isMature))
        if kept.unrated { filter.includeUnrated = true }
        return (kept.anime, filter, nil, true)
    }
}

/// Counts taps that follow each other quickly.
public struct QuickTaps: Sendable {
    public static let pause: TimeInterval = 0.6
    let needed: Int
    private var count = 0
    private var last: TimeInterval = -.infinity
    public init(_ needed: Int) { self.needed = needed }
    /// True on the last of the taps. The next one starts over.
    public mutating func tap(at time: TimeInterval) -> Bool {
        count = time - last <= Self.pause ? count + 1 : 1
        last = time
        guard count >= needed else { return false }
        reset(); return true
    }
    public mutating func reset() { count = 0; last = -.infinity }
}
