import XCTest
@testable import AnimeCore

final class SetupJourneyTests: XCTestCase {
    func testTheGuideOnlyAsksWhatIsNeeded() {
        XCTAssertEqual(SetupStep.questions(for: .init()), [.interests, .accounts, .adult, .video, .reading, .look])
        XCTAssertEqual(SetupStep.questions(for: .init(anime: true, reading: false)), [.interests, .accounts, .adult, .video, .look])
        XCTAssertEqual(SetupStep.questions(for: .init(anime: false, reading: true)), [.interests, .accounts, .adult, .reading, .look])
    }
    func testEveryPathGoesForwardToTheSummaryAndBackToTheWelcome() {
        for interests in [SetupInterests(), .init(anime: true, reading: false), .init(anime: false, reading: true)] {
            var step = SetupStep.welcome, seen: [SetupStep] = []
            while step != .ready, seen.count < 10 { step = step.next(for: interests); seen.append(step) }
            XCTAssertEqual(seen, SetupStep.questions(for: interests) + [.ready])
            var back: [SetupStep] = []
            while let previous = step.previous(for: interests), back.count < 10 { step = previous; back.append(step) }
            XCTAssertEqual(back, SetupStep.questions(for: interests).reversed() + [.welcome])
        }
        XCTAssertEqual(SetupStep.restore.previous(for: .init()), .welcome)
        // A step that no longer applies, after going back and changing the answer.
        XCTAssertEqual(SetupStep.video.next(for: .init(anime: false, reading: true)), .ready)
        XCTAssertEqual(SetupStep.video.previous(for: .init(anime: false, reading: true)), .interests)
    }
    func testInterestsAreKeptAndMeanBothWhenNothingIsSaved() {
        for value in [SetupInterests(), .init(anime: true, reading: false), .init(anime: false, reading: true)] {
            XCTAssertEqual(SetupInterests(saved: value.saved), value)
        }
        XCTAssertEqual(SetupInterests(saved: nil), .init()); XCTAssertEqual(SetupInterests(saved: "other"), .init())
    }
    func testProgressResumesAlsoFromTheOlderGuide() {
        XCTAssertEqual(SetupStep.restoring(saved: nil, older: nil), .welcome)
        XCTAssertEqual(SetupStep.restoring(saved: "unknown", older: 4), .welcome)
        for step in SetupStep.allCases { XCTAssertEqual(SetupStep.restoring(saved: step.rawValue, older: 1), step) }
        let older: [SetupStep] = [.welcome, .accounts, .look, .look, .video, .reading, .ready, .welcome]
        for (value, step) in older.enumerated() { XCTAssertEqual(SetupStep.restoring(saved: nil, older: value), step) }
    }
    func testTheSettingsCardOnlyNamesWhatIsMissing() {
        let nothing = SourceSetupStatus(streamAddons: 0, torrentProviders: 0, torBoxConnected: false, mangaSources: 0)
        let all = SourceSetupStatus(streamAddons: 1, torrentProviders: 0, torBoxConnected: false, mangaSources: 2)
        XCTAssertEqual(SetupNeed.missing(.init(), status: nothing, hasAccount: false, syncs: false), [.video, .reading, .account, .sync])
        XCTAssertEqual(SetupNeed.missing(.init(anime: false, reading: true), status: nothing, hasAccount: true, syncs: true), [.reading])
        XCTAssertEqual(SetupNeed.missing(.init(), status: all, hasAccount: true, syncs: true), [])
        XCTAssertEqual(SetupNeed.hidden(saved: SetupNeed.saved([.sync, .video])), [.sync, .video])
        XCTAssertEqual(SetupNeed.hidden(saved: ""), [])
    }
    func testSuggestedSourcesAreKnownOnesInTheRightLanguage() throws {
        func entry(_ name: String, _ package: String, _ languages: [String], warning: Int = 0, api: String = "1.6") throws -> MangaExtensionDescriptor {
            let object: [String: Any] = ["name": name, "packageName": "eu.kanade.tachiyomi.extension." + package, "apiVersion": api, "versionCode": 1, "versionName": "1.6.1",
                "apkURL": "https://example.org/a.apk", "contentWarning": warning,
                "sources": languages.map { ["id": name + $0, "name": name, "language": $0, "homeURL": "https://example.org"] }]
            return try JSONDecoder().decode(MangaExtensionDescriptor.self, from: JSONSerialization.data(withJSONObject: object))
        }
        let catalog = try [entry("Aster", "en.aster", ["en"]), entry("Brume", "fr.brume", ["fr"]), entry("Comix", "en.comix", ["en"]),
                           entry("Dusk", "en.dusk", ["en"], warning: 3), entry("Old", "en.old", ["en"], api: "1.2"), entry("MangaDex", "all.mangadex", ["en", "fr", "es-419"])]
        XCTAssertEqual(SetupSources.suggested(from: catalog, languages: ["en"]).map(\.name), ["MangaDex", "Comix", "Aster"])
        XCTAssertEqual(SetupSources.suggested(from: catalog, languages: ["fr-CA"]).map(\.name), ["MangaDex", "Brume"])
        XCTAssertEqual(SetupSources.suggested(from: catalog, languages: ["en"], limit: 1).map(\.name), ["MangaDex"])
    }
    func testAdultOptInControlsMatureRatingsAndKeepsOtherPreferences() {
        var filter = MangaBakaContentFilter(ratings: [.safe], includeUnrated: false)
        XCTAssertFalse(filter.allowsMatureSources)
        filter.setAdultContentEnabled(true)
        XCTAssertTrue(filter.allowsMatureSources)
        XCTAssertTrue(filter.ratings.contains(.erotica))
        XCTAssertTrue(filter.ratings.contains(.pornographic))
        XCTAssertFalse(filter.ratings.contains(.suggestive))
        XCTAssertFalse(filter.includeUnrated)
        XCTAssertEqual(MangaBakaContentFilter(saved: filter.saved), filter)
        filter.setAdultContentEnabled(false)
        XCTAssertEqual(filter.ratings, [.safe])
        XCTAssertFalse(filter.allowsMatureSources)
    }
    func testVideoRequiresEitherCompleteRoute() {
        func status(addons: Int = 0, torrents: Int = 0, torbox: Bool = false) -> SourceSetupStatus {
            SourceSetupStatus(streamAddons: addons, torrentProviders: torrents, torBoxConnected: torbox, mangaSources: 0)
        }
        XCTAssertFalse(status().videoConfigured)
        XCTAssertFalse(status(torrents: 1).videoConfigured)
        XCTAssertFalse(status(torbox: true).videoConfigured)
        XCTAssertTrue(status(torrents: 1, torbox: true).videoConfigured)
        XCTAssertTrue(status(addons: 1).videoConfigured)
        XCTAssertFalse(status(addons: 1).readingConfigured)
    }
}
