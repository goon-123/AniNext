import Foundation

/// A list of Cloudstream extensions (`repo.json`), which names the files with the extensions in them.
public struct CloudstreamRepository: Decodable, Equatable, Sendable {
    public let name: String
    public let pluginLists: [URL]
    /// Cloudstream's own list, with websites that are free to watch. The engine is tried with it.
    public static let official = URL(string: "https://raw.githubusercontent.com/recloudstream/extensions/master/repo.json")!

    private enum Key: String, CodingKey { case name, pluginLists }
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: Key.self)
        name = (try? values.decode(String.self, forKey: .name)) ?? ""
        pluginLists = try values.decode([String].self, forKey: .pluginLists).compactMap(CloudstreamPlugin.safe)
    }
}

/// One extension of a list.
public struct CloudstreamPlugin: Decodable, Identifiable, Equatable, Sendable {
    public let name: String
    public let internalName: String
    public let url: URL
    public let version: Int
    public let detail: String
    public let language: String?
    public let kinds: [String]
    /// What the file must add up to, as 64 lowercase hex digits. Lists made before 2025 have none.
    public let sha256: String?
    /// 0 is switched off, 1 works, 2 is slow, 3 is in beta.
    public let status: Int
    public var id: String { internalName }

    private enum Key: String, CodingKey { case name, internalName, url, version, description, language, tvTypes, fileHash, status }
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: Key.self)
        internalName = try values.decode(String.self, forKey: .internalName)
        guard let address = Self.safe(try values.decode(String.self, forKey: .url)) else {
            throw DecodingError.dataCorruptedError(forKey: .url, in: values, debugDescription: "Not an https address")
        }
        url = address
        name = (try? values.decode(String.self, forKey: .name)) ?? internalName
        version = (try? values.decode(Int.self, forKey: .version)) ?? 0
        detail = (try? values.decode(String.self, forKey: .description)) ?? ""
        language = try? values.decode(String.self, forKey: .language)
        kinds = (try? values.decode([String].self, forKey: .tvTypes)) ?? []
        status = (try? values.decode(Int.self, forKey: .status)) ?? 1
        sha256 = (try? values.decode(String.self, forKey: .fileHash)).flatMap(Self.digest)
    }

    /// What the extension's file is called on this device: nothing of the list can lead out of the folder.
    public var fileName: String {
        let plain = internalName.unicodeScalars.map { CharacterSet.alphanumerics.contains($0) && $0.isASCII ? String($0) : "_" }.joined()
        return (plain.isEmpty ? "extension" : String(plain.prefix(80))) + ".cs3"
    }

    /// The extensions of a list that can be read; one that can't doesn't hide the others.
    public static func list(_ data: Data) throws -> [CloudstreamPlugin] {
        try JSONDecoder().decode([Readable<CloudstreamPlugin>].self, from: data).compactMap(\.value).filter { $0.status != 0 }
    }
    static func digest(_ text: String) -> String? {
        let hex = (text.lowercased().hasPrefix("sha256-") ? String(text.dropFirst(7)) : text).lowercased()
        return hex.count == 64 && hex.allSatisfy { $0.isASCII && $0.isHexDigit } ? hex : nil
    }
    static func safe(_ text: String) -> URL? {
        guard let url = URL(string: text.trimmingCharacters(in: .whitespacesAndNewlines)), url.scheme?.lowercased() == "https",
              url.host?.isEmpty == false, url.user == nil, url.password == nil else { return nil }
        return url
    }
}

/// What a loaded extension offers: a website with rows, search and titles.
public struct CloudstreamProvider: Decodable, Hashable, Identifiable, Sendable {
    public let name: String
    public let language: String?
    public let hasMainPage: Bool
    public let sections: [String]
    public var id: String { name }
    private enum Key: String, CodingKey { case name, lang, hasMainPage, sections }
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: Key.self)
        name = try values.decode(String.self, forKey: .name)
        language = try? values.decode(String.self, forKey: .lang)
        hasMainPage = (try? values.decode(Bool.self, forKey: .hasMainPage)) ?? false
        sections = (try? values.decode([String].self, forKey: .sections)) ?? []
    }
}

public struct CloudstreamLoaded: Decodable, Sendable {
    public let providers: [CloudstreamProvider]
    /// How long it took, in milliseconds.
    public let ms: Int?
    private enum Key: String, CodingKey { case providers, ms }
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: Key.self)
        providers = ((try? values.decode([Readable<CloudstreamProvider>].self, forKey: .providers)) ?? []).compactMap(\.value)
        ms = try? values.decode(Int.self, forKey: .ms)
    }
}

/// A title in a row or among search results.
public struct CloudstreamItem: Decodable, Hashable, Identifiable, Sendable {
    public let name: String
    public let url: String
    public let kind: String?
    public let poster: URL?
    public let year: Int?
    public var id: String { url }
    private enum Key: String, CodingKey { case name, url, type, posterUrl, year }
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: Key.self)
        name = try values.decode(String.self, forKey: .name)
        url = try values.decode(String.self, forKey: .url)
        kind = try? values.decode(String.self, forKey: .type)
        poster = (try? values.decode(String.self, forKey: .posterUrl)).flatMap { URL(string: $0) }
        year = try? values.decode(Int.self, forKey: .year)
    }
}

public struct CloudstreamSection: Decodable, Sendable {
    public let name: String
    public let items: [CloudstreamItem]
    /// What went wrong, when only this row did.
    public let error: String?
    private enum Key: String, CodingKey { case name, items, error }
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: Key.self)
        name = (try? values.decode(String.self, forKey: .name)) ?? ""
        items = CloudstreamPage.unique((try? values.decode([Readable<CloudstreamItem>].self, forKey: .items)) ?? [])
        error = try? values.decode(String.self, forKey: .error)
    }
}
public struct CloudstreamHome: Decodable, Sendable { public let sections: [CloudstreamSection] }

public struct CloudstreamPage: Decodable, Sendable {
    public let items: [CloudstreamItem]
    public let hasNext: Bool
    private enum Key: String, CodingKey { case items, hasNext }
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: Key.self)
        items = Self.unique((try? values.decode([Readable<CloudstreamItem>].self, forKey: .items)) ?? [])
        hasNext = (try? values.decode(Bool.self, forKey: .hasNext)) ?? false
    }
    /// Websites name a title twice now and then.
    static func unique(_ items: [Readable<CloudstreamItem>]) -> [CloudstreamItem] {
        var seen = Set<String>()
        return items.compactMap(\.value).filter { seen.insert($0.url).inserted }
    }
}

public struct CloudstreamEpisode: Decodable, Hashable, Identifiable, Sendable {
    public let name: String?
    public let season: Int?
    public let number: Int?
    /// What the extension wants back to find the episode's links.
    public let data: String
    public var id: String { data + "|\(season ?? 0)|\(number ?? 0)" }
    private enum Key: String, CodingKey { case name, season, episode, data }
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: Key.self)
        data = try values.decode(String.self, forKey: .data)
        name = try? values.decode(String.self, forKey: .name)
        season = try? values.decode(Int.self, forKey: .season)
        number = try? values.decode(Int.self, forKey: .episode)
    }
}

/// A title's own page: a film has `filmData`, a series its episodes.
public struct CloudstreamTitle: Decodable, Sendable {
    public let name: String
    public let plot: String?
    public let poster: URL?
    public let year: Int?
    public let filmData: String?
    public let episodes: [CloudstreamEpisode]
    /// The same title elsewhere: "anilist", "mal", "kitsu", "imdb" and "tmdb".
    public let ids: [String: String]
    private enum Key: String, CodingKey { case name, plot, posterUrl, year, dataUrl, episodes, syncIds }
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: Key.self)
        name = try values.decode(String.self, forKey: .name)
        plot = try? values.decode(String.self, forKey: .plot)
        poster = (try? values.decode(String.self, forKey: .posterUrl)).flatMap { URL(string: $0) }
        year = try? values.decode(Int.self, forKey: .year)
        filmData = try? values.decode(String.self, forKey: .dataUrl)
        episodes = ((try? values.decode([Readable<CloudstreamEpisode>].self, forKey: .episodes)) ?? []).compactMap(\.value)
        ids = (try? values.decode([String: String].self, forKey: .syncIds)) ?? [:]
    }
}

/// A video an extension found.
public struct CloudstreamLink: Decodable, Hashable, Identifiable, Sendable {
    public enum Kind: String, Sendable { case video = "VIDEO", hls = "M3U8", dash = "DASH", torrent = "TORRENT", magnet = "MAGNET" }
    public let name: String
    public let url: String
    public let kind: Kind
    /// Lines of the picture; nil when the extension doesn't know.
    public let height: Int?
    /// What the video's server wants to be told, the page it is for included.
    public let headers: [String: String]
    /// Protected with a key, which AniNext doesn't play.
    public let isProtected: Bool
    public var id: String { url + "|" + name }

    private enum Key: String, CodingKey { case name, source, url, type, quality, referer, headers, drm }
    private struct Anything: Decodable { init(from decoder: Decoder) throws {} }
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: Key.self)
        url = try values.decode(String.self, forKey: .url)
        let own = (try? values.decode(String.self, forKey: .name)) ?? ""
        name = own.isEmpty ? (try? values.decode(String.self, forKey: .source)) ?? "" : own
        kind = (try? values.decode(String.self, forKey: .type)).flatMap(Kind.init) ?? .video
        // 400 is Cloudstream's word for "unknown".
        let lines = (try? values.decode(Int.self, forKey: .quality)) ?? 0
        height = lines >= 100 && lines != 400 ? lines : nil
        var sent = (try? values.decode([String: String].self, forKey: .headers)) ?? [:]
        if let page = try? values.decode(String.self, forKey: .referer), !page.isEmpty,
           !sent.keys.contains(where: { $0.caseInsensitiveCompare("Referer") == .orderedSame }) { sent["Referer"] = page }
        headers = sent
        isProtected = (try? values.decode(Anything.self, forKey: .drm)) != nil && (try? values.decodeNil(forKey: .drm)) != true
    }

    /// Whether Apple's player opens it, as far as its kind and name tell.
    public var opensInApplePlayer: Bool {
        guard !isProtected, kind == .hls || kind == .video, let address = URL(string: url), ["http", "https"].contains(address.scheme?.lowercased()) else { return false }
        return !["mkv", "webm", "avi", "flv", "wmv", "ogv", "ogg", "mpg", "mpeg", "ts"].contains(address.pathExtension.lowercased())
    }
}

public struct CloudstreamLinks: Decodable, Sendable {
    public let links: [CloudstreamLink]
    /// Nil when everything went well.
    public let error: String?
    private enum Key: String, CodingKey { case links, error }
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: Key.self)
        var seen = Set<String>()
        links = ((try? values.decode([Readable<CloudstreamLink>].self, forKey: .links)) ?? []).compactMap(\.value).filter { seen.insert($0.id).inserted }
        error = try? values.decode(String.self, forKey: .error)
    }
}

/// An answer that only says that it is done.
public struct CloudstreamAnything: Decodable, Sendable { public init(from decoder: Decoder) throws {} }

/// How the engine is, in whole megabytes of its own memory.
public struct CloudstreamEngineState: Decodable, Sendable {
    /// Its version and the Java runtime's name, with the first answer only.
    public let engine: String?
    public let vm: String?
    public let maxMemoryMb: Int?
    public let usedMemoryMb: Int?
}

/// What the engine says went wrong.
public struct CloudstreamFailure: LocalizedError, Equatable, Decodable, Sendable {
    public let type: String
    public let message: String
    public init(type: String, message: String) { self.type = type; self.message = message }
    public var errorDescription: String? { message }
}

/// The words the app and the engine exchange: JSON both ways, one answer for each request.
public enum CloudstreamExchange {
    public static func request(_ method: String, _ values: [String: Any], id: Int) throws -> String {
        let data = try JSONSerialization.data(withJSONObject: ["id": id, "method": method, "params": values] as [String: Any])
        return String(decoding: data, as: UTF8.self)
    }
    private struct Answer<Value: Decodable>: Decodable { let result: Value?; let error: CloudstreamFailure? }
    public static func answer<Value: Decodable>(_ type: Value.Type, in text: String) throws -> Value {
        let answer = try JSONDecoder().decode(Answer<Value>.self, from: Data(text.utf8))
        if let error = answer.error { throw error }
        guard let value = answer.result else { throw ServiceError.invalidResponse }
        return value
    }
    /// What the engine asks the app for. A website's check is for the person, so for now every question gets the
    /// answer that there is nothing: the extension goes on at once, without it.
    public struct Question: Equatable, Sendable { public let request: Int; public let kind: String; public let site: String? }
    public static func question(in event: String) -> Question? {
        guard let values = try? JSONSerialization.jsonObject(with: Data(event.utf8)) as? [String: Any], values["event"] as? String == "webRequest",
              let request = (values["rid"] as? NSNumber)?.intValue else { return nil }
        return Question(request: request, kind: values["op"] as? String ?? "", site: (values["url"] as? String).flatMap { URL(string: $0)?.host })
    }
}

/// An entry that is left out when it can't be read.
struct Readable<Value: Decodable>: Decodable {
    let value: Value?
    init(from decoder: Decoder) throws { value = try? Value(from: decoder) }
}
