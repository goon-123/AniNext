#if DEBUG
import Foundation
import AnimeCore

/// Offline screen fixtures. No account credentials, tracking mutations or
/// external provider data are used, and the entire transport is Release-excluded.
struct PhaseTwoPreviewTransport: HTTPTransport {
    static func media(_ id: Int) -> [String: Any] {
        var result: [String: Any] = ["id": id, "idMal": id, "title": ["english": id == 1 ? "Phase 2 tracked title" : "Phase 2 title \(id)"],
            "status": "FINISHED", "format": "TV", "episodes": id == 1 ? 26 : 12,
            "genres": ["Action", "Sci-Fi"], "averageScore": 84, "description": "Offline screen fixture synopsis.",
            "studios": ["nodes": [["id": 1, "name": "Fixture studio"]]]]
        if id == 1, ProcessInfo.processInfo.arguments.contains("--ui-news-series-preview") {
            result["title"] = ["english": "Moonlit Relay Season 3", "romaji": "Tsukikage Relay 3rd Season"]
        }
        if ProcessInfo.processInfo.arguments.contains("--ui-library-design-preview") {
            if id == 1 {
                result["title"] = ["english": "The Archivist Who Woke Up in Another World Finds a New Beginning With the Courageous Companions of the Glass Harbor"]
            } else if id == 990101 {
                result["title"] = ["english": "A Lantern Across the Sea"]
            } else if id == 990105 {
                result["title"] = ["english": "Uncharted Letters"]
                result.removeValue(forKey: "episodes")
            }
        }
        if (990101...990105).contains(id) {
            result["status"] = "RELEASING"
            if id != 990105 {
                result["nextAiringEpisode"] = ["episode": id == 990104 ? 1 : 7,
                    "airingAt": Int(Date().addingTimeInterval(86_400).timeIntervalSince1970)]
            }
        }
        if id == 5 { result["format"] = "MOVIE"; result["episodes"] = 1 }
        if id == 990106 { result["status"] = "NOT_YET_RELEASED" }
        if ProcessInfo.processInfo.arguments.contains("--ui-library-detail-preview"), [1, 990101].contains(id) {
            result["status"] = "RELEASING"
            result["episodes"] = 26
            result["nextAiringEpisode"] = ["episode": 18, "airingAt": Int(Date().addingTimeInterval(18 * 3600).timeIntervalSince1970)]
        }
        if LongSeriesPreview.active, id == 1 {
            result["status"] = "RELEASING"; result.removeValue(forKey: "episodes")
            result["nextAiringEpisode"] = ["episode": LongSeriesPreview.aired + 1, "airingAt": Int(Date().addingTimeInterval(18 * 3600).timeIntervalSince1970)]
        }
        if ProcessInfo.processInfo.arguments.contains("--ui-catalog-loading-preview") || LibraryCustomizationPreview.active || ProcessInfo.processInfo.arguments.contains("--ui-library-design-preview") {
            result["coverImage"] = ["extraLarge": "https://catalog-preview.invalid/poster/\(id).png", "color": "#243B59"]
            result["bannerImage"] = "https://catalog-preview.invalid/banner/\(id).png"
        }
        return result
    }
    static func library() throws -> [LibraryEntry] {
        var items = [(1, 8, "CURRENT"), (5, 1, "COMPLETED"), (990101, 4, "CURRENT"),
                     (990102, 6, "CURRENT"), (990104, 0, "CURRENT"), (990105, 2, "CURRENT"), (990106, 0, "PLANNING")]
        if UnifiedExplorePreview.active { items.append((990103, 3, "CURRENT")) }
        if ProcessInfo.processInfo.arguments.contains("--ui-library-detail-preview") {
            items = [(1, LongSeriesPreview.active ? LongSeriesPreview.watched : 16, "CURRENT"), (990101, 17, "CURRENT"), (990105, 2, "CURRENT")]
        }
        let records: [[String: Any]] = items.map { id, progress, status in
            ["id": id, "mediaId": id, "status": status, "progress": progress,
             "updatedAt": id == 1 ? 2_000 : 1_000, "media": media(id)]
        }
        return try JSONDecoder().decode([LibraryEntry].self, from: JSONSerialization.data(withJSONObject: records))
    }
    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        try Task.checkCancellation()
        let body = try JSONSerialization.jsonObject(with: request.httpBody ?? Data()) as? [String: Any]
        let query = body?["query"] as? String ?? ""
        if query.contains("query Explore"), ProcessInfo.processInfo.arguments.contains("--ui-catalog-loading-preview") {
            // A slow simulator needs longer than that to show the page at all.
            try await Task.sleep(for: .seconds(ProcessInfo.processInfo.arguments.contains("--ui-catalog-loading-long") ? 30 : 5))
        }
        let variables = body?["variables"] as? [String: Any] ?? [:]
        let page = variables["page"] as? Int ?? 1
        let ids = variables["ids"] as? [Int] ?? Array(((page - 1) * 24 + 1)...(page * 24))
        let result: [String: Any] = ["media": ids.map(Self.media), "pageInfo": ["hasNextPage": page < 2]]
        let payload: [String: Any]
        if NewsPreview.active, query.contains("query Search"), variables["search"] as? String == "Harbor Nights" {
            var show = Self.media(95); show["title"] = ["english": "Harbor Nights"]
            payload = ["Page": ["media": [Self.media(96), show], "pageInfo": ["hasNextPage": false]]]
        }
        else if query.contains("query NamedAnime") {
            let known = ["Harbor Nights", "Paper Lantern", "Glass Harbor"]
            var pages: [String: Any] = [:]
            for (key, value) in variables {
                guard let name = value as? String else { continue }
                var show = Self.media(95 + (known.firstIndex(of: name) ?? 0)); show["title"] = ["english": name]
                pages[key] = ["media": known.contains(name) ? [show] : []]
            }
            payload = pages
        }
        else if query.contains("query Details") {
            if ProcessInfo.processInfo.arguments.contains("--ui-detail-title-delay") {
                try await Task.sleep(for: .seconds(2))
            }
            var details = Self.media(variables["id"] as? Int ?? 1)
            if ProcessInfo.processInfo.arguments.contains("--ui-catalog-loading-preview") {
                details["trailer"] = ["id": "owned-preview", "site": "youtube"]
                if details["id"] as? Int == 1 {
                    var related = Self.media(5); related["type"] = "ANIME"
                    details["relations"] = ["edges": [["relationType": "SEQUEL", "node": related]]]
                }
            }
            payload = ["Media": details]
        }
        else if query.contains("query WrittenAdaptations"), let adaptation = SeriesPagePreview.adaptation { payload = adaptation }
        else if query.contains("query Explore") { payload = ["seasonal": result, "trending": result, "upcoming": result] }
        else { payload = ["Page": result] }
        guard let url = request.url, let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil) else { throw ServiceError.invalidResponse }
        return (try JSONSerialization.data(withJSONObject: ["data": payload]), response)
    }
}

/// An anime with more than a thousand episodes, all of them made up.
enum LongSeriesPreview {
    static let active = ProcessInfo.processInfo.arguments.contains("--ui-long-series")
    static let aired = 1122, watched = 1004
    private static let titles = ["Ice Road", "The Baker of Lowmarket", "A Map with No North", "Three Bells", "What the River Kept",
                                 "Old Friends, New Swords", "The Quiet Village at the Very End of the Long Valley", "Feathers", "Harbor of Doors", "One Bowl of Soup"]
    static func title(_ number: Int) -> String { titles[number % titles.count] }
}
struct LongSeriesPreviewTransport: HTTPTransport {
    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        guard let url = request.url, url.host == "api.ani.zip", url.query == "anilist_id=1" else { throw ServiceError.invalidResponse }
        var episodes: [String: Any] = [:]
        for number in 1...LongSeriesPreview.aired {
            let row: [String: Any] = ["episode": "\(number)", "episodeNumber": number, "title": ["en": LongSeriesPreview.title(number)],
                "summary": "The road north gets shorter and the company gets larger. Somebody in it is not who they say. Part \(number) of the long way home.",
                "airdate": "20\(String(format: "%02d", 4 + number / 56))-0\(number % 9 + 1)-1\(number % 10)", "runtime": 24,
                "rating": 7.4 + Double(number % 9) / 6, "image": "https://u.livechart.me/owned-visuals/scene-\(number % 10).png"]
            episodes["\(number)"] = row
        }
        let body: [String: Any] = ["mappings": ["anilist_id": 1, "mal_id": 1], "episodes": episodes]
        guard let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil) else { throw ServiceError.invalidResponse }
        return (try JSONSerialization.data(withJSONObject: body), response)
    }
}
#endif
