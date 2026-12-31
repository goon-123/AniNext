import XCTest
import UIKit
import AnimeCore
@testable import AnimeCompanion

/// Translating made-up pages inside the app, without a network.
final class PageTranslationAppTests: XCTestCase {
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent("page-translation-\(UUID().uuidString)", isDirectory: true)
    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    private struct Answers: PageTranslator {
        let name = "answers"
        var error: PageTranslationError?
        let asked = Asked()
        func translate(_ job: PageTranslationJob) async throws -> [String] {
            await asked.add(job)
            if let error { throw error }
            return job.texts.map { PageTranslationPreview.words[$0] ?? $0 }
        }
    }
    private actor Asked { var jobs: [PageTranslationJob] = []; func add(_ job: PageTranslationJob) { jobs.append(job) } }
    private func tools(_ translator: any PageTranslator) -> PageTranslation.Tools {
        .init(turns: PageTranslationTurns([translator]), archive: PageTranslationArchive(folder: folder)) { page, _ in PageTranslationPreview.lines(on: page) }
    }
    private func page(height: Int = 1300) -> Data {
        let format = UIGraphicsImageRendererFormat(); format.scale = 1; format.opaque = true
        return UIGraphicsImageRenderer(size: CGSize(width: 600, height: height), format: format).pngData { context in
            UIColor(red: 0.2, green: 0.45, blue: 0.5, alpha: 1).setFill(); context.fill(CGRect(x: 0, y: 0, width: 600, height: height))
            PageTranslationPreview.draw(in: context.cgContext)
        }
    }
    private func source(_ language: String) -> MangaSourceReference {
        .init(extensionID: "owned", sourceID: "translation", name: "Translation fixture", language: language, homeURL: "https://owned.example")
    }

    func testATranslatedPageKeepsItsSizeAndOnlyChangesAroundTheWords() async throws {
        let data = page(), answers = Answers()
        let began = Date()
        let outcome = try await PageTranslation.make(data, width: 1200, language: "ko", target: "en", context: [], tools: tools(answers))
        print("One page took \(Date().timeIntervalSince(began)) s in this build")
        let translated = try XCTUnwrap(outcome.bitmap)
        let shown = try await MangaImagePipeline().image(key: .init(source: "owned", version: "1", page: .init(index: 0, imageURL: "https://owned.example/1")), width: 1200) { data }
        XCTAssertEqual(translated.width, shown.width); XCTAssertEqual(translated.height, shown.height)
        XCTAssertEqual(translated.tiles.count, shown.tiles.count)
        XCTAssertTrue(translated.translated); XCTAssertFalse(shown.translated)
        XCTAssertEqual(Set(outcome.words), ["정말로 괜찮은 거예요?", "네, 물론이죠.", "그날 밤, 항구에서"])
        let before = try pixels(shown), after = try pixels(translated)
        func changed(_ area: CGRect) -> Int {
            var count = 0
            for y in Int(area.minY)..<Int(area.maxY) { for x in Int(area.minX)..<Int(area.maxX) {
                let i = (y * 600 + x) * 4
                if (0..<3).contains(where: { abs(Int(before[i + $0]) - Int(after[i + $0])) > 24 }) { count += 1 }
            } }
            return count
        }
        XCTAssertGreaterThan(changed(CGRect(x: 110, y: 122, width: 208, height: 82)), 300, "The first balloon was lettered")
        XCTAssertGreaterThan(changed(CGRect(x: 322, y: 492, width: 190, height: 38)), 100, "The second balloon was lettered")
        XCTAssertGreaterThan(changed(CGRect(x: 62, y: 742, width: 236, height: 34)), 100, "The caption was lettered")
        XCTAssertLessThan(changed(CGRect(x: 0, y: 820, width: 600, height: 480)), 10, "Art away from the words stays")
        XCTAssertLessThan(changed(CGRect(x: 380, y: 0, width: 220, height: 420)), 10, "Art beside a balloon stays")
        let picture = XCTAttachment(image: UIImage(cgImage: translated.image)); picture.name = "Translated-Page"; picture.lifetime = .keepAlways; add(picture)

        _ = try await PageTranslation.make(data, width: 1200, language: "ko", target: "en", context: [], tools: tools(answers))
        let asked = await answers.asked.jobs.count
        XCTAssertEqual(asked, 1, "A page read again must not be sent again")
    }
    func testPagesDecodeAtTheReadersSizeWhateverTheirShape() async throws {
        for (height, width) in [(400, 600), (1300, 1170), (9000, 1290)] {
            let data = page(height: height), pipeline = MangaImagePipeline()
            let shown = try await pipeline.image(key: .init(source: "owned", version: "1", page: .init(index: height, imageURL: "https://owned.example/\(height)")), width: width) { data }
            let whole = try XCTUnwrap(MangaImagePipeline.wholePage(data, width: width))
            XCTAssertEqual(whole.width, shown.width); XCTAssertEqual(whole.height, shown.height)
        }
    }
    @MainActor
    func testNothingIsReadOrSentUntilItsTurnedOnAndFailuresKeepTheOriginal() async throws {
        let failing = Answers(error: .noCredit("ChatGPT")), data = page()
        let translation = PageTranslation(tools: { self.tools(failing) })
        let key = MangaImageKey(source: "owned", version: UUID().uuidString, page: .init(index: 0, imageURL: "https://owned.example/off"))
        let request = PageTranslation.Request(key: key, width: 600, onScreen: true) { data }
        let shown = try await MangaImagePipeline.shared.image(key: key, width: 600) { data }
        let choice = PageTranslationSettings.shared.choice
        defer { PageTranslationSettings.shared.choice = choice }
        PageTranslationSettings.shared.choice = .init(target: "en")
        translation.want([request])
        try await Task.sleep(for: .milliseconds(200))
        var asked = await failing.asked.jobs.count
        XCTAssertEqual(asked, 0); XCTAssertEqual(translation.status, .idle)

        translation.start(source: source("ko")); translation.want([request])
        for _ in 0..<1200 { if case .failed = translation.status { break }; try await Task.sleep(for: .milliseconds(50)) }
        guard case .failed = translation.status else { return XCTFail("The reason must be shown") }
        XCTAssertNil(translation.picture(key, instead: shown))
        translation.want([request]); try await Task.sleep(for: .milliseconds(200))
        asked = await failing.asked.jobs.count
        XCTAssertEqual(asked, 1, "After a failure nothing is sent until Retry")
        translation.stop()
        XCTAssertEqual(translation.status, .idle)
    }
    @MainActor
    func testAReadyPageIsAnnouncedShownAndPutAwayWhenTurnedOff() async throws {
        let data = page(), translation = PageTranslation(tools: { self.tools(Answers()) })
        let key = MangaImageKey(source: "owned", version: UUID().uuidString, page: .init(index: 0, imageURL: "https://owned.example/on"))
        let shown = try await MangaImagePipeline.shared.image(key: key, width: 600) { data }
        let choice = PageTranslationSettings.shared.choice
        defer { PageTranslationSettings.shared.choice = choice }
        PageTranslationSettings.shared.choice = .init(target: "en")
        var ready: [MangaImageKey?] = []
        let owner = NSObject()
        translation.attach(owner) { ready.append($0) }
        // The source says "all", so the letters on the page tell its language.
        translation.start(source: source("all"))
        translation.want([.init(key: key, width: 600, onScreen: true) { data }])
        for _ in 0..<1200 where !ready.contains(key) { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertTrue(ready.contains(key))
        XCTAssertEqual(translation.picture(key, instead: shown)?.translated, true)
        translation.stop()
        XCTAssertNil(translation.picture(key, instead: shown))
        translation.detach(owner)
    }
    @MainActor
    func testPagesAlreadyInTheChosenLanguageSaySo() async throws {
        let answers = Answers(), data = page(), translation = PageTranslation(tools: { self.tools(answers) })
        let choice = PageTranslationSettings.shared.choice
        defer { PageTranslationSettings.shared.choice = choice }
        PageTranslationSettings.shared.choice = .init(target: "en")
        translation.start(source: source("en"))
        translation.want([.init(key: .init(source: "owned", version: "1", page: .init(index: 0, imageURL: "https://owned.example/en")), width: 600, onScreen: true) { data }])
        try await Task.sleep(for: .milliseconds(300))
        guard case .failed(let reason) = translation.status else { return XCTFail("It must say why nothing happens") }
        XCTAssertTrue(reason.contains("English"))
        let asked = await answers.asked.jobs.count
        XCTAssertEqual(asked, 0)
    }
    /// Apple's own reading of a tall made-up page, where the simulator offers it.
    func testAppleReadsTheWordsOnATallPage() throws {
        let format = UIGraphicsImageRendererFormat(); format.scale = 1; format.opaque = true
        let image = UIGraphicsImageRenderer(size: CGSize(width: 800, height: 4000), format: format).image { context in
            UIColor.white.setFill(); context.fill(CGRect(x: 0, y: 0, width: 800, height: 4000))
            for (text, y) in [("GOOD MORNING", 300), ("WHERE ARE YOU", 1130), ("SEE YOU SOON", 3500)] {
                (text as NSString).draw(at: CGPoint(x: 200, y: y), withAttributes: [.font: UIFont.boldSystemFont(ofSize: 44), .foregroundColor: UIColor.black])
            }
        }
        let lines: [PageTextLine]
        do { lines = try PageTextReader.lines(on: XCTUnwrap(image.cgImage), language: "en") }
        catch { throw XCTSkip("Text recognition isn't available here: \(error)") }
        guard !lines.isEmpty else { throw XCTSkip("Text recognition found nothing here") }
        XCTAssertEqual(lines.map { $0.text.uppercased() }, ["GOOD MORNING", "WHERE ARE YOU", "SEE YOU SOON"], "Each line once, though the parts overlap")
        XCTAssertEqual(lines[2].y, 3500.0 / 4000, accuracy: 0.01)
    }

    private func pixels(_ bitmap: MangaBitmap) throws -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: 600 * bitmap.height * 4)
        let context = try XCTUnwrap(CGContext(data: &bytes, width: 600, height: bitmap.height, bitsPerComponent: 8, bytesPerRow: 2400,
                                              space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        var top = 0
        for tile in bitmap.tiles {
            let image = try XCTUnwrap(tile.cgImage)
            context.draw(image, in: CGRect(x: 0, y: bitmap.height - top - image.height, width: 600, height: image.height))
            top += image.height
        }
        return bytes
    }
}
