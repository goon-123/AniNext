import Foundation

/// The story on an Anime Corner page, without what stands around it.
enum AnimeCornerStory {
    private static func first(_ pattern: String, in text: String, from start: String.Index? = nil) -> NSTextCheckingResult? {
        (try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive, .dotMatchesLineSeparators]))?
            .firstMatch(in: text, range: NSRange((start ?? text.startIndex)..., in: text))
    }
    /// The text with its pictures and videos, as the HTML a post has.
    static func text(in page: String) -> String? {
        guard let open = first(#"<div\b[^>]*\bclass\s*=\s*["'][^"']*\bentry-content\b[^"']*["'][^>]*>"#, in: page), let opening = Range(open.range, in: page),
              let steps = try? NSRegularExpression(pattern: #"<!--.*?-->|<script\b.*?</script>|<div\b|</div\s*>"#, options: [.caseInsensitive, .dotMatchesLineSeparators]) else { return nil }
        var depth = 1, end: String.Index?
        steps.enumerateMatches(in: page, range: NSRange(opening.upperBound..., in: page)) { match, _, stop in
            guard let match, let range = Range(match.range, in: page) else { return }
            let tag = page[range].lowercased()
            if tag.hasPrefix("</div") { depth -= 1 } else if tag.hasPrefix("<div") { depth += 1 }
            if depth == 0 { end = range.lowerBound; stop.pointee = true }
        }
        guard let end else { return nil }
        var text = String(page[opening.upperBound..<end])
        // Page numbers and tags are inside it too.
        if let after = first(#"<div\b[^>]*\bac-single-(?:link-pages|tags)\b"#, in: text), let range = Range(after.range, in: text) { text = String(text[..<range.lowerBound]) }
        // Its own page for YouTube's player only works on the website.
        text = text.replacingOccurrences(of: #"https://animecorner\.me/acwp-direct/youtube-iframe-handler\.html\?yt_embed=([A-Za-z0-9_-]{11})"#,
                                         with: "https://www.youtube-nocookie.com/embed/$1", options: .regularExpression)
        // The picture at the top, unless it comes again below.
        if let image = meta("og:image", in: page), image.hasPrefix("https://"), let name = URL(string: image)?.deletingPathExtension().lastPathComponent, name.count > 3 {
            let plain = name.replacingOccurrences(of: #"-\d+x\d+$"#, with: "", options: .regularExpression)
            if !text.contains(plain) { text = "<img src=\"" + NewsHTML.escaped(image) + "\">" + text }
        }
        return text
    }
    static func meta(_ name: String, in page: String) -> String? {
        let name = NSRegularExpression.escapedPattern(for: name)
        for pattern in [#"<meta\b[^>]*\b(?:property|name)="\#(name)"[^>]*\bcontent="([^"]*)""#, #"<meta\b[^>]*\bcontent="([^"]*)"[^>]*\b(?:property|name)="\#(name)""#] {
            guard let match = first(pattern, in: page), let range = Range(match.range(at: 1), in: page) else { continue }
            let value = TextSanitizer.plain(String(page[range]))
            if !value.isEmpty { return value }
        }
        return nil
    }
    static func article(in page: String, url: URL) -> NewsArticle? {
        guard var title = meta("og:title", in: page) else { return nil }
        if title.hasSuffix(" - Anime Corner") { title = String(title.dropLast(15)) }
        let image = meta("og:image", in: page).flatMap(URL.init(string:)).flatMap { $0.scheme == "https" && $0.host != nil ? $0 : nil }
        return NewsArticle(title: title, url: url, publishedAt: meta("article:published_time", in: page).flatMap(SourceDates.parse), imageURL: image,
                           source: .animeCorner, summary: meta("og:description", in: page).map { String($0.prefix(500)) })
    }
}

enum NewsHTML {
    static func escaped(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
    }
}

/// A Crunchyroll News story as its own website gets it: a list of parts, each
/// with its kind. It becomes the HTML that every other story has.
enum CrunchyrollStory {
    private typealias Part = [String: Any]
    private static func content(_ data: Data) -> Part? {
        guard let whole = try? JSONSerialization.jsonObject(with: data) as? Part else { return nil }
        return (whole["story"] as? Part)?["content"] as? Part
    }
    static func text(in data: Data) -> String? {
        guard let story = content(data), let body = story["body"] as? [Part] else { return nil }
        let text = body.map { part($0) }.joined() + node(story["footnote"])
        guard !text.isEmpty else { return nil }
        var start = ""
        if story["hide_thumbnail_image"] as? Bool != true, let file = (story["thumbnail"] as? Part)?["filename"] as? String, !text.contains(NewsHTML.escaped(file)) {
            start = picture(story["thumbnail"])
        }
        if let lead = string(story["lead"]) { start += "<p><i>" + NewsHTML.escaped(lead) + "</i></p>" }
        return start + text
    }
    static func article(in data: Data, url: URL) -> NewsArticle? {
        guard let story = content(data), let title = string(story["headline"]) else { return nil }
        let image = string((story["thumbnail"] as? Part)?["filename"]).flatMap(URL.init(string:)).flatMap { $0.scheme == "https" && $0.host != nil ? $0 : nil }
        return NewsArticle(title: title, url: url, publishedAt: string(story["created_at"]).flatMap(SourceDates.parse), imageURL: image,
                           source: .crunchyroll, summary: string(story["lead"]).map { String($0.prefix(500)) })
    }
    private static func string(_ value: Any?) -> String? {
        (value as? String).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.flatMap { $0.isEmpty ? nil : $0 }
    }
    /// A part of the page. Advertising and lists of other stories have kinds of their own, which are left out.
    private static func part(_ value: Part, depth: Int = 0) -> String {
        guard depth < 8 else { return "" }
        switch value["component"] as? String {
        case "richtext", "richtextindention":
            return (string(value["headline"]).map { "<h2>" + NewsHTML.escaped($0) + "</h2>" } ?? "") + node(value["content"], depth: depth)
        case "image": return picture(value["image"]) + node(value["caption"], depth: depth)
        case "columnswidget": return (value["items"] as? [Part] ?? []).map { part($0, depth: depth + 1) }.joined()
        case "youtubeembed":
            guard let id = string(value["youtube"]).flatMap(NewsTrailer.find)?.id else { return "" }
            return "<iframe src=\"https://www.youtube-nocookie.com/embed/\(id)\"></iframe>"
        case "twitterembed": return string(value["tweet"]) ?? ""
        default: return ""
        }
    }
    private static func picture(_ value: Any?) -> String {
        guard let asset = value as? Part, let file = string(asset["filename"]), file.hasPrefix("https://") else { return "" }
        let address = NewsHTML.escaped(file)
        // The address says how large it is: …/f/178900/1064x1502/….
        var size = ""
        if let range = file.range(of: #"/\d{2,5}x\d{2,5}/"#, options: .regularExpression) {
            let sides = file[range].split(separator: "/")[0].split(separator: "x")
            size = " width=\"\(sides[0])\" height=\"\(sides[1])\""
        }
        // The website's own smaller copy for the page, the whole one for the viewer.
        let small = file.hasPrefix("https://a.storyblok.com/") && !file.lowercased().hasSuffix(".gif") ? address + "/m/1000x0" : address
        return "<a href=\"\(address)\"><img src=\"\(small)\"\(size)></a>"
    }
    private static func node(_ value: Any?, depth: Int = 0) -> String {
        guard depth < 24, let value = value as? Part else { return "" }
        let inside = (value["content"] as? [Part] ?? []).map { node($0, depth: depth + 1) }.joined()
        switch value["type"] as? String {
        case "paragraph": return inside.isEmpty ? "" : "<p>" + inside + "</p>"
        case "heading": return inside.isEmpty ? "" : "<h2>" + inside + "</h2>"
        case "list_item": return "<li>" + inside + "</li>"
        case "blockquote": return "<blockquote>" + inside + "</blockquote>"
        case "hard_break": return "<br>"
        case "blok": return ((value["attrs"] as? Part)?["body"] as? [Part] ?? []).map { part($0, depth: depth + 1) }.joined()
        case "text":
            var text = NewsHTML.escaped(value["text"] as? String ?? "")
            for mark in value["marks"] as? [Part] ?? [] {
                switch mark["type"] as? String {
                case "bold": text = "<b>" + text + "</b>"
                case "italic": text = "<i>" + text + "</i>"
                case "strike": text = "<s>" + text + "</s>"
                case "link":
                    if let link = string((mark["attrs"] as? Part)?["href"]) { text = "<a href=\"" + NewsHTML.escaped(link) + "\">" + text + "</a>" }
                default: break
                }
            }
            return text
        default: return inside
        }
    }
}
