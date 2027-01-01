import Foundation

// Text found on a page: lines to speech balloons in reading order, and fitting a
// translation into a balloon.
//
// Adapted from Yorin (https://github.com/yorinapp/yorin), Apache License 2.0.
// Changed for AniNext: renamed, books and subtitles left out, words in the
// language already read are skipped. See App/PageTranslationLicenses.txt.

public enum PageTextTools {
    /// The contract's whitespace set (not `CharacterSet.whitespacesAndNewlines`).
    public static func isWS(_ c: Unicode.Scalar) -> Bool {
        switch c.value {
        case 0x09, 0x0A, 0x0B, 0x0C, 0x0D, 0x20, 0xA0, 0x3000, 0xFEFF: true
        default: false
        }
    }

    public static func trim(_ s: String) -> String {
        let u = Array(s.unicodeScalars)
        var a = 0
        var b = u.count
        while a < b, isWS(u[a]) {
            a += 1
        }
        while b > a, isWS(u[b - 1]) {
            b -= 1
        }
        return string(u[a ..< b])
    }

    public static func normalizeNewlines(_ s: String) -> String {
        s.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
    }

    /// Length in Unicode code points.
    public static func length(_ s: String) -> Int {
        s.unicodeScalars.count
    }

    static func string(_ scalars: some Sequence<Unicode.Scalar>) -> String {
        var v = String.UnicodeScalarView()
        v.append(contentsOf: scalars)
        return String(v)
    }

    /// `\n` lines split without the platform's newline handling (`\r\n` is not one separator here).
    static func lines(_ s: String) -> [String] {
        s.unicodeScalars.split(separator: "\n", omittingEmptySubsequences: false).map { string($0) }
    }
}

public struct PageTextLine: Codable, Equatable, Sendable {
    /// Normalised 0…1, origin top left.
    public var x, y, w, h: Double
    public var text: String
    public var confidence: Double

    public init(x: Double, y: Double, w: Double, h: Double, text: String, confidence: Double) {
        self.x = x
        self.y = y
        self.w = w
        self.h = h
        self.text = text
        self.confidence = confidence
    }
}

public struct PageTextPage: Equatable, Sendable {
    public var width, height: Double
    public var lines: [PageTextLine]

    public init(width: Double, height: Double, lines: [PageTextLine]) {
        self.width = width
        self.height = height
        self.lines = lines
    }
}

public enum PageReadingOrder: String, Sendable {
    /// Right to left.
    case manga
    /// Left to right.
    case comic
    /// Top to bottom.
    case webtoon
}

public struct PageTextBlock: Equatable, Sendable {
    /// 1… in reading order.
    public var id: Int
    public var x, y, w, h: Double
    /// Indices into `PageTextPage.lines`, in reading order inside the balloon.
    public var lines: [Int]
    public var text: String
    public var vertical: Bool
}

public struct PageTextFitInput: Equatable, Sendable {
    public var width, height: Double
    public var text: String
    public var charWidthRatio, lineHeight, padding: Double
    public var minSize, maxSize: Int

    public init(
        width: Double, height: Double, text: String, charWidthRatio: Double, lineHeight: Double, padding: Double,
        minSize: Int, maxSize: Int
    ) {
        self.width = width
        self.height = height
        self.text = text
        self.charWidthRatio = charWidthRatio
        self.lineHeight = lineHeight
        self.padding = padding
        self.minSize = minSize
        self.maxSize = maxSize
    }
}

public struct PageTextFitResult: Equatable, Sendable {
    public var fontSize: Int
    public var lines: [String]
    public var overflow: Bool
    public var rtl: Bool
}

/// Manga and comic pages: OCR lines to balloons in reading order, and lettering fit.
public enum PageTextLayout {
    public static let defaultMinConfidence = 0.5
    public static let defaultGapFactor = 1.0

    public static func isCJK(_ c: Unicode.Scalar) -> Bool {
        switch c.value {
        case 0x3000 ... 0x30FF, 0x3400 ... 0x4DBF, 0x4E00 ... 0x9FFF, 0xFF00 ... 0xFFEF: true
        default: false
        }
    }

    public static func isRTL(_ c: Unicode.Scalar) -> Bool {
        switch c.value {
        case 0x0590 ... 0x08FF, 0xFB1D ... 0xFDFF, 0xFE70 ... 0xFEFE: true
        default: false
        }
    }

    public static func balloons(
        _ page: PageTextPage, mode: PageReadingOrder, minConfidence: Double = defaultMinConfidence,
        gapFactor: Double = defaultGapFactor
    ) -> [PageTextBlock] {
        let pw = page.width
        let ph = page.height
        let lines = page.lines.enumerated()
            .filter { $0.element.confidence >= minConfidence && !PageTextTools.trim($0.element.text).isEmpty }
            .map { (i: $0.offset, l: $0.element) }
        let n = lines.count
        func px(_ l: PageTextLine) -> (Double, Double, Double, Double) {
            (l.x * pw, l.y * ph, (l.x + l.w) * pw, (l.y + l.h) * ph)
        }
        func thick(_ l: PageTextLine) -> Double {
            min(l.w * pw, l.h * ph)
        }
        var par = Array(0 ..< n)
        func find(_ x: Int) -> Int {
            var x = x
            while par[x] != x {
                par[x] = par[par[x]]
                x = par[x]
            }
            return x
        }
        for a in 0 ..< n {
            for b in (a + 1) ..< max(a + 1, n) {
                let (la, lb) = (lines[a].l, lines[b].l)
                let (pa, pb) = (px(la), px(lb))
                let dx = max(0, max(pa.0, pb.0) - min(pa.2, pb.2))
                let dy = max(0, max(pa.1, pb.1) - min(pa.3, pb.3))
                let t = gapFactor * min(thick(la), thick(lb))
                if dx <= t, dy <= t {
                    let ra = find(a)
                    let rb = find(b)
                    if ra != rb {
                        par[max(ra, rb)] = min(ra, rb)
                    }
                }
            }
        }
        var roots: [Int] = []
        var groups: [[Int]] = []
        for k in 0 ..< n {
            let r = find(k)
            if let p = roots.firstIndex(of: r) {
                groups[p].append(k)
            } else {
                roots.append(r)
                groups.append([k])
            }
        }
        let out = groups.map { idx in block(idx.map { lines[$0] }, pw: pw, ph: ph) }
        return inReadingOrder(out, mode: mode)
    }

    /// One balloon from its lines (page line index and line): reading order inside, joined text and bounds.
    static func block(_ group: [(i: Int, l: PageTextLine)], pw: Double, ph: Double) -> PageTextBlock {
        var g = group
        let tall = g.filter { $0.l.h * ph > $0.l.w * pw }.count
        let vertical = tall * 2 > g.count
        g = stableSorted(g) { a, b in
            let ca = a.l.x + a.l.w / 2
            let cb = b.l.x + b.l.w / 2
            if vertical {
                if ca != cb {
                    return ca > cb
                }
                if a.l.y != b.l.y {
                    return a.l.y < b.l.y
                }
            } else {
                if a.l.y != b.l.y {
                    return a.l.y < b.l.y
                }
                if ca != cb {
                    return ca < cb
                }
            }
            return a.i < b.i
        }
        var text = String.UnicodeScalarView()
        for x in g {
            let t = PageTextTools.trim(x.l.text).unicodeScalars
            if let prev = text.last, let next = t.first, !(isCJK(prev) && isCJK(next)) {
                text.append(" ")
            }
            text.append(contentsOf: t)
        }
        let x0 = g.map(\.l.x).min()!
        let y0 = g.map(\.l.y).min()!
        let x1 = g.map { $0.l.x + $0.l.w }.max()!
        let y1 = g.map { $0.l.y + $0.l.h }.max()!
        return PageTextBlock(
            id: 0, x: x0, y: y0, w: x1 - x0, h: y1 - y0, lines: g.map(\.i), text: String(text), vertical: vertical
        )
    }

    /// Balloons sorted top to bottom, rows right to left (manga) or left to right (comic); ids 1… in that order.
    static func inReadingOrder(_ balloons: [PageTextBlock], mode: PageReadingOrder) -> [PageTextBlock] {
        func cx(_ b: PageTextBlock) -> Double {
            b.x + b.w / 2
        }
        var out = stableSorted(balloons) { a, b in a.y != b.y ? a.y < b.y : cx(a) < cx(b) }
        if mode != .webtoon {
            var rows: [[PageTextBlock]] = []
            for b in out {
                if let first = rows.last?.first, b.y < first.y + first.h / 2 {
                    rows[rows.count - 1].append(b)
                } else {
                    rows.append([b])
                }
            }
            out = rows.flatMap { row in
                stableSorted(row) { a, b in mode == .manga ? cx(a) > cx(b) : cx(a) < cx(b) }
            }
        }
        for k in out.indices {
            out[k].id = k + 1
        }
        return out
    }

    /// Sorting that keeps equal elements in their order (Swift's `sorted` is not guaranteed stable).
    static func stableSorted<T>(_ a: [T], by less: (T, T) -> Bool) -> [T] {
        a.enumerated().sorted { x, y in
            if less(x.element, y.element) {
                return true
            }
            if less(y.element, x.element) {
                return false
            }
            return x.offset < y.offset
        }.map(\.element)
    }

    /// Greedy word wrap at `maxChars` code points; words longer than that are cut.
    public static func wrap(_ text: String, maxChars: Int) -> [String] {
        var lines: [String] = []
        for rawPara in PageTextTools.lines(text) {
            let para = PageTextTools.trim(rawPara)
            if para.isEmpty {
                continue
            }
            let scalars = Array(para.unicodeScalars)
            let words: [[Unicode.Scalar]] = scalars.contains(" ")
                ? scalars.split(separator: " ", omittingEmptySubsequences: true).map(Array.init)
                : [scalars]
            var cur: [Unicode.Scalar] = []
            for word in words {
                var w = word
                if w.count > maxChars {
                    if !cur.isEmpty {
                        lines.append(PageTextTools.string(cur))
                    }
                    while w.count > maxChars {
                        lines.append(PageTextTools.string(w[..<maxChars]))
                        w = Array(w[maxChars...])
                    }
                    cur = w
                    continue
                }
                if cur.isEmpty {
                    cur = w
                } else if cur.count + 1 + w.count <= maxChars {
                    cur.append(" ")
                    cur.append(contentsOf: w)
                } else {
                    lines.append(PageTextTools.string(cur))
                    cur = w
                }
            }
            if !cur.isEmpty {
                lines.append(PageTextTools.string(cur))
            }
        }
        return lines
    }

    public static func fitText(_ c: PageTextFitInput) -> PageTextFitResult {
        let iw = c.width * (1 - 2 * c.padding)
        let ih = c.height * (1 - 2 * c.padding)
        let rtl = c.text.unicodeScalars.contains(where: isRTL)
        func maxChars(_ size: Int) -> Double {
            (iw / (Double(size) * c.charWidthRatio) + 1e-9).rounded(.down)
        }
        var size = c.maxSize
        while size >= c.minSize {
            let m = maxChars(size)
            if m >= 1 {
                let lines = wrap(c.text, maxChars: Int(m))
                if Double(lines.count) * Double(size) * c.lineHeight <= ih + 1e-9 {
                    return PageTextFitResult(fontSize: size, lines: lines, overflow: false, rtl: rtl)
                }
            }
            size -= 1
        }
        let m = Int(max(1, maxChars(c.minSize)))
        return PageTextFitResult(fontSize: c.minSize, lines: wrap(c.text, maxChars: m), overflow: true, rtl: rtl)
    }
}

/// A rectangle, origin top left (page pixels or normalised, as the caller uses it).
public struct PageTextBox: Equatable, Sendable {
    public var x, y, w, h: Double

    public init(x: Double, y: Double, w: Double, h: Double) {
        self.x = x
        self.y = y
        self.w = w
        self.h = h
    }

    public var maxX: Double {
        x + w
    }

    public var maxY: Double {
        y + h
    }

    public var midX: Double {
        x + w / 2
    }

    public var midY: Double {
        y + h / 2
    }

    public var area: Double {
        max(0, w) * max(0, h)
    }

    public func overlap(_ o: PageTextBox) -> Double {
        max(0, min(maxX, o.maxX) - max(x, o.x)) * max(0, min(maxY, o.maxY) - max(y, o.y))
    }

    public func contains(x px: Double, y py: Double) -> Bool {
        px >= x && px <= maxX && py >= y && py <= maxY
    }
}

/// The size and lines `fitBlock` chose.
public struct PageBlockFit: Equatable, Sendable {
    public var size: Double
    public var lines: [String]
    /// Even the smallest size did not fit: the caller clips to the room.
    public var overflow: Bool
}

/// Lettering rules that come after `balloons`: one block per caption (OCR lines of one caption joined again) and the
/// fit of a block into its room.
public extension PageTextLayout {
    /// Lines of one caption: heights within 30%, at most this many line heights apart.
    static let blockHeightTolerance = 0.3
    static let blockGap = 1.2
    /// Centres or left edges this close (share of the wider line) are aligned.
    static let blockAlign = 0.2
    /// Free text's room: its box grown by this share of its width and height.
    static let freeTextGrowth = 0.15
    /// Caption room: the box inset by this many line heights (at least 2 px).
    static let captionInset = 0.25
    /// The smallest size, as a share of the original line height.
    static let minSizeShare = 0.45

    /// Whether line `b` (below) carries on the paragraph of line `a` (above), in page pixels: similar height (lines
    /// with no letters or digits, such as "…", skip that test), a vertical gap under 1.2 line heights, and centres,
    /// left edges or spans that line up. Two lines whose left and right edges both jump the same way (centred text
    /// moving into another lobe of a joined balloon) never do.
    static func continuesBlock(_ a: PageTextBox, _ aText: String, _ b: PageTextBox, _ bText: String) -> Bool {
        let ha = a.h, hb = b.h
        guard ha > 0, hb > 0, a.w > 0, b.w > 0 else { return false }
        if hasLetters(aText), hasLetters(bText), abs(ha - hb) > blockHeightTolerance * max(ha, hb) {
            return false
        }
        let gap = b.y - a.maxY
        guard gap <= blockGap * max(ha, hb), gap >= -0.5 * min(ha, hb) else { return false }
        let wide = max(a.w, b.w)
        let left = b.x - a.x, right = b.maxX - a.maxX
        if (left > 0.15 * wide && right > 0.15 * wide) || (left < -0.15 * wide && right < -0.15 * wide) {
            return false
        }
        let centred = abs(b.midX - a.midX) <= blockAlign * wide
        let leftAligned = abs(left) <= blockAlign * wide
        let spans = min(a.maxX, b.maxX) - max(a.x, b.x) >= 0.5 * min(a.w, b.w)
        return centred || leftAligned || spans
    }

    /// Two lines are in the same enclosing region (closed balloon or caption box): both have none, their regions
    /// overlap by more than half of the smaller, or the one without a region has its centre in the other's.
    static func sameRegion(
        _ a: PageTextBox, _ ra: PageTextBox?, _ b: PageTextBox, _ rb: PageTextBox?
    ) -> Bool {
        switch (ra, rb) {
        case (nil, nil): true
        case let (p?, q?): p.overlap(q) > 0.5 * min(p.area, q.area)
        case let (p?, nil): p.contains(x: b.midX, y: b.midY)
        case let (nil, q?): q.contains(x: a.midX, y: a.midY)
        }
    }

    /// Joins blocks that are one caption split by the OCR: the lowest line of the upper block and the
    /// highest line of the lower one pass `continuesBlock` and `sameRegion`. `regions` are per page line index,
    /// normalised like the lines. Vertical (CJK column) blocks are left alone. Unchanged input keeps its ids.
    static func mergeBlocks(
        _ balloons: [PageTextBlock], page: PageTextPage, regions: [Int: PageTextBox],
        mode: PageReadingOrder
    ) -> [PageTextBlock] {
        let pw = page.width, ph = page.height
        func px(_ i: Int) -> PageTextBox {
            let l = page.lines[i]
            return PageTextBox(x: l.x * pw, y: l.y * ph, w: l.w * pw, h: l.h * ph)
        }
        func region(_ i: Int) -> PageTextBox? {
            regions[i].map { PageTextBox(x: $0.x * pw, y: $0.y * ph, w: $0.w * pw, h: $0.h * ph) }
        }
        var blocks = balloons
        var merged = false
        var changed = true
        while changed {
            changed = false
            search: for i in blocks.indices {
                for j in blocks.indices where i != j && !blocks[i].vertical && !blocks[j].vertical {
                    let upper = blocks[i], lower = blocks[j]
                    guard upper.y < lower.y || (upper.y == lower.y && i < j) else { continue }
                    let valid = { (k: Int) in page.lines.indices.contains(k) }
                    guard let a = upper.lines.filter(valid).max(by: { px($0).maxY < px($1).maxY }),
                          let b = lower.lines.filter(valid).min(by: { px($0).y < px($1).y }),
                          continuesBlock(px(a), page.lines[a].text, px(b), page.lines[b].text),
                          sameRegion(px(a), region(a), px(b), region(b)) else { continue }
                    let all = (upper.lines + lower.lines).filter(valid).map { (i: $0, l: page.lines[$0]) }
                    blocks[i] = block(all, pw: pw, ph: ph)
                    blocks.remove(at: j)
                    merged = true
                    changed = true
                    break search
                }
            }
        }
        return merged ? inReadingOrder(blocks, mode: mode) : balloons
    }

    /// Where a block on a box, tone or art is lettered: the caption box inset by a quarter line height,
    /// never smaller than the text itself inside it; with no box, the text's own box grown by 15%.
    static func letteringRoom(text: PageTextBox, caption: PageTextBox?, lineHeight: Double) -> PageTextBox {
        guard let c = caption else {
            let gw = text.w * freeTextGrowth, gh = text.h * freeTextGrowth
            return PageTextBox(x: text.x - gw / 2, y: text.y - gh / 2, w: text.w + gw, h: text.h + gh)
        }
        let d = max(2, captionInset * lineHeight)
        let inset = PageTextBox(x: c.x + d, y: c.y + d, w: max(0, c.w - 2 * d), h: max(0, c.h - 2 * d))
        let x0 = max(c.x, min(inset.x, text.x)), y0 = max(c.y, min(inset.y, text.y))
        let x1 = min(c.maxX, max(inset.maxX, text.maxX)), y1 = min(c.maxY, max(inset.maxY, text.maxY))
        return PageTextBox(x: x0, y: y0, w: max(0, x1 - x0), h: max(0, y1 - y0))
    }

    /// One size for the whole block: start at the original line height (or the reader's fixed size),
    /// wrap by the real width (`measure(line, size)`), and shrink 3% at a time, re-wrapping, until the lines fit
    /// `width` × `height` at `spacing` × size each. Never below 0.45 × the original line height: then `overflow`.
    static func fitBlock(
        _ text: String, width: Double, height: Double, lineHeight original: Double, fixedSize: Double? = nil,
        spacing: Double = 1.12, measure: (String, Double) -> Double
    ) -> PageBlockFit {
        let target = max(1, fixedSize ?? original)
        let smallest = min(target, max(1, minSizeShare * original))
        var size = target
        while true {
            if let lines = wrapMeasured(text, width: width, size: size, measure: measure),
               Double(lines.count) * size * spacing <= height + 1e-9 {
                return PageBlockFit(size: size, lines: lines, overflow: false)
            }
            if size <= smallest {
                break
            }
            size = max(smallest, size - max(0.5, size * 0.03))
        }
        let lines = wrapMeasured(text, width: width, size: smallest, measure: measure, cut: true) ?? [text]
        return PageBlockFit(size: smallest, lines: lines, overflow: true)
    }

    /// Greedy wrap by measured width; `nil` when a word is wider than the line (unless `cut`, then it stands alone).
    /// Text without spaces in CJK breaks between any two characters.
    static func wrapMeasured(
        _ text: String, width: Double, size: Double, measure: (String, Double) -> Double, cut: Bool = false
    ) -> [String]? {
        var out: [String] = []
        for raw in PageTextTools.lines(text) {
            let para = PageTextTools.trim(raw)
            if para.isEmpty {
                continue
            }
            let cjk = !para.contains(" ") && para.unicodeScalars.contains(where: isCJK)
            let words = cjk ? para.map(String.init) : para.split(separator: " ").map(String.init)
            let joiner = cjk ? "" : " "
            var current = ""
            for word in words {
                let candidate = current.isEmpty ? word : current + joiner + word
                if measure(candidate, size) <= width + 1e-9 {
                    current = candidate
                    continue
                }
                if !current.isEmpty {
                    out.append(current)
                }
                if measure(word, size) > width + 1e-9, !cut {
                    return nil
                }
                current = word
            }
            if !current.isEmpty {
                out.append(current)
            }
        }
        return out
    }

    private static func hasLetters(_ s: String) -> Bool {
        s.unicodeScalars.contains { $0.properties.isAlphabetic || $0.properties.numericType != nil }
    }
}
