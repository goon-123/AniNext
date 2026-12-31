import Foundation
import Network
import Security
import CryptoKit
import AnimeCore

/// The key and certificate this device shows a TV's remote service, made once and kept in the Keychain.
enum TVRemoteIdentity {
    struct Identity { let identity: SecIdentity; let key: AndroidTVRemote.PublicKey }
    private static let tag = Data("com.animecompanion.tv.remote".utf8)
    private static let label = "AniNext TV remote"

    static func load(create: Bool) throws -> Identity {
        if let found = try saved() { return found }
        guard create else { throw TVError.identity }
        remove() // A key whose certificate was never saved is of no use.
        let attributes: [String: Any] = [kSecAttrKeyType as String: kSecAttrKeyTypeRSA, kSecAttrKeySizeInBits as String: 2048,
            kSecPrivateKeyAttrs as String: [kSecAttrIsPermanent as String: true, kSecAttrApplicationTag as String: tag, kSecAttrLabel as String: label,
                                            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly] as [String: Any]]
        guard let key = SecKeyCreateRandomKey(attributes as CFDictionary, nil), let shared = SecKeyCopyPublicKey(key),
              let bytes = SecKeyCopyExternalRepresentation(shared, nil) as Data? else { throw TVError.identity }
        let data = try AndroidTVRemote.certificate(key: bytes, name: "AniNext", serial: UInt64.random(in: 1...UInt64(Int64.max)), from: Date(timeIntervalSinceNow: -86400), years: 20) { body in
            guard let signature = SecKeyCreateSignature(key, .rsaSignatureMessagePKCS1v15SHA256, body as CFData, nil) as Data? else { throw TVError.identity }
            return signature
        }
        guard let certificate = SecCertificateCreateWithData(nil, data as CFData),
              SecItemAdd([kSecClass as String: kSecClassCertificate, kSecValueRef as String: certificate, kSecAttrLabel as String: label,
                          kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly] as CFDictionary, nil) == errSecSuccess,
              let made = try saved() else { remove(); throw TVError.identity }
        return made
    }
    private static func saved() throws -> Identity? {
        var result: CFTypeRef?
        let status = SecItemCopyMatching([kSecClass as String: kSecClassIdentity, kSecAttrApplicationTag as String: tag, kSecReturnRef as String: true,
                                          kSecMatchLimit as String: kSecMatchLimitOne] as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let result, CFGetTypeID(result) == SecIdentityGetTypeID() else { throw TVError.identity }
        let identity = result as! SecIdentity
        var certificate: SecCertificate?
        guard SecIdentityCopyCertificate(identity, &certificate) == errSecSuccess, let certificate, let key = publicKey(certificate) else { throw TVError.identity }
        return Identity(identity: identity, key: key)
    }
    static func publicKey(_ certificate: SecCertificate) -> AndroidTVRemote.PublicKey? {
        SecCertificateCopyKey(certificate).flatMap { SecKeyCopyExternalRepresentation($0, nil) as Data? }.flatMap(AndroidTVRemote.PublicKey.init(pkcs1:))
    }
    static func remove() {
        SecItemDelete([kSecClass as String: kSecClassKey, kSecAttrApplicationTag as String: tag] as CFDictionary)
        SecItemDelete([kSecClass as String: kSecClassCertificate, kSecAttrLabel as String: label] as CFDictionary)
    }
}

/// A TLS connection to the TV's remote service, one message at a time.
private final class TVRemoteLine: @unchecked Sendable {
    let connection: NWConnection
    /// The TV's certificate. Set before the connection is ready, read after it.
    private let shown: Shown
    private var buffer = Data()
    private final class Shown: @unchecked Sendable { var certificate: SecCertificate? }

    init(_ endpoint: NWEndpoint, identity: SecIdentity, pin: Data?) throws {
        guard let own = sec_identity_create(identity) else { throw TVError.identity }
        let shown = Shown(), tls = NWProtocolTLS.Options()
        sec_protocol_options_set_min_tls_protocol_version(tls.securityProtocolOptions, .TLSv12)
        sec_protocol_options_set_local_identity(tls.securityProtocolOptions, own)
        // A TV signs its own certificate. The code on its screen vouches for it the first time, and from then on only that one is taken.
        sec_protocol_options_set_verify_block(tls.securityProtocolOptions, { _, trust, answer in
            let chain = SecTrustCopyCertificateChain(sec_trust_copy_ref(trust).takeRetainedValue()) as? [SecCertificate]
            shown.certificate = chain?.first
            answer(chain?.first.map { pin == nil || Self.pin($0) == pin } ?? false)
        }, DispatchQueue(label: "com.animecompanion.tv.trust"))
        self.shown = shown
        connection = .toTV(endpoint, tls: tls)
    }
    static func pin(_ certificate: SecCertificate) -> Data { Data(SHA256.hash(data: SecCertificateCopyData(certificate) as Data)) }
    var certificate: SecCertificate? { shown.certificate }
    func ready() async throws { try await connection.ready(on: DispatchQueue(label: "com.animecompanion.tv.remote")) }
    func send(_ message: Data) async throws { try await connection.write(ProtoReader.framed(message)) }
    func next() async throws -> Data {
        while true {
            if let message = try ProtoReader.next(from: &buffer) { return message }
            buffer += try await connection.read(1...65536)
        }
    }
}

/// Setting up "opens by itself": the TV shows a code, and AniNext proves it was read.
@MainActor
final class TVRemotePairing {
    private let line: TVRemoteLine
    private let identity: TVRemoteIdentity.Identity
    private init(line: TVRemoteLine, identity: TVRemoteIdentity.Identity) { self.line = line; self.identity = identity }

    /// Makes the TV show its code.
    static func start(host: String, name: String, port: UInt16 = AndroidTVRemote.pairingPort) async throws -> TVRemotePairing {
        let identity = try TVRemoteIdentity.load(create: true)
        let line = try TVRemoteLine(.hostPort(host: .init(host), port: .init(integerLiteral: port)), identity: identity.identity, pin: nil)
        do {
            try await line.connection.within(12) {
                try await line.ready()
                try await line.send(AndroidTVRemote.pairingRequest(name: "AniNext"))
                while true {
                    switch AndroidTVRemote.pairingStep(try await line.next()) {
                    case .requestAccepted: try await line.send(AndroidTVRemote.pairingOptions)
                    case .options: try await line.send(AndroidTVRemote.pairingConfiguration)
                    case .ready: return
                    case .refused, .paired: throw TVError.remoteUnreachable(name)
                    case .other: continue
                    }
                }
            }
        } catch {
            line.connection.cancel()
            if error is CancellationError { throw error }
            throw error as? TVError ?? TVError.remoteUnreachable(name)
        }
        return TVRemotePairing(line: line, identity: identity)
    }
    /// The certificate to know this TV by. A wrong code can be typed again.
    func finish(code: String) async throws -> Data {
        guard let certificate = line.certificate, let server = TVRemoteIdentity.publicKey(certificate) else { throw TVError.remoteCode }
        guard let secret = AndroidTVRemote.secret(code: code, client: identity.key, server: server) else { throw TVError.remoteCode }
        do {
            return try await line.connection.within(12) {
                try await line.send(AndroidTVRemote.pairingSecret(secret))
                while true {
                    switch AndroidTVRemote.pairingStep(try await line.next()) {
                    case .paired: line.connection.cancel(); return TVRemoteLine.pin(certificate)
                    case .other: continue
                    default: throw TVError.remoteCode
                    }
                }
            }
        } catch { line.connection.cancel(); throw error as? TVError ?? TVError.remoteCode }
    }
    func cancel() { line.connection.cancel() }
}

enum TVRemote {
    /// Turns the screen on and opens AniNext TV.
    static func openApp(_ endpoint: NWEndpoint, pin: Data, name: String) async throws {
        let identity = try TVRemoteIdentity.load(create: false)
        let line = try TVRemoteLine(endpoint, identity: identity.identity, pin: pin)
        defer { line.connection.cancel() }
        var connected = false
        do {
            try await line.connection.within(8) {
                try await line.ready()
                connected = true
                var features = AndroidTVRemote.wanted
                while true {
                    switch AndroidTVRemote.remoteStep(try await line.next()) {
                    case .configure(let offered):
                        guard AndroidTVRemote.opensLinks(offered) else { throw TVError.noAppLinks }
                        features = offered
                        try await line.send(AndroidTVRemote.configuration(features: features))
                    case .setActive: try await line.send(AndroidTVRemote.active(features: features))
                    case .ping(let value): try await line.send(AndroidTVRemote.pong(value))
                    case .started:
                        try await line.send(AndroidTVRemote.wake)
                        try await line.send(AndroidTVRemote.open(link: AndroidTVRemote.openLink))
                        // It handles them in turn; hanging up at once could drop the last one.
                        try await Task.sleep(for: .milliseconds(700))
                        return
                    case .other: continue
                    }
                }
            }
        } catch {
            if error is CancellationError { throw error }
            // A TV that forgot this device takes the call and hangs up, or ends the TLS greeting.
            if case NWError.tls? = error as? NWError { connected = true }
            throw error as? TVError ?? (connected ? TVError.remoteForgotten(name) : TVError.remoteUnreachable(name))
        }
    }
}
