// Adapted from Yorin (https://github.com/yorinapp/yorin), Apache License 2.0.
// Changed for AniNext: renamed, tells a page that couldn't be read from one without words.
// See App/PageTranslationLicenses.txt.

import CoreGraphics
import Foundation
import Vision
import AnimeCore

/// The words on a page, read on the device by Apple's Vision. Boxes are 0…1 from the top left.
enum PageTextReader {
    private static let names = ["ja": "ja-JP", "zh-Hans": "zh-Hans", "zh-Hant": "zh-Hant", "ko": "ko-KR", "en": "en-US", "fr": "fr-FR", "de": "de-DE",
                                "es": "es-ES", "it": "it-IT", "pt": "pt-BR", "ru": "ru-RU", "th": "th-TH", "vi": "vi-VT", "tr": "tr-TR", "id": "id-ID"]

    /// Strips are many times taller than wide. Vision makes big pictures smaller first, so on
    /// a whole strip every balloon is too small to read. Tall pages are read in overlapping
    /// parts about 1.5× as tall as wide.
    static func lines(on page: CGImage, language: String?) throws -> [PageTextLine] {
        let width = page.width, height = page.height
        let partHeight = max(1, Int(Double(width) * 1.5))
        guard height > partHeight * 5 / 4 else { return try read(page, language: language) }
        let step = partHeight - partHeight / 5
        var found: [PageTextLine] = []
        var top = 0
        while top < height {
            try Task.checkCancellation()
            let tall = min(partHeight, height - top)
            guard let part = page.cropping(to: CGRect(x: 0, y: top, width: width, height: tall)) else { break }
            let earlier = found
            for seen in try read(part, language: language) {
                let line = PageTextLine(x: seen.x, y: (Double(top) + seen.y * Double(tall)) / Double(height), w: seen.w,
                                        h: seen.h * Double(tall) / Double(height), text: seen.text, confidence: seen.confidence)
                // Where two parts overlap a line is read twice. The copy that isn't cut off is the larger one.
                if let copy = earlier.firstIndex(where: { shared($0, line) > 0.4 }) {
                    if line.w * line.h > found[copy].w * found[copy].h * 1.15 { found[copy] = line }
                } else { found.append(line) }
            }
            if top + tall >= height { break }
            top += step
        }
        return found
    }
    /// How much of the smaller box both cover.
    private static func shared(_ a: PageTextLine, _ b: PageTextLine) -> Double {
        let w = min(a.x + a.w, b.x + b.w) - max(a.x, b.x), h = min(a.y + a.h, b.y + b.h) - max(a.y, b.y)
        guard w > 0, h > 0 else { return 0 }
        return w * h / max(1e-9, min(a.w * a.h, b.w * b.h))
    }
    private static func read(_ picture: CGImage, language: String?) throws -> [PageTextLine] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.minimumTextHeight = 0.008
        let supported = (try? request.supportedRecognitionLanguages()) ?? []
        if let name = language.flatMap({ names[$0] }), let usable = supported.first(where: { $0 == name }) ?? supported.first(where: { $0.hasPrefix(name.prefix(2)) }) {
            request.recognitionLanguages = [usable]
        } else { request.automaticallyDetectsLanguage = true }
        do { try VNImageRequestHandler(cgImage: picture, options: [:]).perform([request]) }
        catch { throw PageTranslationError.unavailable(L("This device couldn't read the words on the page.")) }
        return (request.results ?? []).compactMap { found in
            guard let best = found.topCandidates(1).first else { return nil }
            let box = found.boundingBox
            return PageTextLine(x: Double(box.minX), y: Double(1 - box.maxY), w: Double(box.width), h: Double(box.height),
                                text: best.string, confidence: Double(best.confidence))
        }
    }
}
