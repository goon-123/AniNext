import Foundation

/// A story's own text and pictures in the order the publisher wrote them, so a
/// page of the app can show it without a web view.
public struct NewsStoryBody: Equatable, Sendable {
    public struct Run: Equatable, Sendable {
        public var text: String
        public var bold = false, italic = false, struck = false
        public var link: URL?
        public init(_ text: String, bold: Bool = false, italic: Bool = false, struck: Bool = false, link: URL? = nil) {
            self.text = text; self.bold = bold; self.italic = italic; self.struck = struck; self.link = link
        }
    }
    public struct Picture: Equatable, Hashable, Sendable {
        /// The size the page shows, and the largest one it links to.
        public let url: URL, full: URL
        /// Width over height, when the page says it.
        public let ratio: Double?
        public init(url: URL, full: URL, ratio: Double?) { self.url = url; self.full = full; self.ratio = ratio }
    }
    public enum Block: Equatable, Sendable {
        case heading([Run]), paragraph([Run]), item([Run]), quote([Run])
        /// Pictures with nothing between them.
        case pictures([Picture])
        case video(URL)
    }
    public let blocks: [Block]
    public init(blocks: [Block]) { self.blocks = blocks }
    public var pictures: [Picture] {
        var seen = Set<URL>()
        return blocks.flatMap { block -> [Picture] in if case .pictures(let all) = block { return all } else { return [] } }.filter { seen.insert($0.url).inserted }
    }

    public init(html: String, base: URL) {
        var reader = NewsBodyReader(base: base)
        reader.read(html)
        blocks = reader.blocks
    }
}

/// Goes through a post's HTML once, from tag to tag.
private struct NewsBodyReader {
    private enum Kind { case heading, paragraph, item }
    let base: URL
    private(set) var blocks: [NewsStoryBody.Block] = []
    private var runs: [NewsStoryBody.Run] = []
    private var kind = Kind.paragraph
    private var bold = 0, italic = 0, struck = 0, quoted = 0
    private var link: URL?
    private static let attribute = try! NSRegularExpression(pattern: #"([a-zA-Z_:][a-zA-Z0-9_:.-]*)\s*=\s*(?:"([^"]*)"|'([^']*)')"#)
    /// What is between these tags is never text to read.
    private static let silent: Set<String> = ["script", "style", "iframe", "noscript", "svg", "template", "form", "button", "select"]
    private static let pictureTypes: Set<String> = ["png", "jpg", "jpeg", "webp", "gif", "avif"]

    init(base: URL) { self.base = base }

    mutating func read(_ html: String) {
        var rest = html[...]
        while let open = rest.firstIndex(of: "<") {
            add(String(rest[..<open]))
            let after = rest[open...]
            if after.hasPrefix("<!--") {
                guard let end = after.range(of: "-->") else { rest = rest[rest.endIndex...]; break }
                rest = rest[end.upperBound...]; continue
            }
            guard let close = after.firstIndex(of: ">") else { rest = rest[rest.endIndex...]; break }
            let tag = String(after[after.index(after: open)..<close])
            rest = rest[html.index(after: close)...]
            let closing = tag.hasPrefix("/")
            let name = tag.drop { $0 == "/" }.prefix { $0.isLetter || $0.isNumber }.lowercased()
            handle(name, closing: closing, tag: tag)
            if !closing, !tag.hasSuffix("/"), Self.silent.contains(name) {
                guard let end = rest.range(of: "</" + name, options: .caseInsensitive) else { rest = rest[rest.endIndex...]; break }
                rest = rest[end.lowerBound...]
            }
        }
        add(String(rest)); flush()
    }

    private mutating func handle(_ name: String, closing: Bool, tag: String) {
        let step = closing ? -1 : 1
        switch name {
        case "b", "strong": bold = max(0, bold + step)
        case "i", "em", "cite": italic = max(0, italic + step)
        case "s", "del", "strike": struck = max(0, struck + step)
        case "a": link = closing ? nil : attributes(tag)["href"].flatMap(address)
        case "h1", "h2", "h3", "h4", "h5", "h6": flush(); kind = closing ? .paragraph : .heading
        case "li": flush(); kind = closing ? .paragraph : .item
        case "blockquote": flush(); quoted = max(0, quoted + step)
        case "p", "div", "ul", "ol", "figure", "figcaption", "table", "tr", "hr", "section": flush()
        case "br": append("\n")
        case "img" where !closing: picture(attributes(tag))
        case "iframe", "video", "source":
            if !closing, let url = attributes(tag)["src"].flatMap(address) { video(url) }
        default: break
        }
    }
    private func attributes(_ tag: String) -> [String: String] {
        let whole = tag as NSString
        var result: [String: String] = [:]
        for match in Self.attribute.matches(in: tag, range: NSRange(location: 0, length: whole.length)) {
            let value = match.range(at: 2).location != NSNotFound ? match.range(at: 2) : match.range(at: 3)
            result[whole.substring(with: match.range(at: 1)).lowercased()] = TextSanitizer.entities(whole.substring(with: value))
        }
        return result
    }
    private func address(_ value: String) -> URL? {
        // Posts from years ago still name their own website without the s of https.
        var value = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if let host = base.host, value.hasPrefix("http://" + host + "/") { value = "https" + value.dropFirst(4) }
        guard let url = URL(string: value, relativeTo: base)?.absoluteURL,
              url.scheme == "https", url.host?.isEmpty == false, url.user == nil, url.password == nil else { return nil }
        return url
    }
    private mutating func picture(_ values: [String: String]) {
        if values["class"]?.contains("wp-smiley") == true { append(values["alt"] ?? ""); return }
        let width = values["width"].flatMap(Double.init), height = values["height"].flatMap(Double.init)
        // A dot that only counts visits.
        if let width, let height, width <= 2 || height <= 2 { return }
        guard let url = (values["data-src"] ?? values["src"]).flatMap(address) else { return }
        flush()
        let full = link.flatMap { Self.pictureTypes.contains($0.pathExtension.lowercased()) ? $0 : nil } ?? url
        var ratio: Double?
        if let width, let height { ratio = min(4, max(0.25, width / height)) }
        let found = NewsStoryBody.Picture(url: url, full: full, ratio: ratio)
        if case .pictures(let before)? = blocks.last { blocks[blocks.count - 1] = .pictures(before + [found]) } else { blocks.append(.pictures([found])) }
    }
    private mutating func video(_ url: URL) { flush(); if blocks.last != .video(url) { blocks.append(.video(url)) } }

    private mutating func add(_ raw: String) {
        guard !raw.isEmpty else { return }
        append(TextSanitizer.entities(raw).replacingOccurrences(of: #"[\s\x{00a0}]+"#, with: " ", options: .regularExpression))
    }
    private mutating func append(_ text: String) {
        guard !text.isEmpty else { return }
        var run = NewsStoryBody.Run(text, bold: bold > 0, italic: italic > 0, struck: struck > 0, link: link)
        // One space between words, none at the start of a line.
        if runs.isEmpty || runs.last?.text.last?.isWhitespace == true { run.text = String(run.text.drop { $0 == " " }) }
        guard !run.text.isEmpty, !(runs.isEmpty && run.text == "\n") else { return }
        if var last = runs.last, last.bold == run.bold, last.italic == run.italic, last.struck == run.struck, last.link == run.link {
            last.text += run.text; runs[runs.count - 1] = last
        } else { runs.append(run) }
    }
    private mutating func flush() {
        while let last = runs.last {
            let kept = last.text.replacingOccurrences(of: #"\s+$"#, with: "", options: .regularExpression)
            if kept.isEmpty { runs.removeLast() } else { runs[runs.count - 1].text = kept; break }
        }
        guard !runs.isEmpty else { return }
        switch kind {
        case .heading: blocks.append(.heading(runs))
        case .item: blocks.append(.item(runs))
        case .paragraph: blocks.append(quoted > 0 ? .quote(runs) : .paragraph(runs))
        }
        runs = []
    }
}
