import Foundation
#if canImport(CryptoKit)
import CryptoKit
#endif

/// Android TV's own remote control service, version 2: what the Google TV app uses.
/// AniNext opens AniNext TV with it, and has a remote control of its own. The messages follow the protocol as the
/// Apache-licensed `androidtvremote2` documents it.
public enum AndroidTVRemote {
    public static let service = "_androidtvremote2._tcp"
    public static let pairingPort: UInt16 = 6467
    public static let remotePort: UInt16 = 6466
    /// Opens AniNext TV and nothing else.
    public static let openLink = "aninexttv://open"

    // MARK: Pairing

    public enum PairingStep: Equatable, Sendable { case requestAccepted, options, ready, paired, refused, other }

    public static func pairingRequest(name: String) -> Data {
        pairing(10) { $0.text(1, "atvremote"); $0.text(2, name) }
    }
    /// A code of six hexadecimal digits, which AniNext types in.
    public static var pairingOptions: Data { pairing(20) { $0.message(1, encoding); $0.number(3, 1) } }
    public static var pairingConfiguration: Data { pairing(30) { $0.message(1, encoding); $0.number(2, 1) } }
    public static func pairingSecret(_ secret: Data) -> Data { pairing(40) { $0.bytes(1, secret) } }

    public static func pairingStep(_ message: Data) -> PairingStep {
        guard let fields = ProtoReader.fields(message) else { return .other }
        if let status = fields.last(where: { $0.number == 2 })?.integer, status != 200 { return .refused }
        for field in fields {
            switch field.number {
            case 11: return .requestAccepted
            case 20: return .options
            case 31: return .ready
            case 41: return .paired
            default: continue
            }
        }
        return .other
    }
    private static func encoding(_ writer: inout ProtoWriter) { writer.number(1, 3); writer.number(2, 6) }
    private static func pairing(_ field: Int, _ body: (inout ProtoWriter) -> Void) -> Data {
        var writer = ProtoWriter()
        writer.number(1, 2); writer.number(2, 200); writer.message(field, body)
        return writer.data
    }

    // MARK: Remote

    public enum RemoteStep: Equatable, Sendable { case configure(features: Int), setActive, ping(Int), started, field(Field), volume(level: Int, of: Int, muted: Bool), other }
    /// The text field open on the TV: an edit has to name it. Zero where a message doesn't say.
    public struct Field: Equatable, Sendable { public var app = 0, field = 0; public init(app: Int = 0, field: Int = 0) { self.app = app; self.field = field } }
    /// Android's key codes.
    public enum Key: Int, Sendable {
        case home = 3, back = 4, up = 19, down = 20, left = 21, right = 22, ok = 23, volumeUp = 24, volumeDown = 25, power = 26
        case enter = 66, delete = 67, playPause = 85, rewind = 89, forward = 90, mute = 164, wake = 224
    }
    public enum Press: Int, Sendable { case down = 1, up = 2, short = 3 }

    private static let ping = 1, key = 2, text = 4, power = 32, volume = 64, appLink = 512
    public static let wanted = ping | key | power | appLink
    /// For the remote control, which also types and hears the volume.
    public static let wantedByRemote = wanted | text | volume

    public static func remoteStep(_ message: Data) -> RemoteStep {
        guard let field = ProtoReader.fields(message)?.first else { return .other }
        func number(_ index: Int) -> Int { field.bytes.flatMap(ProtoReader.fields)?.first { $0.number == index }?.integer ?? 0 }
        switch field.number {
        case 1: return .configure(features: number(1))
        case 2: return .setActive
        case 8: return .ping(number(1))
        case 40: return .started
        case 20, 21, 22:
            func inner(_ index: Int) -> Int { field.bytes.flatMap(ProtoReader.fields)?.first { $0.number == index }?.bytes.flatMap(ProtoReader.fields)?.first { $0.number == 1 }?.integer ?? 0 }
            return .field(field.number == 20 ? Field(app: inner(1), field: inner(2)) : field.number == 21 ? Field(app: number(1), field: number(2)) : Field(field: inner(2)))
        case 50: return .volume(level: number(7), of: number(6), muted: number(8) == 1)
        default: return .other
        }
    }
    /// Whether this TV can open an app for a phone at all.
    public static func opensLinks(_ features: Int) -> Bool { features & appLink != 0 }
    public static func configuration(features: Int, wanted: Int = wanted) -> Data {
        remote(1) {
            $0.number(1, features & wanted)
            $0.message(2) { $0.number(3, 1); $0.text(4, "1"); $0.text(5, "atvremote"); $0.text(6, "1.0.0") }
        }
    }
    public static func active(features: Int, wanted: Int = wanted) -> Data { remote(2) { $0.number(1, features & wanted) } }
    public static func pong(_ value: Int) -> Data { remote(9) { $0.number(1, value) } }
    /// KEYCODE_WAKEUP, a short press: turns the screen on and does nothing when it is.
    public static var wake: Data { press(.wake) }
    public static func press(_ key: Key, _ press: Press = .short) -> Data { remote(10) { $0.number(1, key.rawValue); $0.number(2, press.rawValue) } }
    /// Puts text into the field open on the TV, at its cursor.
    public static func type(_ text: String, into field: Field) -> Data {
        let end = text.utf16.count
        return remote(21) {
            $0.number(1, field.app); $0.number(2, field.field)
            $0.message(3) { $0.number(1, 1); $0.message(2) { $0.number(1, end); $0.number(2, end); $0.text(3, text) } }
        }
    }
    public static func open(link: String) -> Data { remote(90) { $0.text(1, link) } }
    private static func remote(_ field: Int, _ body: (inout ProtoWriter) -> Void) -> Data {
        var writer = ProtoWriter(); writer.message(field, body); return writer.data
    }

    // MARK: Code

    /// An RSA public key as certificates and `SecKeyCopyExternalRepresentation` write it (PKCS #1).
    public struct PublicKey: Equatable, Sendable {
        public let modulus: Data
        public let exponent: Data
        public init?(pkcs1: Data) {
            var reader = DERReader(pkcs1)
            guard var body = reader.read(0x30).map(DERReader.init), let modulus = body.read(0x02), let exponent = body.read(0x02) else { return nil }
            // Without the zero that only says "not negative".
            self.modulus = Data(modulus.drop { $0 == 0 }); self.exponent = Data(exponent.drop { $0 == 0 })
            guard !self.modulus.isEmpty, !self.exponent.isEmpty else { return nil }
        }
    }
    /// The TV shows six digits; the first two are a check of the rest and of both keys.
    public static func isCode(_ code: String) -> Bool { digits(code) != nil }
    private static func digits(_ code: String) -> [UInt8]? {
        let text = Array(code.filter { !$0.isWhitespace })
        guard text.count == 6, text.allSatisfy(\.isASCII) else { return nil }
        let bytes = stride(from: 0, to: 6, by: 2).compactMap { UInt8(String(text[$0...$0 + 1]), radix: 16) }
        return bytes.count == 3 ? bytes : nil
    }
    #if canImport(CryptoKit)
    /// What proves to the TV that its code was read, or nil when the code isn't the one it shows.
    public static func secret(code: String, client: PublicKey, server: PublicKey) -> Data? {
        guard let digits = digits(code) else { return nil }
        let hash = Data(SHA256.hash(data: client.modulus + client.exponent + server.modulus + server.exponent + Data(digits.dropFirst())))
        return hash.first == digits[0] ? hash : nil
    }
    #endif

    // MARK: Certificate

    /// A certificate this phone signs itself, for the TV to know it by. `key` is the public key in PKCS #1.
    public static func certificate(key: Data, name: String, serial: UInt64, from: Date, years: Int, sign: (Data) throws -> Data) rethrows -> Data {
        let rsa = DER.sequence(DER.object([42, 134, 72, 134, 247, 13, 1, 1, 1]), DER.null)
        let sha256WithRSA = DER.sequence(DER.object([42, 134, 72, 134, 247, 13, 1, 1, 11]), DER.null)
        let subject = DER.sequence(DER.item(0x31, DER.sequence(DER.object([85, 4, 3]), DER.item(0x0c, Data(name.utf8)))))
        let until = Calendar(identifier: .gregorian).date(byAdding: .year, value: years, to: from) ?? from
        let body = DER.sequence(DER.item(0xa0, DER.integer(2)), DER.integer(serial), sha256WithRSA, subject,
                                DER.sequence(DER.time(from), DER.time(until)), subject,
                                DER.sequence(rsa, DER.item(0x03, Data([0]) + key)))
        let signature = try sign(body)
        return DER.sequence(body, sha256WithRSA, DER.item(0x03, Data([0]) + signature))
    }
}

/// As much of protocol buffers as those messages use.
struct ProtoWriter {
    private(set) var data = Data()
    static func varint(_ value: Int) -> Data {
        var rest = UInt64(bitPattern: Int64(value)), out = Data()
        repeat { let byte = UInt8(rest & 0x7f); rest >>= 7; out.append(rest == 0 ? byte : byte | 0x80) } while rest != 0
        return out
    }
    mutating func number(_ field: Int, _ value: Int) { data += Self.varint(field << 3) + Self.varint(value) }
    mutating func bytes(_ field: Int, _ value: Data) { data += Self.varint(field << 3 | 2) + Self.varint(value.count) + value }
    mutating func text(_ field: Int, _ value: String) { bytes(field, Data(value.utf8)) }
    mutating func message(_ field: Int, _ body: (inout ProtoWriter) -> Void) {
        var inner = ProtoWriter(); body(&inner); bytes(field, inner.data)
    }
}
public enum ProtoReader {
    public struct Field: Equatable, Sendable { public let number: Int; public let integer: Int?; public let bytes: Data? }
    static func varint(_ data: Data, _ index: inout Data.Index) -> UInt64? {
        var value: UInt64 = 0
        for shift in stride(from: UInt64(0), to: 64, by: 7) {
            guard index < data.endIndex else { return nil }
            let byte = data[index]; index += 1
            value |= UInt64(byte & 0x7f) << shift
            if byte & 0x80 == 0 { return value }
        }
        return nil
    }
    static func fields(_ data: Data) -> [Field]? {
        var found: [Field] = [], index = data.startIndex
        while index < data.endIndex {
            guard let tag = varint(data, &index), tag >> 3 > 0, tag >> 3 < 1 << 29 else { return nil }
            let number = Int(tag >> 3)
            func take(_ count: UInt64) -> Data? {
                guard count <= UInt64(data.endIndex - index) else { return nil }
                defer { index += Int(count) }
                return data[index..<index + Int(count)]
            }
            switch tag & 7 {
            case 0: guard let value = varint(data, &index) else { return nil }; found.append(Field(number: number, integer: Int(truncatingIfNeeded: value), bytes: nil))
            case 1: guard take(8) != nil else { return nil }
            case 2: guard let size = varint(data, &index), let bytes = take(size) else { return nil }; found.append(Field(number: number, integer: nil, bytes: bytes))
            case 5: guard take(4) != nil else { return nil }
            default: return nil
            }
        }
        return found
    }
    /// Takes the next whole message, with its length in front, off a buffer. Nil while more has to arrive.
    public static func next(from buffer: inout Data) throws -> Data? {
        var index = buffer.startIndex
        guard let size = varint(buffer, &index) else {
            if buffer.count >= 10 { throw PlaybackError.unavailable }
            return nil
        }
        guard size <= 1 << 20 else { throw PlaybackError.unavailable }
        guard buffer.endIndex - index >= Int(size) else { return nil }
        let message = Data(buffer[index..<index + Int(size)])
        buffer = Data(buffer[(index + Int(size))...])
        return message
    }
    public static func framed(_ message: Data) -> Data { ProtoWriter.varint(message.count) + message }
}

private enum DER {
    static let null = Data([5, 0])
    static func item(_ tag: UInt8, _ body: Data) -> Data {
        var length = [UInt8](), rest = body.count
        if rest < 128 { length = [UInt8(rest)] }
        else { while rest > 0 { length.insert(UInt8(rest & 0xff), at: 0); rest >>= 8 }; length.insert(0x80 | UInt8(length.count), at: 0) }
        return Data([tag] + length) + body
    }
    static func sequence(_ parts: Data...) -> Data { item(0x30, parts.reduce(Data(), +)) }
    static func object(_ bytes: [UInt8]) -> Data { item(0x06, Data(bytes)) }
    static func integer(_ value: UInt64) -> Data {
        var bytes = withUnsafeBytes(of: value.bigEndian) { Array($0) }
        while bytes.count > 1, bytes[0] == 0, bytes[1] < 0x80 { bytes.removeFirst() }
        if bytes[0] >= 0x80 { bytes.insert(0, at: 0) }
        return item(0x02, Data(bytes))
    }
    static func time(_ date: Date) -> Data {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX"); format.timeZone = TimeZone(identifier: "UTC"); format.dateFormat = "yyyyMMddHHmmss'Z'"
        let text = format.string(from: date)
        // Two digits for the year until 2049, four after it (RFC 5280).
        return text < "2050" ? item(0x17, Data(text.dropFirst(2).utf8)) : item(0x18, Data(text.utf8))
    }
}
private struct DERReader {
    private var rest: Data
    init(_ data: Data) { rest = data }
    /// The body of the next item when it has this tag.
    mutating func read(_ tag: UInt8) -> Data? {
        var index = rest.startIndex
        guard rest.count >= 2, rest[index] == tag else { return nil }
        index += 1
        var length = Int(rest[index]); index += 1
        if length >= 0x80 {
            let count = length & 0x7f; length = 0
            guard (1...3).contains(count), rest.endIndex - index >= count else { return nil }
            for _ in 0..<count { length = length << 8 | Int(rest[index]); index += 1 }
        }
        guard rest.endIndex - index >= length else { return nil }
        defer { rest = rest[(index + length)...] }
        return rest[index..<index + length]
    }
}
