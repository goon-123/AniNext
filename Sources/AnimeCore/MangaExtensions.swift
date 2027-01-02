import Foundation

public enum MangaExtensionError: LocalizedError, Equatable {
    case invalidSourceSettings
    case invalidChecksums
    case invalidRepository, invalidCatalog, oversized, checksumUnavailable, checksumMismatch, packageMismatch, unsupportedAPI, sourceUnavailable, runtimeUnavailable, runtimeFailure
    /// The website answered with a bot check (for example Cloudflare) instead of content.
    case websiteVerification
    /// The website refused the request with a block page. Unlike a bot check
    /// there is nothing on it to complete.
    case websiteBlocked
    /// The source asked for a local or private network address (a self-hosted
    /// server still on its default address); AniNext connects to public websites only.
    case privateAddress
    /// One step (a list, a series, a chapter) sent more website requests than
    /// AniNext allows, so a runaway loop cannot keep the phone busy.
    case requestLimit
    /// One step ran past AniNext's time limit for it. The step's requests
    /// were still answering, so this is AniNext's limit, not a website
    /// that stopped answering (that stays `URLError.timedOut`).
    case timeLimit
    /// The website's page opened and then nothing more happened on it.
    case websiteStalled
    /// A package that isn't signed with its list's key, or was changed after signing.
    case signatureMismatch
    /// A saved list now names another signing key than when it was added.
    case listKeyChanged
    case tooManyLists
    /// The list an extension is from was removed here.
    case listMissing
    public var errorDescription: String? {
        switch self {
        case .invalidSourceSettings: return L("These source settings could not be saved. Check the values and try again.")
        case .invalidChecksums: return L("The package verification list could not be read. Check for updates again; installed extensions are unchanged.")
        case .invalidRepository: return L("This link doesn’t lead to an extension list. Use the list’s GitHub page, or its link that ends in index.pb or index.min.json.")
        case .invalidCatalog: return L("This extension list could not be read. Try refreshing it.")
        case .oversized: return L("This extension response exceeds the device’s size limit.")
        case .checksumUnavailable: return L("GitHub has no matching SHA-256 for this release file. Try the update again later; your installed extension is unchanged.")
        case .checksumMismatch: return L("The downloaded package did not match its published checksum. Refresh the catalog and try again.")
        case .packageMismatch: return L("The package identity or version did not match this extension. The previous version is unchanged.")
        case .unsupportedAPI: return L("This extension needs a different version of the source runtime.")
        case .sourceUnavailable: return L("This source is unavailable or has been removed. Refresh the extension catalog.")
        case .runtimeUnavailable: return L("The on-device manga runtime is missing from this build. Install a build that includes it.")
        case .runtimeFailure: return L("This source could not run on this device. It may need a runtime update or the website may be unavailable.")
        case .websiteVerification: return L("This website wants a quick security check. Finish it on the website and AniNext tries again.")
        case .websiteBlocked: return L("The website blocked AniNext’s request. This is not a check you can complete, so verifying won’t help. Try again later or on another network.")
        case .requestLimit: return L("This extension sent more website requests in one step than AniNext allows (\(Self.maxRequestsPerStep)). Try again, or open a smaller part of the series.")
        case .timeLimit: return L("This extension took longer than AniNext allows for one step (\(Int(Self.stepSeconds)) seconds). Try again; slow or rate-limited websites can need several tries.")
        case .websiteStalled: return L("The website’s page opened but nothing came of it, so AniNext stopped waiting. Open the website to see what it shows, then try again.")
        case .signatureMismatch: return L("This package is not signed with the key of its extension list, so it was not installed.")
        case .listKeyChanged: return L("This extension list now uses another signing key, so AniNext kept what it had. If you still trust the list, remove it and add it again.")
        case .tooManyLists: return L("AniNext keeps up to \(MangaExtensionState.maximumLists) extension lists. Remove one to add another.")
        case .listMissing: return L("The extension list this one comes from is not added. Add the list again to install or update it.")
        case .privateAddress: return L("This source points at a local or private server address, which AniNext does not connect to. If it is your own server, set its public https address in the extension settings.")
        }
    }
}

public extension MangaExtensionError {
    /// Website requests one runtime step may send. 64 stopped sources that
    /// page through long chapter lists (0.62.27 reported it as a size limit).
    static let maxRequestsPerStep = 256
    /// Time one runtime step may take, not counting a site check the person
    /// is completing. 60 seconds ended sources that page slowly through
    /// rate-limited websites; Mihon's client gives one request up to two
    /// minutes and a step no limit at all.
    static let stepSeconds: TimeInterval = 120
    /// True when a source failed because its website wants a captcha or bot
    /// check, reported either by the HTTP host or by the extension itself.
    static func needsWebsiteVerification(_ error: Error) -> Bool {
        if (error as? MangaExtensionError) == .websiteVerification { return true }
        return (error as? MangaRuntimeIssue)?.kind == "websiteVerification"
    }
}

/// Where a list of extensions is published. Every link to the same list (its
/// GitHub page, a file in it, an install link for another app) leads to one
/// address, so a list can't be added twice. Keiyoushi's legacy index.min.json
/// holds outdated-app placeholders, so index.pb is always asked for first.
public struct MangaRepository: Codable, Hashable, Identifiable, Sendable {
    public static let keiyoushi = try! MangaRepository("https://keiyoushi.github.io")
    public static let fingerprint = "9add655a78e96c4ec7a53ef89dccb557cb5d767489fac5e785d671a5a75d4da2"
    /// The folder that holds the index, without a slash at its end.
    public let id: String
    public var isKeiyoushi: Bool { id == Self.keiyoushi.id }
    public var indexURL: URL { file("index.pb") }
    /// The older format: a plain list, with the name and key in a file of their own.
    public var legacyIndexURL: URL { file("index.min.json") }
    public var informationURL: URL { file("repo.json") }
    /// What people call the address: "owner/repository" on GitHub, otherwise the website.
    public var label: String {
        guard let url = URL(string: id), let host = url.host else { return id }
        if isKeiyoushi { return "keiyoushi.github.io" }
        let parts = url.path.split(separator: "/")
        return host == Self.rawHost && parts.count > 1 ? parts.prefix(2).joined(separator: "/") : host
    }
    /// The page a person can read about the list on.
    public var pageURL: URL? {
        if isKeiyoushi { return URL(string: "https://keiyoushi.github.io") }
        guard let url = URL(string: id), url.host == Self.rawHost else { return URL(string: id).flatMap { $0.host }.flatMap { URL(string: "https://\($0)") } }
        return URL(string: "https://github.com/" + label)
    }
    private static let rawHost = "raw.githubusercontent.com"
    private static let files = ["index.pb", "repo.json", "index.json", "index.min.json"]

    func file(_ name: String) -> URL { URL(string: id + "/" + name)! }

    public init(_ input: String) throws {
        var value = input.trimmingCharacters(in: .whitespacesAndNewlines)
        // "mihon://extension-store?url=https://…", as websites offer for other apps.
        if let scheme = value.range(of: "://"), !["http", "https"].contains(value[..<scheme.lowerBound].lowercased()),
           let link = value.range(of: "url=") {
            value = String(value[link.upperBound...])
            if !value.contains("://") { value = value.removingPercentEncoding ?? value }
            if let more = value.firstIndex(of: "&") { value = String(value[..<more]) }
        }
        guard let p = URLComponents(string: value), p.scheme?.lowercased() == "https",
              p.user == nil, p.password == nil, p.query == nil, p.fragment == nil,
              p.port == nil || p.port == 443, let host = p.host?.lowercased(), Self.isPublic(host) else { throw MangaExtensionError.invalidRepository }
        var parts = p.percentEncodedPath.split(separator: "/").map(String.init)
        guard parts.allSatisfy({ $0.range(of: "^[A-Za-z0-9_.~%-]+$", options: .regularExpression) != nil && $0 != "." && $0 != ".." }) else { throw MangaExtensionError.invalidRepository }
        if let last = parts.last, last.contains("."), ["pb", "json"].contains(last.split(separator: ".").last?.lowercased() ?? "") {
            guard Self.files.contains(last) else { throw MangaExtensionError.invalidRepository }
            parts.removeLast()
        }
        switch host {
        case "keiyoushi.github.io":
            guard parts.isEmpty || parts == ["extensions"] else { throw MangaExtensionError.invalidRepository }
            id = Self.github("keiyoushi", "extensions", "repo")
        case "github.com", "www.github.com":
            guard parts.count >= 2 else { throw MangaExtensionError.invalidRepository }
            let rest = Array(parts.dropFirst(2))
            if rest.isEmpty { id = Self.github(parts[0], parts[1], "repo") }
            else {
                guard ["tree", "raw", "blob"].contains(rest[0]) else { throw MangaExtensionError.invalidRepository }
                id = try Self.github(parts[0], parts[1], rest.dropFirst())
            }
        case Self.rawHost:
            guard parts.count >= 3 else { throw MangaExtensionError.invalidRepository }
            id = try Self.github(parts[0], parts[1], parts.dropFirst(2))
        default: id = (["https://" + host] + parts).joined(separator: "/")
        }
    }
    private static func github(_ owner: String, _ name: String, _ branch: String) -> String {
        "https://\(rawHost)/\(owner.lowercased())/\(name.lowercased())/\(branch)"
    }
    /// The branch, and a folder in it if there is one.
    private static func github(_ owner: String, _ name: String, _ rest: ArraySlice<String>) throws -> String {
        let branch = rest.starts(with: ["refs", "heads"]) ? rest.dropFirst(2) : rest
        guard !branch.isEmpty else { throw MangaExtensionError.invalidRepository }
        return github(owner, name, branch.joined(separator: "/"))
    }
    /// A name on the internet: no number addresses, no names of a home network.
    static func isPublic(_ host: String) -> Bool {
        guard host.contains("."), !host.contains(":"), !host.hasPrefix("."), !host.hasSuffix("."),
              !host.split(separator: ".").allSatisfy({ Int($0) != nil || $0.hasPrefix("0x") }) else { return false }
        return ![".local", ".lan", ".home", ".internal", ".localhost", ".home.arpa"].contains { host.hasSuffix($0) }
    }
    public init(from decoder: Decoder) throws { try self.init(decoder.singleValueContainer().decode(String.self)) }
    public func encode(to encoder: Encoder) throws { var box = encoder.singleValueContainer(); try box.encode(id) }
}

/// A list besides Keiyoushi's that the person added. Its key is the one it had
/// then: a list that later names another is not read.
public struct MangaExtensionList: Codable, Equatable, Identifiable, Sendable {
    public var id: String { repository.id }
    public let repository: MangaRepository
    public let name: String
    public let signingKey: String
    public init(repository: MangaRepository, name: String, signingKey: String) throws {
        guard !repository.isKeiyoushi, !name.isEmpty, name.count <= 80,
              signingKey.range(of: "^[a-f0-9]{64}$", options: .regularExpression) != nil else { throw MangaExtensionError.invalidCatalog }
        self.repository = repository; self.name = name; self.signingKey = signingKey
    }
    private enum CodingKeys: String, CodingKey { case repository, name, signingKey }
    public init(from decoder: Decoder) throws {
        let box = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(repository: box.decode(MangaRepository.self, forKey: .repository), name: box.decode(String.self, forKey: .name),
                      signingKey: box.decode(String.self, forKey: .signingKey))
    }
}

public struct MangaSourceDescriptor: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let name: String
    public let language: String
    public let homeURL: String
    public init(id: String, name: String, language: String, homeURL: String) {
        self.id = id; self.name = name; self.language = language; self.homeURL = homeURL
    }
}

public struct MangaExtensionDescriptor: Codable, Equatable, Identifiable, Sendable {
    public var id: String { packageName }
    public let name: String
    public let packageName: String
    public let apiVersion: String
    public let versionCode: Int64
    public let versionName: String
    public let apkURL: URL
    public let iconURL: URL?
    public let contentWarning: Int
    public let sources: [MangaSourceDescriptor]
    public var sha256: String?
    /// The list it comes from. Nil is Keiyoushi, as in everything saved before build 308.
    public var list: String? = nil
    public var supportsRuntime: Bool { ["1.4", "1.5", "1.6"].contains(apiVersion) }
    public var modernAPI: Bool { apiVersion == "1.6" }
    public var adult: Bool { contentWarning == 2 || contentWarning == 3 }
    public var languages: [String] { Array(Set(sources.map(\.language))).sorted() }
    /// Languages a person can choose between when installing, multilingual excluded.
    public var selectableLanguages: [String] { InstalledMangaExtension.selectableLanguages(sources.map(\.language)) }
    /// "es", "es-419", "es-ES" and "es_MX" are all Spanish.
    public static func baseLanguage(_ code: String) -> String {
        let lower = code.lowercased()
        return String(lower.split(whereSeparator: { $0 == "-" || $0 == "_" }).first ?? Substring(lower))
    }
    public func matches(query: String, language: String, includeAdult: Bool) -> Bool {
        guard includeAdult || !adult else { return false }
        guard language.isEmpty || sources.contains(where: { $0.language == "all" || Self.baseLanguage($0.language) == Self.baseLanguage(language) }) else { return false }
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty || name.localizedCaseInsensitiveContains(text) || sources.contains { $0.name.localizedCaseInsensitiveContains(text) }
    }
}

public struct MangaRuntimeSource: Codable, Equatable, Identifiable, Sendable {
    public let index: Int
    public let id: String
    public let name: String
    public let language: String
    public let homeURL: String
    public let supportsLatest: Bool
    public init(index: Int, id: String, name: String, language: String, homeURL: String, supportsLatest: Bool) {
        self.index = index; self.id = id; self.name = name; self.language = language
        self.homeURL = homeURL; self.supportsLatest = supportsLatest
    }
}

public struct MangaExtensionInspection: Codable, Sendable {
    public let packageName: String
    public let versionName: String?
    public let sources: [MangaRuntimeSource]
    public func validate(against entry: MangaExtensionDescriptor) throws {
        guard packageName == entry.packageName, versionName == entry.versionName,
              !sources.isEmpty, sources.count <= 512,
              Set(sources.map(\.index)).count == sources.count,
              sources.allSatisfy({ $0.index >= 0 && !$0.name.isEmpty && !$0.language.isEmpty }) else { throw MangaExtensionError.packageMismatch }
    }
}

public struct InstalledMangaExtension: Codable, Identifiable, Sendable {
    public var id: String { descriptor.id }
    public let descriptor: MangaExtensionDescriptor
    public let sources: [MangaRuntimeSource]
    public let installedAt: Date
    public var enabled: Bool
    /// Languages the person chose to keep. `nil` keeps every language, which is
    /// also how installations saved before language selection decode.
    public var languages: Set<String>?
    /// Content-addressed filename: no repository-controlled path reaches the filesystem.
    public var filename: String { (descriptor.sha256 ?? "missing") + ".apk" }
    /// Every language this package offers, multilingual ("all") excluded.
    public var availableLanguages: [String] { Self.selectableLanguages(sources.map(\.language)) }
    /// Sources shown for browsing and searching. Multilingual sources are always kept.
    public var activeSources: [MangaRuntimeSource] {
        guard let languages else { return sources }
        return sources.filter { $0.language == "all" || languages.contains($0.language) }
    }
    public init(descriptor: MangaExtensionDescriptor, inspection: MangaExtensionInspection, installedAt: Date = Date(), enabled: Bool = true,
                languages: Set<String>? = nil) throws {
        try inspection.validate(against: descriptor)
        guard let digest = descriptor.sha256, digest.range(of: "^[a-f0-9]{64}$", options: .regularExpression) != nil else { throw MangaExtensionError.checksumUnavailable }
        self.descriptor = descriptor; sources = inspection.sources; self.installedAt = installedAt; self.enabled = enabled
        self.languages = Self.normalized(languages, available: Self.selectableLanguages(inspection.sources.map(\.language)))
    }
    public static func selectableLanguages(_ values: [String]) -> [String] {
        Array(Set(values)).filter { $0 != "all" && !$0.isEmpty }.sorted()
    }
    /// A selection covering every language is stored as `nil`, so languages a
    /// later update adds stay visible. An empty selection is never stored.
    public static func normalized(_ selection: Set<String>?, available: [String]) -> Set<String>? {
        guard let selection, available.count > 1 else { return nil }
        let kept = selection.intersection(available)
        if kept.isEmpty || kept.count == available.count { return nil }
        return kept
    }
}

/// Reader-facing data stays separate from AniList's anime-only models.
public struct SourceManga: Codable, Equatable, Identifiable, Sendable {
    public var id: String { url }
    public let url: String
    public let title: String
    public let author: String
    public let artist: String
    public let description: String
    public let genre: String
    public let status: Int
    public let thumbnailURL: String
    /// Opaque extension data needed to refresh a title in a fresh runtime.
    public let memo: String?
    public init(url: String, title: String, author: String = "", artist: String = "", description: String = "",
                genre: String = "", status: Int = 0, thumbnailURL: String = "", memo: String? = nil) {
        self.url = url; self.title = title; self.author = author; self.artist = artist
        self.description = description; self.genre = genre; self.status = status; self.thumbnailURL = thumbnailURL
        self.memo = memo
    }
    public func merging(_ details: SourceManga) -> SourceManga {
        SourceManga(url: url, title: details.title.isEmpty ? title : details.title,
                    author: details.author.isEmpty ? author : details.author,
                    artist: details.artist.isEmpty ? artist : details.artist,
                    description: details.description.isEmpty ? description : details.description,
                    genre: details.genre.isEmpty ? genre : details.genre,
                    status: details.status == 0 ? status : details.status,
                    thumbnailURL: details.thumbnailURL.isEmpty ? thumbnailURL : details.thumbnailURL,
                    memo: details.memo ?? memo)
    }
}
public struct SourceMangaPage: Codable, Sendable {
    public let mangas: [SourceManga]; public let hasNext: Bool
    public init(mangas: [SourceManga], hasNext: Bool) { self.mangas = mangas; self.hasNext = hasNext }
}
public struct SourceMangaChapter: Codable, Hashable, Identifiable, Sendable {
    public var id: String { url }
    public let url: String
    public let name: String
    public let uploadedAt: Int64
    public let scanlator: String
    public let chapterNumber: Double?
    /// Opaque JSON provided by the extension; retains duplicate-chapter IDs.
    public let memo: String?
    public init(url: String, name: String, uploadedAt: Int64 = 0, scanlator: String = "", chapterNumber: Double? = nil, memo: String? = nil) {
        self.url = url; self.name = name; self.uploadedAt = uploadedAt; self.scanlator = scanlator; self.chapterNumber = chapterNumber
        self.memo = memo
    }
}
public struct SourceMangaImage: Codable, Hashable, Sendable {
    public let index: Int
    public let url: String
    public let imageURL: String
    public init(index: Int, url: String = "", imageURL: String) { self.index = index; self.url = url; self.imageURL = imageURL }
}
