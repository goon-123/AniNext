import Foundation

/// Scripts a website's page takes from other websites, mostly advertising. On
/// Android a source can answer a page's requests itself, and some answer all
/// such scripts with an empty file. WebKit can't ask while a page loads, so the
/// source is asked about each website before its page opens.
public struct OutsideScripts: Equatable, Sendable {
    /// An address of nobody's: a source that refuses it refuses whatever it doesn't know.
    public static let stranger = URL(string: "https://scripts.example.com/a.js")!
    /// Security checks. They only stay out when the source says so of that very one.
    static let checks = ["challenges.cloudflare.com", "hcaptcha.com", "www.google.com", "www.gstatic.com", "recaptcha.net"]
    public static let limit = 24

    public let site: String
    public private(set) var asked: [URL]
    public private(set) var refused: Set<String> = []
    public var refusesStrangers: Bool { refused.contains(Self.stranger.host!) }
    public var isEmpty: Bool { refused.isEmpty }

    /// The other websites whose addresses are in the page, one address for each.
    public init(page html: String, site: String) {
        self.site = site.lowercased()
        var asked = [Self.stranger], hosts = Set(asked.compactMap(\.host) + [self.site])
        let text = html as NSString
        // In a tag, or in the data a page is drawn from, where slashes may be escaped.
        let pattern = #"(?:https?:)?(?:\\?/){2}([A-Za-z0-9.-]+\.[A-Za-z]{2,})((?:\\?/[^"'\\<>\s]*)*)"#
        let found = (try? NSRegularExpression(pattern: pattern))?.matches(in: html, range: NSRange(location: 0, length: text.length)) ?? []
        for match in found where asked.count < Self.limit {
            let host = text.substring(with: match.range(at: 1)).lowercased()
            let path = text.substring(with: match.range(at: 2)).replacingOccurrences(of: "\\", with: "")
            guard !hosts.contains(host), Self.mayBeScript(path), let url = URL(string: "https://" + host + (path.isEmpty ? "/" : path)) else { continue }
            hosts.insert(host); asked.append(url)
        }
        self.asked = asked
    }
    /// Not a picture, a style or a font: those are asked for differently.
    private static func mayBeScript(_ path: String) -> Bool {
        let name = path.split(separator: "?").first?.lowercased() ?? ""
        return ![".jpg", ".jpeg", ".png", ".webp", ".avif", ".gif", ".svg", ".ico", ".css", ".woff", ".woff2", ".ttf", ".mp4", ".webm"].contains { name.hasSuffix($0) }
    }

    public mutating func refuse(_ url: URL) { if let host = url.host?.lowercased(), host != site { refused.insert(host) } }

    /// Whether a script from there stays out of the page.
    public func keepsOut(_ host: String) -> Bool {
        let host = host.lowercased()
        if host == site || host.isEmpty { return false }
        if refused.contains(host) { return true }
        return refusesStrangers && !asked.contains { $0.host?.lowercased() == host } && !Self.checks.contains { host == $0 || host.hasSuffix("." + $0) }
    }

    /// The page with the refused scripts taken out of its own tags. They stay
    /// there as text, so whatever looks for them finds them.
    public func quieted(_ html: String) -> String {
        guard !isEmpty, let tags = try? NSRegularExpression(pattern: #"<script\b[^>]*?\ssrc\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s>]+))"#, options: .caseInsensitive) else { return html }
        let text = html as NSString, result = NSMutableString(string: html)
        for match in tags.matches(in: html, range: NSRange(location: 0, length: text.length)).reversed() {
            guard let value = (1...3).map({ match.range(at: $0) }).first(where: { $0.location != NSNotFound }),
                  let host = Self.host(of: text.substring(with: value)), keepsOut(host) else { continue }
            // `<script … src="x"` becomes `<script type="text/plain" data-aninext-src="x" …`.
            let tag = text.substring(with: match.range)
            guard let source = tag.range(of: #"\ssrc\s*="#, options: [.regularExpression, .caseInsensitive]) else { continue }
            var quiet = tag.replacingCharacters(in: source, with: " data-aninext-src=")
            quiet = quiet.replacingOccurrences(of: #"\stype\s*=\s*("[^"]*"|'[^']*'|[^\s>]+)"#, with: "", options: [.regularExpression, .caseInsensitive])
            quiet = "<script type=\"text/plain\"" + quiet.dropFirst("<script".count)
            result.replaceCharacters(in: match.range, with: quiet)
        }
        return result as String
    }
    private static func host(of address: String) -> String? {
        let address = address.trimmingCharacters(in: .whitespacesAndNewlines)
        return URLComponents(string: address.hasPrefix("//") ? "https:" + address : address)?.host
    }

    /// Runs before the page's own scripts: a refused script the page adds later
    /// counts as loaded and empty, as the source's own answer would be.
    public var script: String? {
        guard !isEmpty else { return nil }
        func list(_ hosts: [String]) -> String {
            String(decoding: (try? JSONSerialization.data(withJSONObject: hosts.sorted())) ?? Data("[]".utf8), as: UTF8.self)
        }
        let known = (asked.compactMap { $0.host?.lowercased() } + Self.checks).filter { !refused.contains($0) }
        return """
        (() => {
          const refused = new Set(\(list(Array(refused)))), known = new Set(\(list(known))), strangers = \(refusesStrangers), site = '\(site)';
          const keepsOut = value => {
            try {
              const url = new URL(value, document.baseURI);
              if (!/^https?:$/.test(url.protocol) || url.hostname === site || url.hostname === location.hostname) return false;
              const parts = url.hostname.split('.');
              return refused.has(url.hostname) || (strangers && !parts.some((_, index) => known.has(parts.slice(index).join('.'))));
            } catch (error) { return false; }
          };
          const kind = HTMLScriptElement.prototype, own = Object.getOwnPropertyDescriptor(kind, 'src'), set = Element.prototype.setAttribute;
          const hush = (script, value) => {
            set.call(script, 'data-aninext-src', value);
            setTimeout(() => script.dispatchEvent(new Event('load')), 30);
          };
          Object.defineProperty(kind, 'src', {configurable: true, enumerable: true,
            get() { return this.getAttribute('data-aninext-src') || own.get.call(this); },
            set(value) { keepsOut(value) ? hush(this, String(value)) : own.set.call(this, value); }});
          Object.defineProperty(kind, 'setAttribute', {configurable: true, writable: true, value(name, value) {
            if (String(name).toLowerCase() === 'src' && keepsOut(value)) hush(this, String(value)); else set.call(this, name, value);
          }});
          document.addEventListener('DOMContentLoaded', () => {
            for (const script of document.querySelectorAll('script[data-aninext-src][type="text/plain"]')) script.dispatchEvent(new Event('load'));
          });
        })();
        """
    }
}
