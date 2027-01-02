import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public struct MangaRepositoryClient: Sendable {
    public let transport: any HTTPTransport
    private let releases = MangaReleaseCache()
    public init(transport: any HTTPTransport = URLSessionTransport()) { self.transport = transport }

    public func catalog(repository: MangaRepository = .keiyoushi) async throws -> MangaExtensionCatalog {
        // release-assets.json contains version/signature-independent BUILD CONTENT
        // hashes, not APK byte hashes. Resolve the exact release asset at install time.
        do { return try MangaExtensionCatalog.decode(await load(repository.indexURL, limit: 8_000_000), repository: repository) }
        catch let error as ServiceError {
            // Lists in the older format have no index.pb.
            guard !repository.isKeiyoushi, case .http(404) = error else { throw error }
        }
        do {
            async let index = load(repository.legacyIndexURL, limit: 16_000_000)
            async let information = load(repository.informationURL, limit: 100_000)
            return try await MangaExtensionCatalog.decodeLegacy(index, information: information, repository: repository)
        } catch let error as ServiceError {
            if case .http(404) = error { throw MangaExtensionError.invalidRepository }
            throw error
        }
    }

    /// The package with the SHA-256 it has to have. Releases on GitHub publish
    /// that number; anywhere else the package's own signature has to come from
    /// the list's key, and the number is the one of what was checked.
    public func verifiedPackage(_ entry: MangaExtensionDescriptor, signingKey: String?, refresh: Bool = false) async throws -> (MangaExtensionDescriptor, Data) {
        if (try? MangaReleaseLocation(entry)) != nil {
            do {
                let descriptor = try await verifiedDescriptor(entry, refresh: refresh)
                return (descriptor, try await package(descriptor))
            } catch MangaExtensionError.checksumUnavailable where entry.list != nil && signingKey != nil {
                // GitHub has no number for files from before it published them. The signature says as much.
            }
        }
        guard entry.supportsRuntime else { throw MangaExtensionError.unsupportedAPI }
        guard entry.list != nil, let signingKey else { throw MangaExtensionError.invalidRepository }
        let data = try await load(entry.apkURL, limit: Self.packageLimit)
        var descriptor = entry
        descriptor.sha256 = try await Task.detached(priority: .userInitiated) { try MangaPackageSignature.verify(data, signingKey: signingKey) }.value
        return (descriptor, data)
    }
    private static let packageLimit = 32 * 1024 * 1024

    /// Always replaces cached catalog hashes, including values saved by older app
    /// versions. Only GitHub's digest for this exact tag, filename and URL is used;
    /// another list's repository may have been renamed since the list was written.
    public func verifiedDescriptor(_ entry: MangaExtensionDescriptor, refresh: Bool = false) async throws -> MangaExtensionDescriptor {
        let location = try MangaReleaseLocation(entry)
        // Keiyoushi publishes every extension in a few shared releases, so one
        // cached release covers hundreds of packages. A cached release without
        // this file is fetched again in case assets were added to it.
        if !refresh, let cached = await releases.value(for: location.apiURL),
           let verified = Self.verified(entry, location: location, release: cached) { return verified }
        let data = try await load(location.apiURL, limit: 8_000_000)
        guard let release = try? JSONDecoder().decode(MangaRelease.self, from: data),
              !release.draft, release.tagName == location.tag else { throw MangaExtensionError.checksumUnavailable }
        await releases.save(release, for: location.apiURL)
        guard let verified = Self.verified(entry, location: location, release: release) else { throw MangaExtensionError.checksumUnavailable }
        return verified
    }

    private static func verified(_ entry: MangaExtensionDescriptor, location: MangaReleaseLocation, release: MangaRelease) -> MangaExtensionDescriptor? {
        let matches = release.assets.filter { 
            $0.name == location.filename && $0.state == "uploaded"
                && ($0.url == entry.apkURL.absoluteString || entry.list != nil && location.isSameFile($0.url))
        }
        guard matches.count == 1, let digest = matches.first?.digest, digest.hasPrefix("sha256:"),
              let checksum = checksum(String(digest.dropFirst(7))) else { return nil }
        var verified = entry
        verified.sha256 = checksum
        return verified
    }

    public func package(_ entry: MangaExtensionDescriptor) async throws -> Data {
        guard entry.supportsRuntime else { throw MangaExtensionError.unsupportedAPI }
        _ = try MangaReleaseLocation(entry)
        guard let digest = entry.sha256, Self.checksum(digest) != nil else { throw MangaExtensionError.checksumUnavailable }
        return try await load(entry.apkURL, limit: Self.packageLimit)
    }

    private func load(_ url: URL, limit: Int) async throws -> Data {
        let api = url.host == "api.github.com"
        // After GitHub says the limit is reached, wait it out instead of
        // spending more requests that would only extend the block.
        if api, let until = await releases.blockedUntil() { throw MangaRepositoryLimit(retryAt: until) }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData); request.timeoutInterval = 45
        request.setValue("AnimeCompanion/0.45.1 (manga extensions)", forHTTPHeaderField: "User-Agent")
        if api { request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept") }
        let (data, response) = try await transport.data(for: request)
        if let limited = MangaRepositoryLimit(response, api: api) {
            if api { await releases.block(until: limited.retryAt) }
            throw limited
        }
        try HTTPValidation.check(response)
        guard !data.isEmpty, data.count <= limit else { throw MangaExtensionError.oversized }
        return data
    }
    private static func checksum(_ raw: String) -> String? {
        guard raw.range(of: "^[a-fA-F0-9]{64}$", options: .regularExpression) != nil else { return nil }
        return raw.lowercased()
    }
}

private struct MangaReleaseLocation {
    let tag: String
    let filename: String
    let apiURL: URL
    /// GitHub answers for a repository's old name with its new one. The release was asked for under the
    /// name in the list, so the same tag and file under another owner or name is that very file.
    func isSameFile(_ address: String) -> Bool {
        guard let p = URLComponents(string: address), p.scheme == "https", p.host == "github.com", p.query == nil, p.fragment == nil else { return false }
        let parts = p.path.split(separator: "/").map(String.init)
        return parts.count == 6 && Array(parts[2...]) == ["releases", "download", tag, filename]
    }
    /// Keiyoushi's extensions come from Keiyoushi's releases alone.
    init(_ entry: MangaExtensionDescriptor) throws {
        guard let p = URLComponents(url: entry.apkURL, resolvingAgainstBaseURL: false),
              p.scheme == "https", p.host == "github.com", p.user == nil, p.password == nil,
              p.port == nil, p.query == nil, p.fragment == nil else { throw MangaExtensionError.invalidRepository }
        let parts = p.path.split(separator: "/").map(String.init)
        let name = "^[A-Za-z0-9_.-]+$"
        guard parts.count == 6, Array(parts[2...3]) == ["releases", "download"],
              entry.list != nil || Array(parts.prefix(2)) == ["keiyoushi", "extensions"],
              parts[0].range(of: name, options: .regularExpression) != nil, parts[1].range(of: name, options: .regularExpression) != nil,
              parts[4].range(of: entry.list == nil ? "^[A-Za-z0-9_-]+$" : name, options: .regularExpression) != nil,
              parts[5].range(of: "^[A-Za-z0-9_.-]+\\.apk$", options: .regularExpression) != nil else { throw MangaExtensionError.invalidRepository }
        tag = parts[4]; filename = parts[5]
        apiURL = URL(string: "https://api.github.com/repos/\(parts[0])/\(parts[1])/releases/tags/\(tag)")!
    }
}

private struct MangaRelease: Decodable, Sendable {
    let tagName: String
    let draft: Bool
    let assets: [Asset]
    enum CodingKeys: String, CodingKey { case tagName = "tag_name", draft, assets }
    struct Asset: Decodable, Sendable {
        let name: String
        let url: String
        let digest: String?
        let state: String
        enum CodingKeys: String, CodingKey { case name, url = "browser_download_url", digest, state }
    }
}

/// GitHub allows 60 unauthenticated API requests an hour per network, and
/// Keiyoushi spreads its whole catalog over a few releases. Keeping each
/// release for hours lets an "Update all" or a catalog check of every
/// extension spend one request per release instead of one per package. A
/// digest mismatch still refreshes the release explicitly.
private actor MangaReleaseCache {
    static let lifetime: TimeInterval = 6 * 60 * 60
    private var entries: [URL: (MangaRelease, Date)] = [:]
    private var blocked: Date?
    func value(for url: URL) -> MangaRelease? {
        guard let (value, date) = entries[url], Date().timeIntervalSince(date) < Self.lifetime else { return nil }
        return value
    }
    func save(_ value: MangaRelease, for url: URL) { entries[url] = (value, Date()) }
    func blockedUntil() -> Date? {
        guard let blocked, blocked > Date() else { return nil }
        return blocked
    }
    func block(until date: Date) { blocked = date }
}

/// GitHub refused a package or its release information because this network
/// reached its request limit. Nothing is wrong with the extension.
public struct MangaRepositoryLimit: LocalizedError, Equatable, Sendable {
    public let retryAt: Date
    public init(retryAt: Date) { self.retryAt = retryAt }

    /// 429 from any GitHub host, or 403 from its API (the unauthenticated
    /// limit answers 403 with no requests remaining). The wait comes from
    /// Retry-After or X-RateLimit-Reset, at most an hour.
    init?(_ response: HTTPURLResponse, api: Bool, now: Date = Date()) {
        guard response.statusCode == 429 || (api && response.statusCode == 403) else { return nil }
        let header = { (name: String) in response.value(forHTTPHeaderField: name).flatMap { Double($0.trimmingCharacters(in: .whitespaces)) } }
        let wait: TimeInterval
        if let seconds = header("Retry-After") { wait = seconds }
        else if let reset = header("X-RateLimit-Reset") { wait = reset - now.timeIntervalSince1970 }
        else { wait = 60 }
        retryAt = now.addingTimeInterval(min(max(wait, 5), 3600))
    }

    public var errorDescription: String? {
        let formatter = DateFormatter()
        formatter.dateStyle = .none; formatter.timeStyle = .short
        return L("GitHub's limit for extension downloads was reached on this network. Try again after \(formatter.string(from: retryAt)).")
    }
}
