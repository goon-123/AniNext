import Foundation

/// The parts of More Info, from the sections picked in Customize sections.
public enum MangaBakaInfoBlock: String, Identifiable, Sendable {
    case information, tags, ratings, covers, anime, links
    public var id: String { rawValue }
    /// Ratings belong to "Publication & ratings" and stand after the tags where
    /// those come right after it. Related anime and its chapters are one block.
    public static func blocks(for sections: [SeriesDetailSection]) -> [MangaBakaInfoBlock] {
        var result: [MangaBakaInfoBlock] = []
        for (index, section) in sections.enumerated() {
            switch section {
            case .publication:
                result.append(.information)
                if index + 1 < sections.count, sections[index + 1] == .tags { result += [.tags, .ratings] } else { result.append(.ratings) }
            case .tags: if !result.contains(.tags) { result.append(.tags) }
            case .adaptations, .coverage: if !result.contains(.anime) { result.append(.anime) }
            case .artwork: result.append(.covers)
            case .links: result.append(.links)
            default: break
            }
        }
        return result
    }
}

/// A page about a series on another site.
public struct MangaBakaSite: Hashable, Identifiable, Sendable {
    public let name: String
    public let url: URL
    public var id: URL { url }

    private static let known = ["anilist.co": "AniList", "myanimelist.net": "MyAnimeList", "mangaupdates.com": "MangaUpdates", "kitsu.app": "Kitsu", "kitsu.io": "Kitsu",
                                "anime-planet.com": "Anime-Planet", "animenewsnetwork.com": "Anime News Network", "shikimori.one": "Shikimori", "novelupdates.com": "NovelUpdates",
                                "mangabaka.org": "MangaBaka", "mangadex.org": "MangaDex", "viz.com": "VIZ", "mangaplus.shueisha.co.jp": "MANGA Plus", "webtoons.com": "WEBTOON",
                                "comic.naver.com": "Naver Webtoon", "page.kakao.com": "KakaoPage", "tapas.io": "Tapas", "tappytoon.com": "Tappytoon", "lezhinus.com": "Lezhin",
                                "yenpress.com": "Yen Press", "kodansha.us": "Kodansha", "sevenseasentertainment.com": "Seven Seas", "bookwalker.jp": "BOOK☆WALKER",
                                "global.bookwalker.jp": "BOOK☆WALKER", "x.com": "X", "twitter.com": "X"]
    public static func name(of url: URL) -> String {
        guard let full = url.host?.lowercased() else { return L("Website") }
        var parts = full.split(separator: ".").map(String.init)
        if parts.first == "www" { parts.removeFirst() }
        let host = parts.joined(separator: ".")
        if let name = known[host] { return name }
        if host.hasSuffix("wikipedia.org") { return "Wikipedia" }
        if parts.contains("amazon") { return "Amazon" }
        // A shop or a language's own address under a site it knows.
        if parts.count > 2, let name = known[parts.suffix(2).joined(separator: ".")] { return name }
        return host
    }
}

extension MangaBakaSeries {
    /// This series on MangaBaka and everywhere it links to, each named after its site.
    public var sites: [MangaBakaSite] {
        var addresses = [websiteURL] + links.compactMap(Self.publicURL)
        func add(_ host: String, _ path: String, _ id: Int?) {
            guard let id, id > 0, !addresses.contains(where: { $0.host?.hasSuffix(host) == true }), let url = URL(string: "https://\(host)/\(path)/\(id)") else { return }
            addresses.insert(url, at: 1)
        }
        add("myanimelist.net", "manga", malID); add("anilist.co", "manga", anilistID)
        var seen = Set<URL>(), count: [String: Int] = [:]
        return addresses.filter { seen.insert($0).inserted }.map { url in
            let name = MangaBakaSite.name(of: url), number = (count[name] ?? 0) + 1
            count[name] = number
            return MangaBakaSite(name: number == 1 ? name : "\(name) \(number)", url: url)
        }
    }

    /// The names it has besides the shown one, each with its language, the original first.
    public var otherTitles: [(language: String, title: String)] {
        var seen: Set<String> = [displayTitle.lowercased()]
        var result: [(language: String, title: String)] = []
        let native = nativeTitle ?? ""
        for value in [(titles.first { $0.title == native }?.language ?? "", native)] + titles.map({ ($0.language, $0.title) }) + [("", romanizedTitle ?? "")]
        where !value.1.isEmpty && seen.insert(value.1.lowercased()).inserted {
            result.append((language: value.0, title: value.1))
        }
        return result
    }

    /// What a source is asked for: two of its usual names and its original one in
    /// Latin letters. Sources list a series under one of these almost always.
    public var sourceSearches: [String] {
        let options = SeriesTitleOptions.make(title: displayTitle, series: self)
        let names = options.filter { !SeriesTitleScript($0.text).isEastAsian }
        let latin = names.filter { $0.kind == .romanized }
        let result = SeriesTitleOptions.searchAll(Array(names.filter { $0.kind != .romanized }.prefix(2)) + latin, limit: 3)
        return result.isEmpty ? SeriesTitleOptions.searchAll(options, limit: 3) : result
    }
}

/// Short wording for the page.
public enum MangaBakaPageText {
    private static let months = [L("January"), L("February"), L("March"), L("April"), L("May"), L("June"), L("July"), L("August"), L("September"), L("October"), L("November"), L("December")]
    /// "2022-02-07" as "February 7, 2022"; a month or a year alone stays one.
    public static func date(_ value: String) -> String {
        let parts = value.prefix { $0 != "T" && $0 != " " }.split(separator: "-").map { Int($0) }
        guard let first = parts.first, let year = first, (1000...9999).contains(year), parts.count <= 3 else { return value }
        guard parts.count > 1 else { return String(year) }
        guard let month = parts[1], (1...12).contains(month) else { return value }
        guard parts.count > 2 else { return "\(months[month - 1]) \(year)" }
        guard let day = parts[2], (1...31).contains(day) else { return value }
        return "\(months[month - 1]) \(day), \(year)"
    }
    /// "Harbor Press and 10 more".
    public static func first(of names: [String]) -> String {
        guard let first = names.first else { return "" }
        return names.count == 1 ? first : L("\(first) and \(names.count - 1) more")
    }
    /// 940 stays, 1240 is "1.2k".
    public static func short(_ count: Int) -> String {
        guard count >= 1000 else { return String(count) }
        let tenths = count / 100
        if count >= 100_000 || tenths % 10 == 0 { return "\(count / 1000)k" }
        return "\(tenths / 10).\(tenths % 10)k"
    }
    /// "spin_off" as "Spin-off".
    public static func relation(_ value: String?) -> String {
        let words = (value ?? "").replacingOccurrences(of: "_", with: " ").replacingOccurrences(of: "-", with: " ").trimmingCharacters(in: .whitespaces).lowercased()
        if words.isEmpty { return L("Related") }
        if words == "spin off" { return L("Spin-off") }
        return tr(words.capitalized, or: words.prefix(1).uppercased() + words.dropFirst())
    }
    /// Why a source's title is taken for this series: "Same title and author".
    public static func why(_ match: SeriesMatch) -> String {
        if match.reasons.contains(.catalog) { return SeriesMatch.Reason.catalog.label }
        var same: [String] = [], start: [String] = []
        for reason in SeriesMatch.Reason.allCases where match.reasons.contains(reason) {
            switch reason {
            case .title: same.append(L("title"))
            case .cover: same.append(L("cover"))
            case .creator: same.append(L("author"))
            case .year: same.append(L("year"))
            case .kind: same.append(L("type"))
            case .status: same.append(L("status"))
            case .alternativeTitle, .similarTitle, .similarCover: start.append(reason.label)
            case .catalog, .differentCreator, .differentKind: break
            }
        }
        same = Array(same.prefix(start.isEmpty ? 3 : 2))
        let list = same.count < 2 ? same.joined() : L("\(same.dropLast().joined(separator: ", ")) and \(same[same.count - 1])")
        let caution = match.reasons.filter(\.isCaution).map { $0.label.lowercased() }
        let text = (start.prefix(1) + (list.isEmpty ? [] : [L("Same \(list)").prefix(1).lowercased() + L("Same \(list)").dropFirst()]) + caution).joined(separator: ", ")
        return text.isEmpty ? match.confidence.label : text.prefix(1).uppercased() + text.dropFirst()
    }
}
