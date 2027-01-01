#if DEBUG
import Foundation
import AnimeCore

/// `--ui-showcase`, on top of `--ui-tour-preview`: the same made-up account, but
/// with real titles and artwork, for pictures of the app that people outside the
/// project see. `scripts/showcase-data.py` collects the titles on the Mac that
/// runs the test. Public catalogs only: no account, no manga website, and not
/// part of Release.
enum ShowcasePreview {
    static let folder = URL(fileURLWithPath: "/Users/Shared/aninext-showcase", isDirectory: true)
    static let active = ProcessInfo.processInfo.arguments.contains("--ui-showcase")
    /// Read once, never changed.
    nonisolated(unsafe) private static let values: [String: Any] = {
        guard active, let data = try? Data(contentsOf: folder.appendingPathComponent("showcase.json")) else { return [:] }
        return (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
    }()
    /// `--ui-showcase-theme=ocean,midnight`: an accent and a background, or the usual ones.
    static var theme: AppThemePreferences? {
        guard active else { return nil }
        var value = AppThemePreferences()
        let names = ProcessInfo.processInfo.arguments.first { $0.hasPrefix("--ui-showcase-theme=") }?.split(separator: "=").last?.split(separator: ",").map(String.init) ?? []
        if names.count == 2, let accent = AppAccent(rawValue: names[0]), let canvas = AppCanvas(rawValue: names[1]) { value.accent = accent; value.canvas = canvas }
        return value
    }
    static var library: [[String: Any]] { values["library"] as? [[String: Any]] ?? [] }
    static var reading: [[String: Any]] { values["reading"] as? [[String: Any]] ?? [] }
    static var recommendations: [Int] { values["recommendations"] as? [Int] ?? [] }
    /// The reading-list entries the first saved titles are linked to; the last one isn't in the list.
    static var linked: [Int] { values["linked"] as? [Int] ?? [] }
    static func series(_ id: Int) -> [String: Any]? { (values["series"] as? [String: Any])?[String(id)] as? [String: Any] }
    static func media(_ index: Int) -> [String: Any] { library.isEmpty ? [:] : library[index % library.count]["media"] as? [String: Any] ?? [:] }
    static func watched(_ index: Int) -> Int { library.isEmpty ? 0 : library[index % library.count]["progress"] as? Int ?? 0 }
    static func name(_ media: [String: Any]) -> String {
        let title = media["title"] as? [String: Any]
        return title?["english"] as? String ?? title?["romaji"] as? String ?? "Untitled"
    }

    static func savedTitle(_ index: Int) -> SourceManga {
        let all = values["local"] as? [[String: Any]] ?? [], value = index < all.count ? all[index] : [:]
        func text(_ key: String) -> String { value[key] as? String ?? "" }
        return SourceManga(url: "/series/\(index)", title: text("title"), author: text("author"), description: text("description"), genre: text("genre"),
                           status: value["status"] as? Int ?? 1, thumbnailURL: "https://webtoon-preview.invalid/cover/\(index)")
    }
    /// `--ui-showcase-copies`: two more made-up sources have the same series, most of
    /// them under the title in the original language, the way real sources differ.
    static let copies = active && ProcessInfo.processInfo.arguments.contains("--ui-showcase-copies")
    static func copy(_ index: Int, from place: String) -> SourceManga {
        let kept = savedTitle(index), all = values["local"] as? [[String: Any]] ?? []
        let other = index < all.count ? all[index]["other"] as? String ?? "" : ""
        let renamed = !other.isEmpty && place == "harbor"
        return SourceManga(url: "/\(place)/\(index)", title: renamed ? other : kept.title, author: kept.author,
                           description: (renamed ? "Alternative titles: \(kept.title); \(other)\n\n" : "") + kept.description, genre: kept.genre,
                           status: kept.status, thumbnailURL: kept.thumbnailURL)
    }
    /// Each source has got to a different chapter; the smallest one misses a few.
    static func copyChapters(_ manga: SourceManga) -> [SourceMangaChapter] {
        let place = manga.url.split(separator: "/").first.map(String.init) ?? ""
        var last = 118, days = 9
        if place == "harbor" { last = 121; days = 1 }
        if place == "lane" { last = 96; days = 34 }
        let now = Date().timeIntervalSince1970
        var result: [SourceMangaChapter] = []
        for number in stride(from: last, through: 1, by: -1) {
            if place == "lane", number > 40, number < 46 { continue }
            let age: Int = days + (last - number) * 7
            let at: Double = (now - Double(age) * 86_400) * 1000
            result.append(SourceMangaChapter(url: manga.url + "/chapter/\(number)", name: "Chapter \(number)", uploadedAt: Int64(at), scanlator: "", chapterNumber: Double(number)))
        }
        return result
    }
    @MainActor static func seedCopies(_ store: MangaReadingStore) async {
        guard copies else { return }
        func reference(_ index: Int, _ place: String) -> MangaTitleReference {
            let source = place == "harbor" ? 1 : 2, installation = MangaReaderPreview.extensionState.installations[source]
            return MangaTitleReference(source: MangaSourceReference(installation: installation, source: MangaReaderPreview.showcaseSources[source]), manga: copy(index, from: place))
        }
        func save(_ title: MangaTitleReference) async {
            if store.record(title.id)?.saved != true { await store.save(title, saved: true, chapters: copyChapters(title.manga), confirmed: true) }
        }
        // One series with three sources, read up to chapter 112.
        let main = MangaTrackingPreview.title(0), joined = [reference(0, "harbor"), reference(0, "lane")]
        for title in joined { await save(title) }
        _ = await store.link([main.id] + joined.map(\.id), preferred: main.id)
        let read = copyChapters(main.manga).sorted { ($0.chapterNumber ?? 0) < ($1.chapterNumber ?? 0) }.prefix(112)
        var positions: [MangaReadingPosition] = []
        for (offset, chapter) in read.enumerated() {
            let at = Date().addingTimeInterval(Double(offset - 112) * 60)
            positions.append(MangaReadingPosition(chapterURL: chapter.url, chapterName: chapter.name, pageIndex: 29, pageCount: 30, fraction: 0.3, completed: true, updatedAt: at))
        }
        _ = await store.progress(main, positions: positions)
        // Three that were saved twice.
        for title in [reference(4, "harbor"), reference(5, "lane"), reference(9, "harbor")] { await save(title) }
    }
    /// `--ui-showcase-korean`: the comic's Korean pages, for translating them in the reader.
    private static let korean = ProcessInfo.processInfo.arguments.contains("--ui-showcase-korean")
    static var pageCount: Int { max(values[korean ? "koreanPages" : "pages"] as? Int ?? 0, 1) }
    static func cover(_ index: Int) throws -> Data { try Data(contentsOf: folder.appendingPathComponent("local/\(index).img")) }
    static func page(_ index: Int) throws -> Data { try Data(contentsOf: folder.appendingPathComponent("\(korean ? "page-ko" : "page")/\(index).img")) }

    /// Takes out what doesn't belong in a public picture.
    static func suitable(_ value: Any) -> Any {
        if let list = value as? [Any] { return list.filter { !blocked($0) }.map(suitable) }
        if let record = value as? [String: Any] { return record.mapValues(suitable) }
        return value
    }
    private static func blocked(_ value: Any) -> Bool {
        guard let record = value as? [String: Any] else { return false }
        if record["isAdult"] as? Bool == true { return true }
        if let rating = record["content_rating"] as? String, rating != "safe" { return true }
        let genres = (record["genres"] as? [Any] ?? []).compactMap { $0 as? String }.map { $0.lowercased() }
        if !Set(genres).isDisjoint(with: ["ecchi", "hentai", "smut", "adult", "mature"]) { return true }
        return ["media", "mediaRecommendation", "node", "series"].contains { key in record[key].map { $0 is [String: Any] && blocked($0) } ?? false }
    }
    static func answer(_ payload: Any, _ url: URL) throws -> (Data, HTTPURLResponse) {
        guard let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil) else { throw ServiceError.invalidResponse }
        return (try JSONSerialization.data(withJSONObject: payload), response)
    }
}

/// Asks the public catalogs, one request at a time and each question only once
/// for a whole test run.
actor ShowcaseRequests {
    static let shared = ShowcaseRequests()
    private var next = Date.distantPast
    func data(for request: URLRequest, key: String) async throws -> (Data, HTTPURLResponse) {
        guard let url = request.url else { throw ServiceError.invalidResponse }
        let hash = key.utf8.reduce(UInt64(14_695_981_039_346_656_037)) { ($0 ^ UInt64($1)) &* 1_099_511_628_211 }
        let folder = ShowcasePreview.folder.appendingPathComponent("answers", isDirectory: true), file = folder.appendingPathComponent("\(hash).json")
        if let kept = try? Data(contentsOf: file), let value = try? JSONSerialization.jsonObject(with: kept) { return try ShowcasePreview.answer(value, url) }
        for attempt in 0..<4 {
            let slot = max(Date(), next); next = slot.addingTimeInterval(0.8)
            try await Task.sleep(for: .seconds(max(0, slot.timeIntervalSinceNow)))
            let (data, response) = try await URLSessionTransport().data(for: request)
            if response.statusCode == 429 || response.statusCode >= 500, attempt < 3 { next = Date().addingTimeInterval(20); continue }
            guard response.statusCode == 200 else { return (data, response) }
            let value = ShowcasePreview.suitable(try JSONSerialization.jsonObject(with: data))
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let kept = try JSONSerialization.data(withJSONObject: value)
            try? kept.write(to: file, options: .atomic)
            return try ShowcasePreview.answer(value, url)
        }
        throw ServiceError.invalidResponse
    }
}

struct ShowcaseAnimeTransport: HTTPTransport {
    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let body = try JSONSerialization.jsonObject(with: request.httpBody ?? Data()) as? [String: Any]
        let query = body?["query"] as? String ?? "", variables = body?["variables"] as? [String: Any] ?? [:]
        // Conversations are written by people who never agreed to be in a picture, so those stay made up.
        if query.contains("query Community") || query.contains("mutation") { return try await CommunityPreviewTransport().data(for: request) }
        guard let url = request.url else { throw ServiceError.invalidResponse }
        var plain = URLRequest(url: url); plain.httpMethod = "POST"; plain.httpBody = request.httpBody; plain.timeoutInterval = 30
        plain.setValue("application/json", forHTTPHeaderField: "Content-Type"); plain.setValue("application/json", forHTTPHeaderField: "Accept")
        let asked = variables.keys.sorted().map { "\($0)=\(variables[$0] ?? "")" }.joined(separator: "&")
        return try await ShowcaseRequests.shared.data(for: plain, key: query + asked)
    }
}

struct ShowcaseReadingTransport: HTTPTransport {
    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        guard let url = request.url else { throw ServiceError.invalidResponse }
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        if url.path == "/v1/my/library" {
            let state = query.first { $0.name == "state" }?.value
            let values = ShowcasePreview.reading.filter { state == nil || $0["state"] as? String == state }
            return try ShowcasePreview.answer(["data": values, "pagination": ["page": 1, "count": values.count, "next": NSNull()]], url)
        }
        if url.path.hasSuffix("/recommendations") {
            return try ShowcasePreview.answer(["results": ShowcasePreview.recommendations.compactMap(ShowcasePreview.series).map { ["series": $0, "score": 0.9] as [String: Any] }], url)
        }
        if url.path.contains("/my/") { return try await LibraryCustomizationTransport().data(for: request) }
        if let id = Int(url.lastPathComponent), url.path.hasPrefix("/v1/series/"), let known = ShowcasePreview.series(id) { return try ShowcasePreview.answer(["data": known], url) }
        guard request.httpMethod == nil || request.httpMethod == "GET" else { throw ServiceError.invalidResponse }
        var plain = URLRequest(url: url); plain.timeoutInterval = 30; plain.setValue("application/json", forHTTPHeaderField: "Accept")
        return try await ShowcaseRequests.shared.data(for: plain, key: url.absoluteString)
    }
}
#endif
