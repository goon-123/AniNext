import Foundation

/// The anime a review is about, found by the name in its headline. Shows nothing
/// rather than a show that only sounds like it.
public enum NewsSeries {
    /// Where the name ends and what is said about it begins.
    private static let ends: Set<String> = ["tv", "anime", "hentai", "fanservice", "ecchi", "uncensored", "review", "reviews", "compilation", "episode", "episodes", "ova", "ovas", "ona", "bd", "blu"]
    private static let about: Set<String> = ["review", "reviews", "compilation"]
    /// The name in "Harbor Nights TV Anime Review Episode 11-12 [END]", or nothing when it is no review of an anime.
    public static func name(in headline: String) -> String? {
        let text = headline.replacingOccurrences(of: #"\[[^\]]*\]"#, with: " ", options: .regularExpression)
        let words = text.split(whereSeparator: \.isWhitespace).map(String.init)
        let plain = words.map(NewsFeed.normalized)
        guard !about.isDisjoint(with: plain.flatMap { $0.split(separator: " ").map(String.init) }), !plain.contains("manga"),
              let end = plain.firstIndex(where: { ends.contains(String($0.split(separator: " ").first ?? "")) }), end > 0 else { return nil }
        let name = words[..<end].joined(separator: " ").trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: ",:;–—-|")))
        return (2...150).contains(name.count) ? name : nil
    }
    /// The one with this very name, in the season nearest before the story.
    public static func match(_ name: String, in results: [Anime], year: Int? = nil) -> Anime? {
        let wanted = folded(name)
        guard !wanted.isEmpty else { return nil }
        func best(_ found: [Anime]) -> Anime? {
            func rank(_ anime: Anime) -> Int {
                guard let out = anime.seasonYear else { return anime.status == "NOT_YET_RELEASED" ? 2_000 : 1_000 }
                guard let year else { return 0 }
                return out > year ? 1_500 + out - year : year - out
            }
            return found.enumerated().min { (rank($0.element), $0.offset) < (rank($1.element), $1.offset) }?.element
        }
        let whole = results.filter { anime in
            ([anime.title?.english, anime.title?.romaji, anime.title?.userPreferred].compactMap { $0 } + (anime.synonyms ?? [])).contains { folded($0) == wanted }
        }
        return best(whole) ?? best(results.filter { AnimeUpdates.headlineAliases(for: $0).contains { folded($0) == wanted } })
    }
    /// Long vowels are written in more than one way: "Joyuu" and "Joyu".
    private static func folded(_ name: String) -> String {
        NewsFeed.normalized(name).replacingOccurrences(of: " ", with: "")
            .replacingOccurrences(of: "ou", with: "o").replacingOccurrences(of: "oo", with: "o").replacingOccurrences(of: "uu", with: "u")
    }
}
