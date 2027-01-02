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
    /// A series a story goes over, with the place of its name among the story's blocks.
    public struct Listed: Equatable, Sendable {
        public let block: Int
        public let name: String
    }
    /// The names in a story about several series, like a look at the coming season:
    /// its headings, and bold lines right above a picture. What only looks like a
    /// name is sorted out later, when no anime has it.
    public static func listed(in story: NewsStoryBody, headline: String) -> [Listed] {
        let about = Set(NewsFeed.normalized(headline).split(separator: " ").map(String.init))
        guard about.contains("anime") || about.isDisjoint(with: ["manga", "manhwa", "novel", "novels", "game", "games"]) else { return [] }
        var seen = Set<String>(), found: [Listed] = []
        for (index, block) in story.blocks.enumerated() where index + 1 < story.blocks.count {
            let runs: [NewsStoryBody.Run]
            switch block {
            case .heading(let all): runs = all
            case .paragraph(let all):
                switch story.blocks[index + 1] { case .pictures, .video: break; default: continue }
                guard all.allSatisfy({ $0.bold || $0.text.allSatisfy(\.isWhitespace) }) else { continue }
                runs = all
            default: continue
            }
            guard let name = listedName(runs.map(\.text).joined()), seen.insert(folded(name)).inserted else { continue }
            found.append(Listed(block: index, name: name))
        }
        return found.count > 1 ? Array(found.prefix(40)) : []
    }
    private static let sections: Set<String> = ["cast", "staff", "cast and staff", "cast staff", "team", "the team", "characters", "story", "synopsis", "overview", "introduction", "conclusion", "trailer", "trailers",
                                                "key visual", "visual", "source", "sources", "related", "about", "release date", "where to watch", "final thoughts", "honorable mentions", "more honorable mentions", "music", "theme songs"]
    private static func listedName(_ text: String) -> String? {
        var name = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.contains("\n"), !name.contains("\u{2028}"), let first = name.first, !"“”\"".contains(first), !name.hasSuffix(":") else { return nil }
        // "3. Harbor Nights (January 7)"
        name = name.replacingOccurrences(of: #"^(?:#\s?)?[0-9]{1,3}[.):]\s+"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"\s*[(\[][^)\]]*[)\]]$"#, with: "", options: .regularExpression)
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let plain = NewsFeed.normalized(name)
        guard (2...150).contains(name.count), !plain.isEmpty, !sections.contains(plain), !plain.hasPrefix("related "),
              plain.range(of: #"^(?:episodes?|ep|seasons?|parts?|chapters?|volumes?|week|day)\s[0-9]+"#, options: .regularExpression) == nil else { return nil }
        return name
    }
    /// What to look for when someone picks words in a story: all of them first, then
    /// less, because AniList finds nothing for a name with a word too many.
    public static func searches(for words: String) -> [String] {
        func tidy(_ text: String) -> String {
            text.split(whereSeparator: \.isWhitespace).joined(separator: " ").trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: ",.;:–—-|•\"“”‘()[]")))
        }
        let whole = String(tidy(words).prefix(150))
        let parts = whole.components(separatedBy: ": ").map(tidy).filter { $0.count > 3 }
        let first = whole.split(separator: " ")
        var seen = Set<String>()
        return ([whole] + (parts.count > 1 ? parts.reversed() : []) + (first.count > 4 ? [first.prefix(4).joined(separator: " ")] : []))
            .filter { !$0.isEmpty && seen.insert($0).inserted }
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
