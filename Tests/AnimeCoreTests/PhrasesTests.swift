import XCTest
@testable import AnimeCore

final class PhrasesTests: XCTestCase {
    private let app = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("App")

    func testATextKeepsItsValuesApartFromItsWords() {
        let count = 7, phrase: Phrase = "Episode \(count) of \("Tidewatch")"
        XCTAssertEqual(phrase.key, "Episode %@ of %@")
        XCTAssertEqual(phrase.values, ["7", "Tidewatch"])
        XCTAssertEqual(phrase.english, "Episode 7 of Tidewatch")
        XCTAssertEqual(L("Episode \(count)"), "Episode 7")
        XCTAssertEqual(L(1, "1 title", "\(count) titles"), "1 title")
        XCTAssertEqual(L(7, "1 title", "\(count) titles"), "7 titles")
        XCTAssertEqual(tr("Slice of Life"), "Slice of Life")
    }

    func testValuesGoWhereTheTranslationPutsThem() {
        XCTAssertEqual(Phrases.fill("Quedan %@ de %@", with: ["2", "9"]), "Quedan 2 de 9")
        XCTAssertEqual(Phrases.fill("%2$@: %1$@", with: ["a", "b"]), "b: a")
        XCTAssertEqual(Phrases.fill("%@% listo", with: ["40"]), "40% listo")
        XCTAssertEqual(Phrases.fill("%@ %% listo", with: ["40"]), "40 % listo")
        // A value with a percent sign of its own isn't read as a place.
        XCTAssertEqual(Phrases.fill("%@ y %@", with: ["100%@", "b"]), "100%@ y b")
        XCTAssertEqual(Phrases.fill("%@ y %@", with: ["a"]), "a y ")
    }

    func testEveryLanguageInTheAppCanBeRead() throws {
        let folders = try FileManager.default.contentsOfDirectory(at: app, includingPropertiesForKeys: nil).filter { $0.pathExtension == "lproj" && $0.lastPathComponent != "en.lproj" }
        XCTAssertFalse(folders.isEmpty)
        for folder in folders {
            let phrases = try XCTUnwrap(Phrases.read(folder.appendingPathComponent("Phrases.strings")), folder.lastPathComponent)
            XCTAssertGreaterThan(phrases.count, 4_000, folder.lastPathComponent)
            let views = try XCTUnwrap(Phrases.read(folder.appendingPathComponent("Localizable.strings")), folder.lastPathComponent)
            XCTAssertNotNil(views["Settings"], folder.lastPathComponent)
        }
        XCTAssertNil(Phrases.read(app.appendingPathComponent("nowhere.lproj/Phrases.strings")))
    }
}
