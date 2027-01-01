import Foundation

/// What someone uses AniNext for. The setup guide only asks what these need.
public struct SetupInterests: Equatable, Sendable {
    public static let storageKey = "setup.interests.v1"
    public var anime: Bool
    public var reading: Bool
    public init(anime: Bool = true, reading: Bool = true) { self.anime = anime; self.reading = reading }
    /// Nothing saved means both: everyone who set AniNext up before was asked about both.
    public init(saved: String?) {
        let parts = Set((saved ?? "").split(separator: ",").map(String.init))
        self.init(anime: parts.contains("anime"), reading: parts.contains("reading"))
        if isEmpty { self = SetupInterests() }
    }
    public var isEmpty: Bool { !anime && !reading }
    public var saved: String { [anime ? "anime" : nil, reading ? "reading" : nil].compactMap { $0 }.joined(separator: ",") }
}

/// The pages of the setup guide, one question on each.
public enum SetupStep: String, CaseIterable, Sendable {
    case welcome, restore, interests, accounts, adult, video, reading, look, ready
    public static let storageKey = "setup.step.v4"
    /// Where the guide before 0.62.109 kept its place, as a number.
    public static let olderKey = "setup.guided.step.v3"

    /// The questions between the welcome and the summary. Adult content comes
    /// before the sources: the answer decides which ones there are to pick from.
    public static func questions(for interests: SetupInterests) -> [SetupStep] {
        [.interests, .accounts, .adult] + (interests.anime ? [.video] : []) + (interests.reading ? [.reading] : []) + [.look]
    }
    public func next(for interests: SetupInterests) -> SetupStep {
        switch self {
        case .welcome: return .interests
        case .restore, .ready: return .ready
        default: return neighbor(1, interests) ?? .ready
        }
    }
    /// Nil on the first page.
    public func previous(for interests: SetupInterests) -> SetupStep? {
        switch self {
        case .welcome: return nil
        case .restore, .interests: return .welcome
        case .ready: return .look
        default: return neighbor(-1, interests) ?? .interests
        }
    }
    private func neighbor(_ offset: Int, _ interests: SetupInterests) -> SetupStep? {
        let all = Self.questions(for: interests)
        guard let index = all.firstIndex(of: self), all.indices.contains(index + offset) else { return nil }
        return all[index + offset]
    }
    public static func restoring(saved: String?, older: Int?) -> SetupStep {
        if let saved { return SetupStep(rawValue: saved) ?? .welcome }
        switch older {
        case 1: return .accounts
        case 2, 3: return .look
        case 4: return .video
        case 5: return .reading
        case 6: return .ready
        default: return .welcome
        }
    }
}

public enum SetupPlaybackRoute: String, CaseIterable, Identifiable, Sendable {
    case stremio, seanime
    public static let storageKey = "setup.playback.route.v1"
    public var id: String { rawValue }
    public var label: String { self == .stremio ? "AIOStreams" : L("Seanime + TorBox") }
}

/// Configuration checks, not a promise that a provider can serve every title.
public struct SourceSetupStatus: Equatable, Sendable {
    public let streamAddons: Int
    public let torrentProviders: Int
    public let torBoxConnected: Bool
    public let mangaSources: Int
    public init(streamAddons: Int, torrentProviders: Int, torBoxConnected: Bool, mangaSources: Int) {
        self.streamAddons = streamAddons; self.torrentProviders = torrentProviders
        self.torBoxConnected = torBoxConnected; self.mangaSources = mangaSources
    }
    public var stremioConfigured: Bool { streamAddons > 0 }
    public var seanimeConfigured: Bool { torrentProviders > 0 && torBoxConnected }
    public var videoConfigured: Bool { stremioConfigured || seanimeConfigured }
    public var readingConfigured: Bool { mangaSources > 0 }
}

/// What the card on top of Settings says is still missing.
public enum SetupNeed: String, CaseIterable, Sendable {
    case video, reading, account, sync
    /// The needs someone put away, so the card doesn't come back for them.
    public static let hiddenKey = "setup.card.hidden.v1"
    public var title: String {
        switch self {
        case .video: return L("Choose where videos come from")
        case .reading: return L("Add a place to read")
        case .account: return L("Connect AniList or MangaBaka")
        case .sync: return L("Turn on sync with your other device")
        }
    }
    /// The guide's page for it. Sync has its own page in Settings.
    public var step: SetupStep? {
        switch self { case .video: return .video; case .reading: return .reading; case .account: return .accounts; case .sync: return nil }
    }
    public static func missing(_ interests: SetupInterests, status: SourceSetupStatus, hasAccount: Bool, syncs: Bool) -> [SetupNeed] {
        allCases.filter {
            switch $0 {
            case .video: return interests.anime && !status.videoConfigured
            case .reading: return interests.reading && !status.readingConfigured
            case .account: return !hasAccount
            case .sync: return !syncs
            }
        }
    }
    public static func hidden(saved: String) -> Set<SetupNeed> { Set(saved.split(separator: ",").compactMap { SetupNeed(rawValue: String($0)) }) }
    public static func saved(_ hidden: Set<SetupNeed>) -> String { hidden.map(\.rawValue).sorted().joined(separator: ",") }
}

/// The few manga sources the setup guide offers before the whole list.
public enum SetupSources {
    static let first = ["mangadex", "mangafire", "comix", "weebcentral", "mangaplus", "mangakakalot"]
    /// Known ones first, then others in the person's languages, never adult ones.
    public static func suggested(from catalog: [MangaExtensionDescriptor], languages: Set<String>, limit: Int = 5) -> [MangaExtensionDescriptor] {
        let bases = Set(languages.map(MangaExtensionDescriptor.baseLanguage))
        let usable = catalog.filter { entry in
            entry.supportsRuntime && !entry.adult
                && entry.languages.contains { $0 == "all" || bases.contains(MangaExtensionDescriptor.baseLanguage($0)) }
        }
        let known = first.compactMap { name in usable.first { $0.packageName.split(separator: ".").last.map(String.init) == name } }
        guard known.count < limit else { return Array(known.prefix(limit)) }
        let ids = Set(known.map(\.id))
        let others = usable.filter { !ids.contains($0.id) }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        return known + others.prefix(limit - known.count)
    }
}
