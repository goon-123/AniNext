import Foundation

/// AniNext's own places on the web.
public enum AppLinks {
    public static let discord = URL(string: "https://discord.gg/v3ST7Q6A5R")!
    public static let releases = URL(string: "https://github.com/goon-123/AnimeCompanion/releases")!
    /// GitHub forwards this after the repository gets another name.
    public static let latestRelease = URL(string: "https://api.github.com/repos/goon-123/AnimeCompanion/releases/latest")!
    static let owner = "/goon-123/"
}

/// A version of AniNext in the repository's downloads.
public struct AppRelease: Codable, Equatable, Sendable {
    public let version: String
    /// What's new, on GitHub.
    public let page: URL
    /// The file to install. Nil sends people to the page.
    public let file: URL?

    private struct Answer: Decodable {
        struct Asset: Decodable { let name: String; let browser_download_url: URL }
        let tag_name: String
        let html_url: URL
        let draft: Bool?
        let prerelease: Bool?
        let assets: [Asset]?
    }
    /// Nil when GitHub's answer isn't a finished release of this app.
    public init?(answer data: Data) {
        guard let answer = try? JSONDecoder().decode(Answer.self, from: data), answer.draft != true, answer.prerelease != true, Self.ours(answer.html_url) else { return nil }
        let version = answer.tag_name.hasPrefix("v") ? String(answer.tag_name.dropFirst()) : answer.tag_name
        guard Self.numbers(version) != nil else { return nil }
        self.version = version; page = answer.html_url
        file = answer.assets?.first { $0.name.lowercased().hasSuffix(".ipa") && Self.ours($0.browser_download_url) }?.browser_download_url
    }
    private static func ours(_ url: URL) -> Bool { url.scheme == "https" && url.host == "github.com" && url.path.hasPrefix(AppLinks.owner) }
    private static func numbers(_ version: String) -> [Int]? {
        let parts = version.split(separator: ".", omittingEmptySubsequences: false).map { Int($0) }
        return parts.isEmpty || parts.contains { $0 == nil || $0! < 0 } ? nil : parts.compactMap { $0 }
    }
    public func isNewer(than installed: String) -> Bool {
        guard let new = Self.numbers(version), let old = Self.numbers(installed) else { return false }
        for index in 0..<max(new.count, old.count) {
            let left = index < new.count ? new[index] : 0, right = index < old.count ? old[index] : 0
            if left != right { return left > right }
        }
        return false
    }
}

/// What this device knows about newer versions, and the one the person ignored.
public struct AppUpdateState: Codable, Equatable, Sendable {
    public static let storageKey = "app.update.v1", checksKey = "app.update.checks.v1"
    /// Often enough to hear of a version the same day.
    public static let interval: TimeInterval = 12 * 3_600
    public var checked: Date?
    public var release: AppRelease?
    public var ignored: String?
    public init() {}
    public func isDue(at now: Date) -> Bool {
        guard let checked else { return true }
        return now.timeIntervalSince(checked) >= Self.interval || checked > now
    }
    /// A newer version than the installed one, also one that was ignored.
    public func available(installed: String) -> AppRelease? { release.flatMap { $0.isNewer(than: installed) ? $0 : nil } }
    /// The one to tell about. An ignored version stays quiet until the next one.
    public func notice(installed: String) -> AppRelease? { available(installed: installed).flatMap { $0.version == ignored ? nil : $0 } }
}
