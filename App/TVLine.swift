import Foundation
import Network
import AnimeCore

enum TVError: LocalizedError, Equatable {
    case unreachable(String), closed(String), code(String), refused, remoteUnreachable(String), remoteCode, remoteForgotten(String), noAppLinks, identity
    var errorDescription: String? {
        switch self {
        case .unreachable(let name): return L("\(name) didn’t answer. Open AniNext TV on it, and check that both are on the same Wi-Fi.")
        case .closed(let name): return L("Open AniNext TV on \(name), then try again.")
        case .code(let name): return L("\(name) has a new code. Scan it again in Settings → Video player → Play on TV.")
        case .refused: return L("The TV can’t open this kind of link. Choose another stream.")
        case .remoteUnreachable(let name): return L("\(name) didn’t answer. Turn it on, and check that both are on the same Wi-Fi.")
        case .remoteCode: return L("That isn’t the code on the TV. Check it, or show a new one.")
        case .remoteForgotten(let name): return L("\(name) no longer lets AniNext open its apps. Set it up again in Settings → Video player → Play on TV.")
        case .noAppLinks: return L("This TV doesn’t let phones open its apps. Open AniNext TV with its own remote.")
        case .identity: return L("This device couldn’t save its key for the TV. Unlock it and try again.")
        }
    }
}

extension NWConnection {
    /// Waits for the connection to stand. A refused one fails right away; anything else is
    /// tried until it is cancelled, which `within` does when the time is up.
    func ready(on queue: DispatchQueue) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            var waiting = true // Only touched on `queue`.
            func end(_ result: Result<Void, Error>) {
                guard waiting else { return }
                waiting = false; stateUpdateHandler = nil; continuation.resume(with: result)
            }
            stateUpdateHandler = { state in
                switch state {
                case .ready: end(.success(()))
                case .failed(let error): end(.failure(error))
                case .cancelled: end(.failure(NWError.posix(.ECANCELED)))
                case .waiting(let error): if error == .posix(.ECONNREFUSED) { end(.failure(error)) }
                default: break
                }
            }
            start(queue: queue)
        }
    }
    func read(_ range: ClosedRange<Int>) async throws -> Data {
        try await withCheckedThrowingContinuation { continuation in
            receive(minimumIncompleteLength: range.lowerBound, maximumLength: range.upperBound) { data, _, _, error in
                if let data, data.count >= range.lowerBound { continuation.resume(returning: data) }
                else { continuation.resume(throwing: error ?? .posix(.ECONNRESET)) }
            }
        }
    }
    func write(_ data: Data) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            send(content: data, completion: .contentProcessed { error in
                if let error { continuation.resume(throwing: error) } else { continuation.resume() }
            })
        }
    }
    /// Ends the connection, and with it whatever waits for it, when the work takes too long.
    func within<Value>(_ seconds: Double, _ work: () async throws -> Value) async throws -> Value {
        let limit = Task { try await Task.sleep(for: .seconds(seconds)); cancel() }
        defer { limit.cancel() }
        return try await withTaskCancellationHandler(operation: work) { cancel() }
    }
    /// Home networks give TVs an IPv4 address; asking for it also works for one found by name.
    static func toTV(_ endpoint: NWEndpoint, tls: NWProtocolTLS.Options? = nil) -> NWConnection {
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true; tcp.enableKeepalive = true; tcp.keepaliveIdle = 20
        let parameters = NWParameters(tls: tls, tcp: tcp)
        (parameters.defaultProtocolStack.internetProtocol as? NWProtocolIP.Options)?.version = .v4
        return NWConnection(to: endpoint, using: parameters)
    }
    var tvAddress: String? {
        guard case .hostPort(let host, _)? = currentPath?.remoteEndpoint, case .ipv4(let address) = host else { return nil }
        return address.rawValue.map { String($0) }.joined(separator: ".")
    }
}

/// One open, encrypted connection to AniNext TV.
actor TVLine {
    private let connection: NWConnection
    private var channel: TVSecureChannel
    private init(connection: NWConnection, channel: TVSecureChannel) { self.connection = connection; self.channel = channel }

    /// Connects and greets. The TV's greeting only opens with the right code.
    static func open(_ endpoint: NWEndpoint, secret: Data, name: String, within seconds: Double) async throws -> (line: TVLine, hello: TVMessage, host: String?) {
        let connection = NWConnection.toTV(endpoint), queue = DispatchQueue(label: "com.animecompanion.tv")
        do {
            return try await connection.within(seconds) {
                do { try await connection.ready(on: queue) } catch { throw TVError.unreachable(name) }
                let nonce = TVSecureChannel.nonce(), size = TVSecureChannel.magic.count + TVSecureChannel.nonceSize
                try await connection.write(TVSecureChannel.magic + nonce)
                let answer = try await connection.read(size...size)
                guard answer.starts(with: TVSecureChannel.magic) else { throw TVError.unreachable(name) }
                let line = TVLine(connection: connection, channel: TVSecureChannel(secret: secret, clientNonce: nonce, serverNonce: Data(answer.suffix(TVSecureChannel.nonceSize))))
                let hello: TVMessage
                do { hello = try await line.next() } catch is TVLine.Unreadable { throw TVError.code(name) }
                guard hello.type == "hello" else { throw TVError.unreachable(name) }
                try await line.send(TVGreeting())
                return (line, hello, connection.tvAddress)
            }
        } catch {
            connection.cancel()
            if error is CancellationError || Task.isCancelled { throw CancellationError() }
            throw error as? TVError ?? TVError.unreachable(name)
        }
    }
    struct Unreadable: Error {}

    func send(_ message: some Encodable) async throws {
        // Sealed and handed over in one go: the TV counts messages in the order they arrive.
        let frame = try channel.frame(JSONEncoder().encode(message))
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            connection.send(content: frame, completion: .contentProcessed { error in
                if let error { continuation.resume(throwing: error) } else { continuation.resume() }
            })
        }
    }
    /// The next message. One reader at a time.
    func next() async throws -> TVMessage {
        guard let size = TVSecureChannel.length(try await connection.read(4...4)) else { throw Unreadable() }
        let sealed = try await connection.read(size...size)
        guard let data = try? channel.open(sealed), let message = try? JSONDecoder().decode(TVMessage.self, from: data) else { throw Unreadable() }
        return message
    }
    nonisolated func close() { connection.cancel() }
}

/// Services on the home network, found by Bonjour.
struct TVService: Identifiable, Equatable {
    /// AniNext TV's own ID, or the name where a service has none.
    let id: String
    let name: String
    let endpoint: NWEndpoint

    /// Every list of services as they come and go, until the task ends.
    static func watch(_ type: String) -> AsyncStream<[TVService]> {
        AsyncStream { stream in
            let browser = NWBrowser(for: .bonjourWithTXTRecord(type: type, domain: nil), using: .tcp)
            browser.browseResultsChangedHandler = { results, _ in
                stream.yield(results.compactMap { result in
                    guard case .service(let service, _, _, _) = result.endpoint else { return nil }
                    var text: NWTXTRecord?
                    if case .bonjour(let record) = result.metadata { text = record }
                    return TVService(id: text?["id"] ?? service, name: TVPairing.cleanName(text?["name"] ?? service), endpoint: result.endpoint)
                }.sorted { $0.name < $1.name })
            }
            browser.stateUpdateHandler = { if case .failed = $0 { stream.finish() } }
            stream.onTermination = { _ in browser.cancel() }
            browser.start(queue: DispatchQueue(label: "com.animecompanion.tv.browser"))
        }
    }
    /// The first ones that fit, or none when the time is up.
    static func find(_ type: String, within seconds: Double, where fits: @escaping @Sendable (TVService) -> Bool) async -> [TVService] {
        await withTaskGroup(of: [TVService].self) { group in
            group.addTask {
                for await list in watch(type) { let found = list.filter(fits); if !found.isEmpty { return found } }
                return []
            }
            group.addTask { try? await Task.sleep(for: .seconds(seconds)); return [] }
            let first = await group.next() ?? []
            group.cancelAll()
            return first
        }
    }
}
