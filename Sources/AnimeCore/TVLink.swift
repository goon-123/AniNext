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
public struct TVMessage: Decodable, Sendable {
    public let type: String
    public let id: String?
    public let name: String?
    public let version: String?
    /// Whether AniNext TV is on screen. Android only lets it open a video then.
    public let visible: Bool?
    public let state: String?
    public let error: String?
    public let results: [TVResult]?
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
