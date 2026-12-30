#if DEBUG
import Foundation
import AnimeCore

/// `--ui-series-page-preview`: a MangaBaka series with everything its page can
/// show, all made up: names, publishers, covers, related and similar series.
/// Series 73 is in both preview sources, series 76 in neither.
enum SeriesPagePreview {
    static var active: Bool { ProcessInfo.processInfo.arguments.contains("--ui-series-page-preview") }
    private static let names = ["Salt and Starlight", "The Ferry Clock", "Copper Garden", "Letters to the Tide", "Night Market Cartographer", "A Quiet Engine",
                                "Moss Lantern", "Thirteenth Bridge", "The Weather Thief", "Paper Lighthouse", "Harbor of Birds", "Two Moons Bakery"]
    /// Series 100 to 111 are the similar ones, 120 to 122 the related ones.
    static func owns(_ id: Int) -> Bool { (100..<112).contains(id) || (120..<123).contains(id) }
    static func series(_ id: Int, _ value: [String: Any]) -> [String: Any] {
        guard active else { return value }
        var value = value
        if id == 76 { value["title"] = "Paper Moon Station" }
        if owns(id) {
            value["title"] = id >= 120 ? ["Harbor Keepers", "The Glass Harbor: First Light", "Glass Harbor Shorts"][id - 120] : names[id - 100]
            value["native_title"] = NSNull(); value["rating"] = 70 + id % 23; value["total_chapters"] = 20 + id
            value["status"] = id % 3 == 0 ? "completed" : "releasing"
        }
        guard id == 73 else { return value }
        value["title"] = "The Glass Harbor"; value["native_title"] = "硝子の港"; value["romanized_title"] = "Garasu no Minato"
        value["year"] = 2022; value["authors"] = ["Mara Quill", "Ivo Lund"]; value["artists"] = ["Studio Fern"]
        value["published"] = ["start_date": "2022-02-07"]; value["final_volume"] = 5; value["is_licensed"] = true
        value["publishers"] = ["Harbor Press", "Sundial Books", "Kestrel House", "Paperboat"].enumerated().map { ["id": 40 + $0.offset, "name": $0.element] }
        value["titles"] = [["title": "The Glass Harbor", "language": "en", "is_primary": true], ["title": "硝子の港", "language": "ja"],
                           ["title": "Le port de verre", "language": "fr"], ["title": "El puerto de cristal", "language": "es"]]
        value["genres"] = ["adventure", "fantasy", "drama", "mystery"]
        value["tags_v2"] = ["Found Family", "Slow Burn", "Lighthouses", "Night Shift", "Sea Monsters", "Older Lead", "City Politics", "Letters", "Weekly", "Full Color"].enumerated().map {
            ["id": 6000 + $0.offset, "name": $0.element, "name_path": "Themes > " + $0.element, "description": "An owned tag.", "is_spoiler": $0.offset == 9,
             "weight": $0.offset < 6 ? "core" : "incidental"] as [String: Any]
        }
        value["links"] = ["https://www.mangaupdates.com/series/owned", "https://kitsu.app/manga/owned", "https://example.com/glass-harbor"]
        value["source"] = ["anilist": ["id": 30073, "rating_normalized": 82], "my_anime_list": ["id": 90073, "rating_normalized": 86], "manga_updates": ["id": "owned", "rating_normalized": 84],
                           "kitsu": ["id": 7, "rating_normalized": 81]]
        value["anime"] = ["exists": true, "start": "Chapter 1", "end": "Chapter 41"]
        return value
    }
    static func answer(_ url: URL) throws -> (Data, HTTPURLResponse)? {
        guard active else { return nil }
        let data: [[String: Any]]
        switch url.path {
        case "/v1/series/73/images":
            data = (0..<14).map { ["id": 700 + $0, "series_id": 73, "type": "volume", "index": String(14 - $0), "language": "en", "content_rating": "safe",
                                   "image": ["x350": "https://cdn.mangabaka.dev/owned-preview/poster/\(700 + $0).png"]] }
        case "/v1/series/73/relationships":
            data = [(120, "spin_off"), (121, "prequel"), (122, "side_story")].map { ["series": LibraryCustomizationPreview.series($0.0), "relationship": $0.1] }
        // 120 is related and similar: it belongs on top only.
        case "/v2/series/73/similar":
            data = ([120] + Array(100..<112)).map { ["series": LibraryCustomizationPreview.series($0), "shared_tags_total": 130 - $0] }
        case "/v2/series/73/readers-also-like":
            data = (100..<106).reversed().map { ["series": LibraryCustomizationPreview.series($0), "shared_users": ($0 - 99) * 310] }
        default: return nil
        }
        return (try JSONSerialization.data(withJSONObject: ["data": data, "pagination": ["count": data.count, "page": 1, "next": NSNull()]]),
                HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
    }
    /// The anime of series 73, for the AniList preview.
    static var adaptation: [String: Any]? {
        guard active else { return nil }
        let anime: [String: Any] = ["id": 1, "type": "ANIME", "isAdult": false, "title": ["english": "The Glass Harbor"], "episodes": 12, "status": "FINISHED",
                                    "coverImage": ["large": "https://catalog-preview.invalid/poster/1.png"]]
        return ["Media": ["id": 30073, "type": "MANGA", "relations": ["edges": [["relationType": "ADAPTATION", "node": anime]]]]]
    }
}
#endif
