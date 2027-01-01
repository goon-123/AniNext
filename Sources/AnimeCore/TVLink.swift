import Foundation
#if canImport(CryptoKit)
import CryptoKit
#endif

/// An Android TV with AniNext TV on it, as its QR code describes it (AndroidTV/PROTOCOL.md).
/// The secret lets a phone play on it: Keychain only, never logs.
public struct TVPairing: Codable, Equatable, Sendable {
    public let id: String
    public var name: String
    public var host: String
    public var port: UInt16
    public let secret: Data
    public static let port: UInt16 = 47833
    public static let service = "_aninexttv._tcp"
    static let secretSize = 10

    public init(id: String, name: String, host: String, port: UInt16 = TVPairing.port, secret: Data) {
        self.id = id; self.name = name; self.host = host; self.port = port; self.secret = secret
    }
    /// The link in the QR code: `animecompanion://tv?v=1&id=…&name=…&host=…&port=…&secret=…`.
    public init?(url: URL) {
        guard Self.isPairing(url), let parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        var values: [String: String] = [:]
        for item in parts.queryItems ?? [] {
            guard values[item.name] == nil, let value = item.value else { return nil }
            values[item.name] = value
        }
        guard values["v"] == "1", let id = values["id"], (1...64).contains(id.count),
              let host = values["host"], Self.isAddress(host), let port = values["port"].flatMap(UInt16.init), port > 0,
              let secret = values["secret"].flatMap(Self.secret(code:)) else { return nil }
        self.init(id: id, name: Self.cleanName(values["name"]), host: host, port: port, secret: secret)
    }
    public static func isPairing(_ url: URL) -> Bool { url.scheme?.lowercased() == "animecompanion" && url.host?.lowercased() == "tv" }
    /// The 16 letters and numbers the TV shows, typed with or without the dashes.
    public static func secret(code: String) -> Data? {
        let alphabet = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ234567")
        let letters = code.uppercased().filter { !$0.isWhitespace && $0 != "-" }
        guard letters.count == 16 else { return nil }
        var bytes: [UInt8] = [], buffer = 0, bits = 0
        for letter in letters {
            guard let value = alphabet.firstIndex(of: letter) else { return nil }
            buffer = (buffer << 5 | value) & 0xfff; bits += 5
            if bits >= 8 { bits -= 8; bytes.append(UInt8(buffer >> bits & 0xff)) }
        }
        return bytes.count == secretSize ? Data(bytes) : nil
    }
    public static func cleanName(_ name: String?) -> String {
        PlaybackSourceText.clean(name, maximumLines: 1, maximumCharacters: 60) ?? "Android TV"
    }
    /// A plain IPv4 address of a home network. A made-up link can't send anything out to the internet.
    static func isAddress(_ host: String) -> Bool {
        let parts = host.split(separator: ".", omittingEmptySubsequences: false).map { $0.allSatisfy(\.isNumber) ? UInt8($0) : nil }
        guard parts.count == 4, let a = parts[0], let b = parts[1], parts[2] != nil, parts[3] != nil else { return false }
        return a == 10 || (a == 172 && (16...31).contains(b)) || (a == 192 && b == 168) || (a == 169 && b == 254) || (a == 100 && (64...127).contains(b))
    }
}

/// What a stream needs to play on the TV.
public struct TVPlayRequest: Encodable, Sendable {
    public struct Subtitle: Encodable, Equatable, Sendable { public let url: String; public let language: String?; public let selected: Bool }
    let type = "play"
    public let id: UUID
    public let url: String
    public let title: String
    public let detail: String?
    public let filename: String?
    public let position: Double
    public let headers: [String: String]
    public let subtitles: [Subtitle]
    /// The language to hear when the video has it, and one the person needs no subtitles for.
    public private(set) var audio: String?
    public private(set) var understands: String?

    /// `audio` is a language code, or empty for whatever was heard last on the TV. Somebody who wants Japanese
    /// still reads subtitles, in the language their device speaks.
    public mutating func prefer(audio: String, device: String?) {
        self.audio = audio.isEmpty ? nil : audio
        understands = audio.isEmpty ? nil : audio == "ja" ? device ?? "en" : audio
    }

    public init(id: UUID, stream: StremioStream, title: String, detail: String? = nil, position: Double = 0, subtitle: URL? = nil) throws {
        guard stream.unavailableReason(onTV: true) == nil, let video = stream.videoURL else { throw PlaybackError.invalidVideo }
        self.id = id; url = video.absoluteString; self.title = title; self.detail = detail
        filename = PlaybackSourceText.clean(stream.behaviorHints?.filename, maximumLines: 1, maximumCharacters: 180)
        self.position = position.isFinite ? min(VidHubPlayback.maximumPosition, max(0, position)) : 0
        headers = stream.behaviorHints?.proxyHeaders?.request ?? [:]
        var tracks = (stream.subtitles ?? []).compactMap { track in
            track.videoURL.map { Subtitle(url: $0.absoluteString, language: track.lang, selected: $0 == subtitle) }
        }
        // One from another add-on, which the stream doesn't list itself.
        if let subtitle, StremioStream.networkURL(subtitle.absoluteString) != nil, !tracks.contains(where: \.selected) {
            tracks.insert(Subtitle(url: subtitle.absoluteString, language: nil, selected: true), at: 0)
        }
        subtitles = tracks
    }
}
public struct TVGreeting: Encodable, Sendable { let type = "hello"; let protocolVersion = 1; public init() {}
    private enum CodingKeys: String, CodingKey { case type, protocolVersion = "protocol" }
}
public struct TVCollected: Encodable, Sendable {
    let type = "collected"
    public let id: String
    public let revision: Int
    public init(_ result: TVResult) { id = result.id; revision = result.revision }
}

/// Where a video stopped on the TV.
public struct TVResult: Codable, Equatable, Sendable {
    public let id: String
    public let position: Double
    public let duration: Double?
    /// Seconds really played on the TV, not skipped.
    public let played: Double
    /// How many seconds ago that was.
    public let age: Double
    public let revision: Int
    public init(id: String, position: Double, duration: Double?, played: Double, age: Double, revision: Int) {
        self.id = id; self.position = position; self.duration = duration; self.played = played; self.age = age; self.revision = revision
    }
    /// The new progress of an episode, or nil when the phone already has something newer or the numbers make no sense.
    public func progress(for pending: PendingPlayback, saved: PlaybackProgress?, autoMark: Bool, threshold: Int, now: Date = Date()) -> PlaybackProgress? {
        let most = VidHubPlayback.maximumPosition
        guard position.isFinite, (0...most).contains(position), played.isFinite, played >= 0, age.isFinite, (0...most).contains(age),
              duration.map({ $0.isFinite && (0...most).contains($0) }) ?? true else { return nil }
        let date = now.addingTimeInterval(-age)
        if let saved, saved.updatedAt > date { return nil }
        let reached = PlaybackCompletionPolicy.reachedThreshold(position: position, duration: duration, startedAt: pending.startPosition, elapsed: played, threshold: threshold)
        return PlaybackProgress(position: position, duration: duration, finished: autoMark && reached, updatedAt: date)
    }
}

/// Anything the TV sends. Fields a message doesn't have are nil.
/// What a remote on the phone can ask for.
public struct TVControl: Encodable, Equatable, Sendable {
    let type = "control"
    public let action: String
    public private(set) var position: Double?
    public private(set) var speed: Double?
    /// A track's ID. Subtitles without one are turned off.
    public private(set) var track: String?
    public private(set) var player: String?
    private init(_ action: String, _ position: Double? = nil) { self.action = action; self.position = position }
    public static let pause = TVControl("pause"), resume = TVControl("resume"), stop = TVControl("stop")
    public static func seek(_ position: Double) -> TVControl { TVControl("seek", position.isFinite ? max(0, position) : 0) }
    /// From a quarter to five times, in twentieths. The TV may be a little off: it counts with fewer digits.
    public static let speeds = 0.25...5.0, speedStep = 0.05
    public static let usualSpeeds = [0.5, 0.75, 1, 1.25, 1.5, 1.75, 2, 2.5, 3, 4, 5]
    public static func cleanSpeed(_ speed: Double) -> Double {
        guard speed.isFinite else { return 1 }
        return min(speeds.upperBound, max(speeds.lowerBound, (speed * 20).rounded() / 20))
    }
    public static func speed(_ speed: Double) -> TVControl { var order = TVControl("speed"); order.speed = cleanSpeed(speed); return order }
    public static func audio(_ track: String) -> TVControl { var order = TVControl("audio"); order.track = track; return order }
    public static func subtitles(_ track: String?) -> TVControl { var order = TVControl("text"); order.track = track; return order }
    /// Goes on in VLC, or in the TV's own player.
    public static func player(vlc: Bool) -> TVControl { var order = TVControl("player"); order.player = vlc ? "vlc" : "own"; return order }
}
/// A sound or subtitle track of the video on the TV.
public struct TVTrack: Decodable, Equatable, Identifiable, Sendable {
    public let id: String
    public let language: String?
    public let name: String?
    public let channels: Int?
    public internal(set) var selected: Bool
    public init(id: String, language: String?, name: String?, channels: Int? = nil, selected: Bool = false) {
        self.id = id; self.language = language; self.name = name; self.channels = channels; self.selected = selected
    }
    private enum CodingKeys: String, CodingKey { case id, language, name, channels, selected }
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(String.self, forKey: .id); language = try values.decodeIfPresent(String.self, forKey: .language)
        name = try values.decodeIfPresent(String.self, forKey: .name); channels = try values.decodeIfPresent(Int.self, forKey: .channels)
        selected = try values.decodeIfPresent(Bool.self, forKey: .selected) ?? false
    }
    /// Its language in the reader's own. Nil when the file doesn't say.
    public func spoken(in locale: Locale = .current) -> String? {
        guard let code = language?.trimmingCharacters(in: .whitespaces), !code.isEmpty, !["und", "mul", "zxx"].contains(code.lowercased()) else { return nil }
        if let name = locale.localizedString(forLanguageCode: code) { return name.prefix(1).uppercased() + name.dropFirst() }
        return code.count > 3 ? code : nil
    }
    /// "English", and what else tells it from the others: the file's own name for it, and its channels.
    public func title(number: Int, in locale: Locale = .current) -> String {
        let spoken = spoken(in: locale)
        var own = PlaybackSourceText.clean(name, maximumLines: 1, maximumCharacters: 60)
        if let text = own, text.caseInsensitiveCompare(spoken ?? "") == .orderedSame || text.caseInsensitiveCompare(language ?? "") == .orderedSame { own = nil }
        var parts = [spoken, own].compactMap { $0 }
        if parts.isEmpty { parts = [L("Track \(number)")] }
        if let layout = channels == 6 ? "5.1" : channels == 8 ? "7.1" : nil, own?.contains(layout) != true { parts.append(layout) }
        return parts.joined(separator: " · ")
    }
    /// Only the language, where there is little room.
    public func short(number: Int, in locale: Locale = .current) -> String {
        spoken(in: locale) ?? PlaybackSourceText.clean(name, maximumLines: 1, maximumCharacters: 24) ?? L("Track \(number)")
    }
}
/// A part of a video, such as "Opening".
public struct TVChapter: Decodable, Equatable, Sendable {
    public let title: String?
    public let start: Double
    public init(title: String?, start: Double) { self.title = title; self.start = start }
}
/// The video on the TV, as far as it told.
public struct TVPlaying: Equatable, Sendable {
    public let id: String
    public let title: String
    public let detail: String?
    public private(set) var chapters: [TVChapter] = []
    public private(set) var state = "loading"
    public private(set) var duration: Double?
    /// Nil with an AniNext TV that can't change it yet, before 0.3.0. It doesn't tell its tracks either.
    public private(set) var speed: Double?
    public private(set) var audio: [TVTrack] = []
    public private(set) var subtitles: [TVTrack] = []
    public private(set) var usesVLC = false
    private var position = 0.0
    private var since: Date

    public init(id: String, title: String, detail: String?, position: Double = 0, now: Date = Date()) {
        self.id = id; self.title = title; self.detail = detail; self.position = position; since = now
    }
    /// From the TV's own word on what is on. Nil when it says nothing usable.
    public init?(_ on: TVMessage.On, now: Date = Date()) {
        guard let id = on.id, let title = on.title else { return nil }
        self.init(id: id, title: title, detail: on.detail, now: now)
        chapters = Array((on.chapters ?? []).filter { $0.start.isFinite && $0.start >= 0 }.sorted { $0.start < $1.start }.prefix(100))
        speed = on.speed.flatMap { (0.1...10).contains($0) ? $0 : nil }
        audio = on.audio ?? []; subtitles = on.text ?? []; usesVLC = on.player == "vlc"
        take(state: on.state, position: on.position, duration: on.duration, now: now)
    }
    /// What an order changes, before the TV confirms it.
    public mutating func take(_ order: TVControl, now: Date = Date()) {
        take(state: ["pause": "paused", "resume": "playing"][order.action], position: order.position, duration: nil, now: now)
        switch order.action {
        case "speed": if speed != nil { speed = order.speed }
        case "audio": for index in audio.indices { audio[index].selected = audio[index].id == order.track }
        case "text": for index in subtitles.indices { subtitles[index].selected = subtitles[index].id == order.track }
        default: break
        }
    }
    public mutating func take(state: String?, position: Double?, duration: Double?, now: Date = Date()) {
        // What it said last goes on until then.
        self.position = position.flatMap { $0.isFinite ? max(0, $0) : nil } ?? self.position(at: now)
        since = now
        if let state { self.state = state }
        if let duration, duration.isFinite, duration > 0 { self.duration = duration }
    }
    public var isPlaying: Bool { state == "playing" }
    /// The TV tells its place every few seconds. In between the video goes on.
    public func position(at date: Date) -> Double {
        let place = isPlaying ? position + max(0, date.timeIntervalSince(since)) * (speed ?? 1) : position
        return min(duration ?? .greatestFiniteMagnitude, place)
    }
    /// The chapter that plays at this place.
    public func chapter(at position: Double) -> Int? { chapters.lastIndex { $0.start <= position + 0.25 } }
    public func end(of chapter: Int) -> Double? { chapters.indices.contains(chapter + 1) ? chapters[chapter + 1].start : duration }
    /// Where the button for the chapter before goes: to this one's start first, as with songs.
    public func before(_ position: Double) -> Double { chapters.last { $0.start < position - 4 }?.start ?? 0 }
    public func after(_ position: Double) -> Double? { chapters.first { $0.start > position + 0.5 }?.start }
}
public struct TVMessage: Decodable, Sendable {
    /// What is on: a message of its own, and a part of the TV's greeting.
    public struct On: Decodable, Sendable {
        public let id: String?
        public let title: String?
        public let detail: String?
        public let chapters: [TVChapter]?
        public let state: String?
        public let position: Double?
        public let duration: Double?
        public let speed: Double?
        public let audio: [TVTrack]?
        public let text: [TVTrack]?
        public let player: String?
    }
    public let type: String
    public let id: String?
    public let name: String?
    public let version: String?
    /// Whether AniNext TV is on screen. Android only lets it open a video then.
    public let visible: Bool?
    public let state: String?
    public let error: String?
    public let results: [TVResult]?
    /// Its place, duration, title and chapters are read with it.
    public let on: On?
    private enum CodingKeys: String, CodingKey { case type, id, name, version, visible, state, error, results, now }
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        type = try values.decode(String.self, forKey: .type)
        id = try values.decodeIfPresent(String.self, forKey: .id); name = try values.decodeIfPresent(String.self, forKey: .name)
        version = try values.decodeIfPresent(String.self, forKey: .version); visible = try values.decodeIfPresent(Bool.self, forKey: .visible)
        state = try values.decodeIfPresent(String.self, forKey: .state); error = try values.decodeIfPresent(String.self, forKey: .error)
        results = try values.decodeIfPresent([TVResult].self, forKey: .results)
        on = type == "now" || type == "state" ? try On(from: decoder) : try values.decodeIfPresent(On.self, forKey: .now)
    }
}

#if canImport(CryptoKit)
/// The encrypted line to the TV. The other half is `SecureChannel.kt`; AndroidTV/PROTOCOL.md describes both.
public struct TVSecureChannel: Sendable {
    public static let magic = Data("ANT1".utf8)
    public static let nonceSize = 32
    public static let largestMessage = 256 * 1024
    private let sendKey: SymmetricKey, receiveKey: SymmetricKey
    private var sent: UInt64 = 0, received: UInt64 = 0

    public init(secret: Data, clientNonce: Data, serverNonce: Data, client: Bool = true) {
        let keys = HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: secret), salt: clientNonce + serverNonce,
                                          info: Data("aninext-tv v1".utf8), outputByteCount: 64).withUnsafeBytes { Data($0) }
        let fromClient = SymmetricKey(data: keys.prefix(32)), fromServer = SymmetricKey(data: keys.suffix(32))
        sendKey = client ? fromClient : fromServer; receiveKey = client ? fromServer : fromClient
    }
    public static func nonce() -> Data { SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) } }
    /// A message with its length in front, ready to send.
    public mutating func frame(_ message: Data) throws -> Data {
        let box = try AES.GCM.seal(message, using: sendKey, nonce: Self.counter(sent)); sent += 1
        let sealed = box.ciphertext + box.tag
        return withUnsafeBytes(of: UInt32(sealed.count).bigEndian) { Data($0) } + sealed
    }
    /// How long the message after these four bytes is, or nil when it can't be one.
    public static func length(_ header: Data) -> Int? {
        guard header.count == 4 else { return nil }
        let size = header.reduce(0) { $0 << 8 | Int($1) }
        return (16...largestMessage).contains(size) ? size : nil
    }
    public mutating func open(_ sealed: Data) throws -> Data {
        let box = try AES.GCM.SealedBox(nonce: Self.counter(received), ciphertext: sealed.dropLast(16), tag: sealed.suffix(16))
        let message = try AES.GCM.open(box, using: receiveKey); received += 1
        return message
    }
    private static func counter(_ value: UInt64) throws -> AES.GCM.Nonce {
        try AES.GCM.Nonce(data: Data(repeating: 0, count: 4) + withUnsafeBytes(of: value.bigEndian) { Data($0) })
    }
}
#endif
