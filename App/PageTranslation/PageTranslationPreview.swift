#if DEBUG
import UIKit
import AnimeCore

/// Made-up pages with speech balloons, and a translator that answers without a network,
/// for tests. `--ui-translate-preview`; with `--ui-translate-fails` the first page fails once.
enum PageTranslationPreview {
    static var active: Bool { ProcessInfo.processInfo.arguments.contains("--ui-translate-preview") }
    static let words = ["정말로 괜찮은 거예요?": "Are you really all right?", "네, 물론이죠.": "Yes, of course.", "그날 밤, 항구에서": "That night, at the harbor"]
    private static let failure = Once(ProcessInfo.processInfo.arguments.contains("--ui-translate-fails"))

    static var translator: (any PageTranslator)? { active && !switches ? Made() : nil }
    /// `--ui-translate-switches`: one whose limit is reached, and one that stands in.
    static let switches = ProcessInfo.processInfo.arguments.contains("--ui-translate-switches")
    struct Full: PageTranslator {
        let name = "full"
        func translate(_ job: PageTranslationJob) async throws -> [String] { throw PageTranslationError.dayLimit("Gemini") }
    }
    struct Made: PageTranslator {
        let name = "preview"
        func translate(_ job: PageTranslationJob) async throws -> [String] {
            try await Task.sleep(for: .milliseconds(400))
            if failure.take() { throw PageTranslationError.noCredit("ChatGPT") }
            return job.texts.map { words[$0] ?? "?" + $0 }
        }
    }
    private final class Once: @unchecked Sendable {
        private let lock = NSLock()
        private var left: Bool
        init(_ left: Bool) { self.left = left }
        func take() -> Bool { lock.withLock { defer { left = false }; return left } }
    }

    // Boxes of the lines on a page 600 wide, as `draw` places them.
    private static let written: [(String, CGRect)] = [
        ("정말로 괜찮은", CGRect(x: 110, y: 122, width: 208, height: 38)), ("거예요?", CGRect(x: 158, y: 166, width: 112, height: 38)),
        ("네, 물론이죠.", CGRect(x: 322, y: 492, width: 190, height: 38)),
        ("그날 밤, 항구에서", CGRect(x: 62, y: 742, width: 236, height: 34))
    ]
    static func lines(on page: CGImage) -> [PageTextLine] {
        // The page is 600 wide, and so many of the same units tall.
        let tall = 600 * Double(page.height) / Double(page.width)
        return written.map { text, box in
            PageTextLine(x: Double(box.minX) / 600, y: Double(box.minY) / tall, w: Double(box.width) / 600, h: Double(box.height) / tall, text: text, confidence: 1)
        }
    }
    /// Two balloons and a dark caption box, over whatever is on the page.
    static func draw(in cg: CGContext) {
        for balloon in [CGRect(x: 60, y: 80, width: 310, height: 170), CGRect(x: 280, y: 430, width: 276, height: 160)] {
            cg.setFillColor(UIColor.white.cgColor); cg.fillEllipse(in: balloon)
            cg.setStrokeColor(UIColor.black.cgColor); cg.setLineWidth(4); cg.strokeEllipse(in: balloon)
        }
        cg.setFillColor(UIColor(white: 0.08, alpha: 1).cgColor); cg.fill(CGRect(x: 40, y: 726, width: 280, height: 66))
        cg.setStrokeColor(UIColor(white: 0.85, alpha: 1).cgColor); cg.setLineWidth(3); cg.stroke(CGRect(x: 40, y: 726, width: 280, height: 66))
        for (index, (text, box)) in written.enumerated() {
            let style = NSMutableParagraphStyle(); style.alignment = .center
            var size: CGFloat = 40
            func attributes() -> [NSAttributedString.Key: Any] {
                [.font: UIFont(name: "AppleSDGothicNeo-Bold", size: size) ?? .boldSystemFont(ofSize: size), .foregroundColor: index == 3 ? UIColor.white : .black, .paragraphStyle: style]
            }
            while size > 8, (text as NSString).size(withAttributes: attributes()).width > box.width { size -= 1 }
            let height = (text as NSString).size(withAttributes: attributes()).height
            (text as NSString).draw(in: CGRect(x: box.minX - 10, y: box.midY - height / 2, width: box.width + 20, height: height), withAttributes: attributes())
        }
    }
}
#endif
