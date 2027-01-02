import XCTest
import AnimeCore
@testable import AnimeCompanion

/// Cloudstream's engine inside the app, with Cloudstream's own Internet Archive extension. Only on Apple
/// silicon: there is no Java runtime for Intel simulators.
final class CloudstreamEngineTests: XCTestCase {
    func testTheEngineRunsAnExtensionFromItsListToItsVideos() async throws {
        try XCTSkipUnless(CloudstreamEngine.isBundled, "No engine in this build")
        let engine = CloudstreamEngine.shared, clock = ContinuousClock()
        var last = clock.now
        func note(_ step: String) {
            print("CLOUDSTREAM \(step): \(last.duration(to: clock.now)), app \(CloudstreamEngine.appMemory) MB"); last = clock.now
        }
        note("before")
        let hello = try await engine.ask("hello", as: CloudstreamEngineState.self)
        XCTAssertNotNil(hello.engine); note("start \(hello.engine ?? "") \(hello.vm ?? "")")

        let list = try JSONDecoder().decode(CloudstreamRepository.self, from: try await CloudstreamEngine.download(CloudstreamRepository.official, limit: 2_000_000))
        let data = try await CloudstreamEngine.download(try XCTUnwrap(list.pluginLists.first), limit: 10_000_000)
        let plugin = try XCTUnwrap(CloudstreamPlugin.list(data).first { $0.internalName.hasPrefix("InternetArchive") })
        try await engine.install(plugin); note("install")
        let path = engine.file(plugin).path
        let loaded = try await engine.ask("loadPlugin", ["path": path, "url": plugin.url.absoluteString], as: CloudstreamLoaded.self)
        let provider = try XCTUnwrap(loaded.providers.first); note("load \(loaded.providers.map(\.name))")
        let base: [String: Any] = ["provider": provider.name, "plugin": path]

        // The website itself can be away; the engine has to answer all the same.
        do {
            let found = try await engine.ask("search", base.merging(["query": "popeye", "page": 1]) { $1 }, as: CloudstreamPage.self)
            note("search \(found.items.count)")
            guard let first = found.items.first else { return }
            let title = try await engine.ask("load", base.merging(["url": first.url]) { $1 }, as: CloudstreamTitle.self)
            note("title, \(title.episodes.count) episodes")
            guard let wanted = title.filmData ?? title.episodes.first?.data else { return }
            let links = try await engine.ask("loadLinks", base.merging(["data": wanted, "timeoutMs": 60_000]) { $1 }, as: CloudstreamLinks.self)
            note("links \(links.links.map { $0.kind.rawValue + " " + ($0.height.map(String.init) ?? "?") }) \(links.error ?? "")")
        } catch let failure as CloudstreamFailure { note("the website: \(failure.type) \(failure.message)") }
        await engine.remove(plugin)
        XCTAssertFalse(FileManager.default.fileExists(atPath: path)); note("remove")
    }

    /// What Internet Archive's titles, covers and videos answer, one by one, for the log.
    func testSeveralTitlesOfTheInternetArchive() async throws {
        try XCTSkipUnless(CloudstreamEngine.isBundled, "No engine in this build")
        let engine = CloudstreamEngine.shared
        let list = try JSONDecoder().decode(CloudstreamRepository.self, from: try await CloudstreamEngine.download(CloudstreamRepository.official, limit: 2_000_000))
        let data = try await CloudstreamEngine.download(try XCTUnwrap(list.pluginLists.first), limit: 10_000_000)
        let plugin = try XCTUnwrap(CloudstreamPlugin.list(data).first { $0.internalName.hasPrefix("InternetArchive") })
        try await engine.install(plugin)
        let path = engine.file(plugin).path
        let loaded = try await engine.ask("loadPlugin", ["path": path, "url": plugin.url.absoluteString], as: CloudstreamLoaded.self)
        let base: [String: Any] = ["provider": try XCTUnwrap(loaded.providers.first).name, "plugin": path]
        do {
            let home = try await engine.ask("mainPage", base.merging(["page": 1]) { $1 }, as: CloudstreamHome.self)
            let found = try await engine.ask("search", base.merging(["query": "popeye cartoon", "page": 1]) { $1 }, as: CloudstreamPage.self)
            let items = Array((home.sections.first?.items ?? []).prefix(3)) + Array(found.items.prefix(4))
            for item in items {
                print("ARCHIVE \(item.url)")
                if let poster = item.poster {
                    do {
                        let (bytes, response) = try await URLSession.shared.data(from: poster)
                        print("ARCHIVE cover \((response as? HTTPURLResponse)?.statusCode ?? 0) \(response.mimeType ?? "") \(bytes.count) \(response.url?.absoluteString ?? "")")
                    } catch { print("ARCHIVE cover failed \((error as NSError).domain) \((error as NSError).code)") }
                }
                do {
                    let title = try await engine.ask("load", base.merging(["url": item.url]) { $1 }, as: CloudstreamTitle.self)
                    print("ARCHIVE title, film \(title.filmData != nil), \(title.episodes.count) episodes")
                    guard let wanted = title.filmData ?? title.episodes.first?.data else { continue }
                    let links = try await engine.ask("loadLinks", base.merging(["data": wanted, "timeoutMs": 60_000]) { $1 }, as: CloudstreamLinks.self)
                    print("ARCHIVE videos \(links.links.count) \(links.error ?? "")")
                    for link in links.links.prefix(3) { print("ARCHIVE video \(link.kind.rawValue) apple \(link.opensInApplePlayer) \(link.url)") }
                } catch let failure as CloudstreamFailure { print("ARCHIVE failed \(failure.type) \(failure.message)") }
            }
        } catch let failure as CloudstreamFailure { print("ARCHIVE list failed \(failure.type) \(failure.message)") }
        await engine.remove(plugin)
    }

    func testAnUnknownRequestIsAnsweredWithAnError() async throws {
        try XCTSkipUnless(CloudstreamEngine.isBundled, "No engine in this build")
        do { _ = try await CloudstreamEngine.shared.ask("no such request", as: CloudstreamAnything.self); XCTFail("Answered") }
        catch { XCTAssertTrue(error is CloudstreamFailure, "\(error)") }
    }
}
