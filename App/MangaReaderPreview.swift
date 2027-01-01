#if DEBUG
import UIKit
import SwiftUI
import WebKit
import AnimeCore

struct ReaderLaunchPreview: View {
    @State private var route: MangaReaderRoute?

    var body: some View {
        MangaReaderPresentation(route: $route)
            .onAppear {
                let source = MangaSourceReference(installation: MangaReaderPreview.extensionState.installations[0],
                                                  source: MangaReaderPreview.runtimeSource)
                let book = MangaReaderPreview.book(MangaReaderPreview.titles[0])
                let chapters = MangaChapterSequence.readingOrder(book.chapters)
                route = MangaReaderRoute(title: .init(source: source, manga: book.manga),
                                         chapters: chapters, chapter: chapters[0])
            }
    }
}


/// Owned artwork and stories for native UI/image tests. Excluded from Release.
@MainActor
enum MangaReaderPreview {
    static var active: Bool { ProcessInfo.processInfo.arguments.contains("--ui-webtoon-preview") }
    static let package = "eu.kanade.tachiyomi.extension.en.webtoonpreview"
    static func owns(_ id: String) -> Bool { active && (id == package || ShowcasePreview.copies && id.hasPrefix(package + ".")) }
    static let sourceSettings = MangaSourceSettingsSchema(sourceID: sourceID, settings: [
        .init(id: "0", key: "quality", title: "Image quality", control: .choice,
              choices: [.init(label: "Standard", value: "standard"), .init(label: "High", value: "high")], defaultValue: .string("standard")),
        .init(id: "1", key: "split", title: "Split wide images", control: .toggle, defaultValue: .boolean(false)),
        .init(id: "2", key: "mirror", title: "Source address", control: .text, defaultValue: .string("https://webtoon-preview.invalid")),
        .init(id: "3", key: "website_password", title: "Website password", control: .text),
        .init(id: "4", key: "genres", title: "Preferred genres", control: .multiChoice,
              choices: [.init(label: "Adventure", value: "adventure"), .init(label: "Fantasy", value: "fantasy")], defaultValue: .stringSet([]))
    ])
    private static var settingsDefaults: UserDefaults {
        let args = ProcessInfo.processInfo.arguments
        let session = args.firstIndex(of: "--ui-webtoon-session").flatMap { args.indices.contains($0+1) ? args[$0+1] : nil } ?? "default"
        return UserDefaults(suiteName: "com.animecompanion.source-settings-preview.\(session)")!
    }
    static func loadSourceSettings() throws -> MangaSourceSettings {
        guard let data = settingsDefaults.data(forKey: "settings") else { return .init() }
        return try MangaSourceSettings.decode(data)
    }
    static func saveSourceSettings(_ value: MangaSourceSettings) throws {
        settingsDefaults.set(try value.encoded(), forKey: "settings")
    }
    /// `--ui-numbered-source` gives it an ID like real extensions have. Only those can be exported.
    private static let sourceID = ProcessInfo.processInfo.arguments.contains("--ui-numbered-source") ? "8100000000000000001" : "preview-en"
    static let runtimeSource = MangaRuntimeSource(index: 0, id: sourceID, name: "Glass House", language: "en",
        homeURL: "https://webtoon-preview.invalid", supportsLatest: true)
    /// `--ui-migration-preview` adds a second source with the same owned titles,
    /// so migration and search-all-sources tests have a replacement to find.
    /// Its address is a public documentation domain, so its website opens in
    /// the in-app browser.
    static var migrationActive: Bool { ProcessInfo.processInfo.arguments.contains("--ui-migration-preview") }
    static let mirrorSource = MangaRuntimeSource(index: 1, id: "preview-mirror", name: "Harbor Mirror", language: "en",
        homeURL: "https://example.org", supportsLatest: true)
    static let showcaseSources = [runtimeSource,
        MangaRuntimeSource(index: 0, id: "preview-harbor", name: "Harbor Mirror", language: "en", homeURL: "https://harbor-preview.invalid", supportsLatest: true),
        MangaRuntimeSource(index: 0, id: "preview-lane", name: "Paper Lane", language: "en", homeURL: "https://lane-preview.invalid", supportsLatest: true)]
    /// The two other sources of `--ui-showcase-copies`, each with its own icon.
    private static let copyDescriptors: [MangaExtensionDescriptor] = showcaseSources.dropFirst().map { source in
        let value: [String: Any] = [
            "name": source.name, "packageName": package + "." + source.id.replacingOccurrences(of: "preview-", with: ""), "apiVersion": "1.6", "versionCode": 1, "versionName": "1.6.0",
            "apkURL": source.homeURL + "/source.apk", "contentWarning": 0, "sha256": String(repeating: "a", count: 64), "iconURL": "https://webtoon-preview.invalid/icon.png",
            "sources": [["id": source.id, "name": source.name, "language": source.language, "homeURL": source.homeURL]]
        ]
        return try! JSONDecoder().decode(MangaExtensionDescriptor.self, from: JSONSerialization.data(withJSONObject: value))
    }
    static var runtimeSources: [MangaRuntimeSource] { migrationActive ? [runtimeSource, mirrorSource] : [runtimeSource] }
    static let descriptor: MangaExtensionDescriptor = {
        let value: [String: Any] = [
            "name": "Glass House", "packageName": package, "apiVersion": "1.6", "versionCode": 1, "versionName": "1.6.0",
            "apkURL": "https://webtoon-preview.invalid/source.apk", "contentWarning": 0, "sha256": String(repeating: "a", count: 64),
            "iconURL": "https://webtoon-preview.invalid/icon.png",
            "sources": runtimeSources.map { ["id": $0.id, "name": $0.name, "language": $0.language, "homeURL": $0.homeURL] }
        ]
        return try! JSONDecoder().decode(MangaExtensionDescriptor.self, from: JSONSerialization.data(withJSONObject: value))
    }()
    static var extensionState: MangaExtensionState {
        let inspection = MangaExtensionInspectionPreview.make(package: package, sources: runtimeSources)
        var value = MangaExtensionState()
        value.repositoryAdded = true
        value.installations = [try! InstalledMangaExtension(descriptor: descriptor, inspection: inspection)] + (moreActive ? MoreSourcesPreview.installed() : [])
        if ShowcasePreview.copies {
            for (entry, source) in zip(copyDescriptors, showcaseSources.dropFirst()) {
                value.installations.append(try! InstalledMangaExtension(descriptor: entry, inspection: MangaExtensionInspectionPreview.make(package: entry.id, sources: [source])))
            }
        }
        return value
    }
    /// `--ui-more-sources` fills My sources: made-up sources in every state,
    /// an update and a few to add. Only the first one can be opened.
    static var moreActive: Bool { ProcessInfo.processInfo.arguments.contains("--ui-more-sources") }
    static var catalog: MangaExtensionCatalog {
        let entry = try! JSONSerialization.jsonObject(with: JSONEncoder().encode(descriptor))
        return try! JSONDecoder().decode(MangaExtensionCatalog.self, from: JSONSerialization.data(withJSONObject: [
            "name": "Owned preview", "signingKey": "owned", "extensions": [entry] + (moreActive ? MoreSourcesPreview.offered : [])
        ]))
    }
    static func iconPipeline(for id: String) -> ArtworkPipeline {
        id.hasSuffix(".harbor") ? harborIcon : id.hasSuffix(".lane") ? laneIcon : iconPipeline
    }
    private static let harborIcon = icon("H", UIColor(red: 0.95, green: 0.62, blue: 0.40, alpha: 1))
    private static let laneIcon = icon("P", UIColor(red: 0.70, green: 0.62, blue: 0.96, alpha: 1))
    static let iconPipeline = icon("G", UIColor(red: 0.25, green: 0.65, blue: 0.67, alpha: 1))
    private static func icon(_ letter: String, _ color: UIColor) -> ArtworkPipeline {
        let format = UIGraphicsImageRendererFormat(); format.scale = 1
        let data = UIGraphicsImageRenderer(size: CGSize(width: 96, height: 96), format: format).pngData { context in
            color.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 96, height: 96))
            (letter as NSString).draw(at: CGPoint(x: 24, y: 14), withAttributes: [
                .font: UIFont.systemFont(ofSize: 56, weight: .bold), .foregroundColor: UIColor.black
            ])
        }
        return ArtworkPipeline(data: ArtworkDataClient(transport: MangaPreviewIconTransport(data: data)))
    }
    static let titles = DesignTourPreview.active ? (0..<DesignTourPreview.sourceCount).map(DesignTourPreview.savedTitle)
        : ["The Glass Harbor", "Orbit Runner", "Lanterns After Rain", "A Map of Tomorrow", "Silent Tide", "Blue Hour"].enumerated().map { index, title in
            if detailsActive, index == 3 { return detailedTitle }
            // The last one has no author or status, like many sources' titles.
            return SourceManga(url: "/series/\(index)", title: title, author: index == 5 ? "" : "AnimeCompanion Preview", description:
                "An original preview story about a quiet harbor, a missing map, and the lights that appear after the last ferry. Artwork in this preview is drawn by the app for testing.",
                genre: "Adventure, Fantasy, Webtoon", status: index == 5 ? 0 : 2, thumbnailURL: "https://webtoon-preview.invalid/cover/\(index)")
        }
    /// `--ui-details-preview` gives one title what real sources often have: a
    /// release note in its name, other titles in its description, many genres.
    nonisolated static var detailsActive: Bool { ProcessInfo.processInfo.arguments.contains("--ui-details-preview") }
    private static var detailedTitle: SourceManga {
        SourceManga(url: "/series/3", title: "A Map of Tomorrow (RAW)", author: "Mara Quill", description:
            "Alternative Titles: 明日の地図, Ashita no Chizu, Mapa del Mañana\n\nAn original preview story about a mapmaker who draws streets a day before they exist.",
            genre: "Manga, Adventure, Fantasy, Slice of Life, Supernatural, Psychological, Mystery, Drama, School Life, Historical, Time Travel, Coming of Age, Found Family, Award Winning",
            status: 1, thumbnailURL: "https://webtoon-preview.invalid/cover/3")
    }
    /// `--ui-check-passes` puts a security check in front of Harbor Mirror that
    /// clears by itself, `--ui-check-waits` one that waits for the person. Both
    /// are owned pages; nothing is loaded from the network.
    private static var check: String? {
        let args = ProcessInfo.processInfo.arguments
        return ["--ui-check-passes", "--ui-check-waits"].first { args.contains($0) }
    }
    private static let checkCookie = "owned_check"
    static func requireCheck(sourceID: String) throws {
        guard check != nil, sourceID == mirrorSource.id, let page = URL(string: mirrorSource.homeURL + "/search") else { return }
        let key = MangaRuntime.sessionKey(apkSHA256: String(repeating: "a", count: 64), sourceID: sourceID)
        guard !MangaSourceCookieJar.shared.cookies(source: key).contains(where: { $0.name == checkCookie }) else { return }
        MangaWebsiteCheck.noteChallenge(source: key, url: page)
        throw MangaExtensionError.websiteVerification
    }
    static func showsCheck(in web: WKWebView, page: URL) async -> Bool {
        guard active, let check, let host = page.host,
              let cookie = HTTPCookie(properties: [.name: checkCookie, .value: "1", .domain: host, .path: "/", .secure: true]) else { return false }
        await web.configuration.websiteDataStore.httpCookieStore.setCookie(cookie)
        let clears = check == "--ui-check-passes"
            ? "<script>setTimeout(() => { document.title = 'Harbor Mirror'; document.getElementById('challenge-stage').remove() }, 3000)</script>" : ""
        web.loadHTMLString("<!doctype html><title>Just a moment...</title><meta name=viewport content='width=device-width'><h1>Harbor Mirror</h1><p id='challenge-stage'>Checking your browser</p>" + clears, baseURL: page)
        return true
    }
    private static var failedCatalog = false
    static func browse(sourceID: String, query: String, page: Int, filters: [MangaSourceFilter]) async throws -> SourceMangaPage {
        guard ShowcasePreview.copies, sourceID != runtimeSource.id else { return try await browse(query: query, page: page, filters: filters) }
        let place = sourceID.replacingOccurrences(of: "preview-", with: "")
        return SourceMangaPage(mangas: page > 1 ? [] : titles.indices.map { ShowcasePreview.copy($0, from: place) }.filter {
            query.isEmpty || $0.title.localizedCaseInsensitiveContains(query) || $0.description.localizedCaseInsensitiveContains(query) }, hasNext: false)
    }
    /// An owned filter sheet covering every kind the app shows.
    static let filterSheet: [MangaSourceFilter] = [
        .init(kind: .header, name: "Filters apply to Glass House titles"),
        .init(kind: .select, name: "Status", options: ["Any", "Ongoing", "Completed"]),
        .init(kind: .sort, name: "Sort", options: ["Popular", "Title"], sort: .init(index: 0, ascending: false)),
        .init(kind: .separator, name: ""),
        .init(kind: .text, name: "Author"),
        .init(kind: .checkbox, name: "Only with chapters"),
        .init(kind: .group, name: "Genres", filters: ["Adventure", "Fantasy", "Mystery"].map { .init(kind: .tristate, name: $0) })
    ]
    static func filters() async throws -> [MangaSourceFilter] {
        try await Task.sleep(for: .milliseconds(150))
        return filterSheet
    }
    /// `--ui-slow-source-search`: Harbor Mirror takes twenty seconds, or the number that
    /// follows, and has only other titles for the series that is in no source.
    static func slowSearch(sourceID: String, query: String) async throws -> SourceMangaPage? {
        let arguments = ProcessInfo.processInfo.arguments
        guard sourceID == mirrorSource.id, let flag = arguments.firstIndex(of: "--ui-slow-source-search") else { return nil }
        try await Task.sleep(for: .seconds(arguments.dropFirst(flag + 1).first.flatMap { Int($0) } ?? 20))
        guard query.contains("Paper Moon") else { return nil }
        return SourceMangaPage(mangas: titles.suffix(3), hasNext: false)
    }
    static func browse(query: String, page: Int, filters: [MangaSourceFilter]) async throws -> SourceMangaPage {
        guard !filters.isEmpty else { return try await browse(query: query, page: page) }
        // "Completed" keeps the even titles; sorting by title, ascending, reverses them.
        var result = titles.filter { query.isEmpty || $0.title.localizedCaseInsensitiveContains(query) }
        if filters.first(where: { $0.name == "Status" })?.index == 2 { result = result.enumerated().filter { $0.offset % 2 == 0 }.map(\.element) }
        if let sort = filters.first(where: { $0.kind == .sort })?.sort, sort.index == 1 {
            result.sort { sort.ascending ? $0.title < $1.title : $0.title > $1.title }
        }
        return SourceMangaPage(mangas: page == 1 ? result : [], hasNext: false)
    }
    static func browse(query: String, page: Int) async throws -> SourceMangaPage {
        let args = ProcessInfo.processInfo.arguments
        if args.contains("--ui-catalog-offline") { throw URLError(.notConnectedToInternet) }
        if args.contains("--ui-manga-pagination"), query.isEmpty {
            // Slow enough to catch a footer cancelling its own next-page task.
            try await Task.sleep(for: .milliseconds(450))
            if args.contains("--ui-manga-pagination-error"), page == 2, !failedCatalog {
                failedCatalog = true; throw URLError(.notConnectedToInternet)
            }
            let batch = page == 3 ? 2 : page
            let entries = titles.enumerated().map { index, manga in
                SourceManga(url: "/catalog/\(batch)/\(index)", title: manga.title + " · \(batch)",
                            thumbnailURL: slowCovers || coversGetReadyBetween ? "https://webtoon-preview.invalid/cover/\(launch)-\(batch)/\(index)" : manga.thumbnailURL)
            }
            return SourceMangaPage(mangas: entries, hasNext: args.contains("--ui-manga-pagination-error") ? page < 2 : page < 4)
        }
        if DesignTourPreview.long, query.isEmpty {
            try await Task.sleep(for: .milliseconds(300))
            return SourceMangaPage(mangas: Array(titles.dropFirst((page - 1) * 40).prefix(40)), hasNext: page * 40 < titles.count)
        }
        return SourceMangaPage(mangas: page == 1 ? titles.filter { query.isEmpty || $0.title.localizedCaseInsensitiveContains(query) } : [], hasNext: false)
    }
    /// `--ui-chapter-groups-preview`: a long list from three scanlation groups.
    /// Harbor Scans has 1–60, Tide Team 1–40 and 50–60, Lantern TL 30–45, so
    /// priority mode has overlaps to fold and gaps to fill.
    static var chapterGroupsActive: Bool { ProcessInfo.processInfo.arguments.contains("--ui-chapter-groups-preview") }
    static func groupedChapters(_ manga: SourceManga) -> [SourceMangaChapter] {
        let groups: [(name: String, slug: String, has: (Int) -> Bool)] = [
            ("Harbor Scans", "harbor", { _ in true }),
            ("Tide Team", "tide", { $0 <= 40 || $0 >= 50 }),
            ("Lantern TL", "lantern", { (30...45).contains($0) })
        ]
        // Newest first, as sources list them.
        return (1...60).reversed().flatMap { number in
            groups.enumerated().filter { $0.element.has(number) }.map { offset, group in
                SourceMangaChapter(url: manga.url + "/\(group.slug)/\(number)", name: "Chapter \(number)",
                                   uploadedAt: 1_700_000_000_000 + Int64(number) * 86_400_000 + Int64(offset) * 3_600_000,
                                   scanlator: group.name, chapterNumber: Double(number))
            }
        }
    }
    static func book(_ manga: SourceManga) -> MangaBook {
        if ShowcasePreview.copies { return MangaBook(manga: manga, chapters: ShowcasePreview.copyChapters(manga)) }
        if chapterGroupsActive { return MangaBook(manga: manga, chapters: groupedChapters(manga)) }
        return MangaBook(manga: manga, chapters: (1...(DesignTourPreview.active ? 24 : 4)).reversed().map {
            SourceMangaChapter(url: manga.url + "/chapter/\($0)", name: "Chapter \($0)", uploadedAt: 1_790_000_000_000,
                              scanlator: ShowcasePreview.active ? "" : "Owned preview", chapterNumber: Double($0))
        })
    }
    private static var failedChapter = false
    static func pages(_ chapter: SourceMangaChapter) throws -> [SourceMangaImage] {
        if ProcessInfo.processInfo.arguments.contains("--ui-webtoon-chapter-runtime-error"), !failedChapter {
            failedChapter = true
            throw MangaRuntimeIssue(kind: "unsupportedAPI", api: "kotlin.text.MatchGroupCollection")
        }
        return (0..<(ShowcasePreview.active ? ShowcasePreview.pageCount : LibraryCustomizationPreview.active ? 3 : 8)).map { SourceMangaImage(index: 30 - $0, url: chapter.url,
            imageURL: "https://webtoon-preview.invalid\(chapter.url)/page/\($0)") }
    }
    /// `--ui-slow-covers`: the first page's covers take a moment and each fails
    /// once, as on a busy connection. Their addresses are new at every launch,
    /// so none is on the device yet.
    private static var slowCovers: Bool { ProcessInfo.processInfo.arguments.contains("--ui-slow-covers") }
    private static let launch = String(UInt32.random(in: 1..<UInt32.max), radix: 36)
    private static var stumbled = Set<String>()
    static func slowCover(_ image: SourceMangaImage) async throws {
        guard slowCovers else { return }
        try await Task.sleep(for: .milliseconds(300))
        if stumbled.insert(image.imageURL).inserted { throw URLError(.networkConnectionLost) }
    }
    /// `--ui-covers-ready-between`: every cover gets ready right after its place
    /// was drawn empty and before it asks for it, as covers made ready ahead of a
    /// fast scroll sometimes do.
    private static var coversGetReadyBetween: Bool { ProcessInfo.processInfo.arguments.contains("--ui-covers-ready-between") }
    static func finishBetween(_ work: () async -> Void) async {
        if coversGetReadyBetween { await work() }
    }
    private static var failed = Set<String>()
    static func image(_ image: SourceMangaImage) throws -> Data {
        // Keep the failure beyond the initial preload window, so a canceled
        // preload cannot consume the one-shot failure before the retry test.
        // A quiet background prefetch of that page always fails and never uses
        // it up: the reader then loads the page again when it's shown, and that
        // load is the one that fails once.
        if ProcessInfo.processInfo.arguments.contains("--ui-webtoon-failed-page"), image.imageURL.hasSuffix(LibraryCustomizationPreview.active ? "/page/1" : "/page/5"),
           MangaRuntime.quietSourceLoad || failed.insert(image.imageURL).inserted { throw ArtworkError.invalidData }
        let cover = image.imageURL.contains("/cover/")
        let index = Int(image.imageURL.split(separator: "/").last ?? "0") ?? 0
        if ShowcasePreview.active { return try cover ? ShowcasePreview.cover(index) : ShowcasePreview.page(index) }
        if cover, DesignTourPreview.active { return DesignTourPreview.picture(index * 13 + 5) }
        let size = CGSize(width: 600, height: cover ? 900 : (LibraryCustomizationPreview.active ? 1200 : (index == 0 ? 2400 : 1300)))
        let renderer = UIGraphicsImageRenderer(size: size, format: {
            let f = UIGraphicsImageRendererFormat(); f.scale = 1; f.opaque = true; return f
        }())
        return renderer.pngData { context in
            let cg = context.cgContext
            let palettes: [[UIColor]] = [
                [UIColor(red: 0.08, green: 0.25, blue: 0.35, alpha: 1), UIColor(red: 0.25, green: 0.65, blue: 0.67, alpha: 1)],
                [UIColor(red: 0.12, green: 0.10, blue: 0.31, alpha: 1), UIColor(red: 0.65, green: 0.46, blue: 0.77, alpha: 1)],
                [UIColor(red: 0.36, green: 0.18, blue: 0.17, alpha: 1), UIColor(red: 0.87, green: 0.60, blue: 0.33, alpha: 1)]
            ]
            let colors = palettes[index % palettes.count]
            let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors.map(\.cgColor) as CFArray, locations: [0, 1])!
            cg.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: size.width, y: size.height), options: [])
            for panel in 0..<(cover ? 4 : Int(size.height / 350)) {
                let rect = CGRect(x: 34, y: CGFloat(panel) * 350 + 40, width: 532, height: 300)
                cg.setFillColor(UIColor.black.withAlphaComponent(0.20).cgColor); cg.fill(rect)
                cg.setStrokeColor(UIColor.white.withAlphaComponent(0.35).cgColor); cg.setLineWidth(2); cg.stroke(rect.insetBy(dx: 14, dy: 14))
                cg.setFillColor(colors[1].withAlphaComponent(0.65).cgColor)
                cg.fillEllipse(in: CGRect(x: 280, y: rect.minY + 30, width: 190, height: 190))
                let text = cover ? titles[index % titles.count].title : "Page \(index + 1) · Panel \(panel + 1)"
                (text as NSString).draw(in: CGRect(x: 62, y: rect.minY + 200, width: 450, height: 90),
                    withAttributes: [.font: UIFont.systemFont(ofSize: cover ? 42 : 28, weight: .bold), .foregroundColor: UIColor.white])
            }
            if PageTranslationPreview.active, !cover { PageTranslationPreview.draw(in: cg) }
        }
    }
}

private struct MangaPreviewIconTransport: HTTPTransport {
    let data: Data
    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        guard request.url?.absoluteString == "https://webtoon-preview.invalid/icon.png", let url = request.url,
              let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "image/png"]) else {
            throw ArtworkError.invalidURL
        }
        return (data, response)
    }
}

@MainActor
private enum MoreSourcesPreview {
    private static func entry(_ name: String, _ languages: [String], version: Int = 1) -> [String: Any] {
        let key = name.lowercased().filter(\.isLetter)
        return ["name": name, "packageName": "eu.kanade.tachiyomi.extension." + key, "apiVersion": "1.6", "versionCode": version, "versionName": "1.6.\(version)",
                "apkURL": "https://webtoon-preview.invalid/\(key).apk", "contentWarning": 0, "sha256": String(repeating: "a", count: 64),
                "iconURL": "https://webtoon-preview.invalid/\(key).png",
                "sources": languages.map { ["id": key + "-" + $0, "name": name, "language": $0, "homeURL": "https://webtoon-preview.invalid"] }]
    }
    static var offered: [[String: Any]] {
        [entry("Lantern Comics", ["en"], version: 2), entry("Night Ferry", ["en"]), entry("Driftwood", ["en", "es", "fr"]), entry("Cuentos del Puerto", ["es"])]
    }
    static func installed() -> [InstalledMangaExtension] {
        let results: [(String, [String], MangaSourceCheckRecord.Result?)] = [
            ("Lantern Comics", ["en"], .read), ("Harbor Tales", ["en"], .verification), ("Paper Kite", ["en", "es"], .failed), ("Quiet Moon", ["fr"], nil)]
        return results.map { name, languages, result in
            let value = try! JSONDecoder().decode(MangaExtensionDescriptor.self, from: JSONSerialization.data(withJSONObject: entry(name, languages)))
            let sources = value.sources.enumerated().map { index, source in
                MangaRuntimeSource(index: index, id: source.id, name: source.name, language: source.language, homeURL: "https://webtoon-preview.invalid", supportsLatest: true)
            }
            var installed = try! InstalledMangaExtension(descriptor: value, inspection: MangaExtensionInspectionPreview.make(package: value.packageName, version: value.versionName, sources: sources))
            if result == nil { installed.enabled = false }
            for source in installed.references {
                guard let result else { continue }
                MangaSourceCheckHistory().save(.init(result: result, stage: result == .read ? nil : MangaSourceCheck.Stage.pages.title,
                                                     detail: result == .read ? "" : "The website answered 503.", extensionVersion: "1.6.1",
                                                     checkedAt: Date().addingTimeInterval(-7200), origin: result == .read ? nil : .website), for: source.id)
            }
            return installed
        }
    }
}

private enum MangaExtensionInspectionPreview {
    static func make(package: String, version: String = "1.6.0", sources: [MangaRuntimeSource]) -> MangaExtensionInspection {
        let items = sources.map { try! JSONSerialization.jsonObject(with: JSONEncoder().encode($0)) }
        return try! JSONDecoder().decode(MangaExtensionInspection.self, from:
            JSONSerialization.data(withJSONObject: ["packageName": package, "versionName": version, "sources": items]))
    }
}
#endif
