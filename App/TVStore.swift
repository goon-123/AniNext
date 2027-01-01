import SwiftUI
import Network
import Security
import AnimeCore

private struct SavedTV: Codable {
    var pairing: TVPairing
    /// The certificate of the TV's remote service, once "opens by itself" is set up.
    var remote: Data?
}
private enum TVKeychain {
    private static let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "com.animecompanion.tv", kSecAttrAccount as String: "pairing"]
    static func load() -> SavedTV? {
        var request = query; request[kSecReturnData as String] = true
        var result: CFTypeRef?
        guard SecItemCopyMatching(request as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return try? JSONDecoder().decode(SavedTV.self, from: data)
    }
    static func save(_ tv: SavedTV?) throws {
        let removed = SecItemDelete(query as CFDictionary)
        guard removed == errSecSuccess || removed == errSecItemNotFound else { throw TVError.identity }
        guard let tv else { return }
        var request = query; request[kSecValueData as String] = try JSONEncoder().encode(tv)
        request[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        guard SecItemAdd(request as CFDictionary, nil) == errSecSuccess else { throw TVError.identity }
    }
}

/// The video on the TV. A store of its own: it changes every few seconds, and few pages show it.
@MainActor
final class TVNow: ObservableObject {
    @Published fileprivate(set) var playing: TVPlaying?
    /// Why the last video doesn't play.
    @Published var problem: String?
    #if DEBUG
    func preview(_ playing: TVPlaying?) { self.playing = playing }
    #endif
}

/// The TV streams can go to: pairing, opening its app, and its connection.
@MainActor
final class TVStore: ObservableObject {
    @Published private(set) var tv: TVPairing?
    /// Whether AniNext can open AniNext TV by itself.
    @Published private(set) var opensItself = false
    /// Streams open on the TV instead of in the video player on this device.
    @Published var isOn: Bool { didSet { defaults.set(isOn, forKey: Self.onKey) } }
    /// A TV whose code was scanned, waiting for a yes.
    @Published var offered: TVPairing?
    @Published private(set) var connecting = false
    /// The language to hear when a video on the TV has it, or empty for the one heard there last.
    @Published var audio: String { didSet { defaults.set(audio, forKey: Self.audioKey) } }
    static let audioLanguages = ["en", "ja", "es", "pt", "fr", "de", "it", "ru", "hi", "ar", "ko", "zh"]

    /// Where a video stopped. True when it was this device's, so the TV can forget it.
    var collect: ((TVResult) -> Bool)?
    /// The TV couldn't play a video: its request and what was wrong.
    var failed: ((UUID, String) -> Void)?

    private static let onKey = "playback.onTV", audioKey = "playback.tvAudio"
    private let lifetime = AppDataSession()
    private let defaults: UserDefaults
    private let keeps: Bool
    private var remote: Data?
    private var line: TVLine?
    private var reader: Task<Void, Never>?
    private var pairing: TVRemotePairing?
    private var answers: [String: CheckedContinuation<String, Never>] = [:]
    let now = TVNow()
    /// The TV's own remote control, as with the one that came with it.
    let keys = TVKeys()
    /// A video starts on the TV: the moment for the remote.
    var started: (() -> Void)?

    /// `tv` is for previews and tests, which don't touch the Keychain.
    init(defaults: UserDefaults = .standard, tv: TVPairing? = nil, keeps: Bool = true) {
        self.defaults = defaults; self.keeps = keeps
        isOn = defaults.object(forKey: Self.onKey) as? Bool ?? false
        audio = defaults.string(forKey: Self.audioKey) ?? "en"
        #if DEBUG
        if !keeps, tv != nil, ProcessInfo.processInfo.arguments.contains("--ui-tv-remote-preview") {
            self.tv = tv; opensItself = true; keys.preview(); return
        }
        #endif
        if keeps, let saved = TVKeychain.load() { self.tv = saved.pairing; remote = saved.remote; opensItself = saved.remote != nil }
        else { self.tv = tv }
    }
    /// The TV streams go to now, or nil while they stay on this device.
    var target: TVPairing? { isOn ? tv : nil }

    // MARK: Pairing

    /// Checks the code with the TV and keeps it. The first time, iOS asks about the local network meanwhile.
    func pair(_ found: TVPairing, at endpoint: NWEndpoint? = nil, patience: Double = 45) async throws {
        connecting = true; defer { connecting = false }
        let end = Date(timeIntervalSinceNow: patience)
        while true {
            do {
                let (line, hello, host) = try await TVLine.open(endpoint ?? Self.endpoint(found), secret: found.secret, name: found.name, within: 5)
                let id = hello.id ?? found.id
                var kept = TVPairing(id: id, name: TVPairing.cleanName(hello.name ?? found.name), host: host ?? found.host, port: found.port, secret: found.secret)
                // A TV that was paired before keeps "opens by itself".
                if id != tv?.id { remote = nil }
                if kept.host.isEmpty { kept.host = found.host }
                try keep(kept)
                isOn = true
                listen(to: line, hello: hello)
                return
            } catch let error as TVError {
                if case .unreachable = error, Date() < end { try await Task.sleep(for: .seconds(1)); continue }
                throw error
            }
        }
    }
    func forget() {
        hangUp(); cancelRemoteSetup(); keys.close()
        remote = nil; isOn = false
        try? keep(nil)
        if keeps { TVRemoteIdentity.remove() }
    }
    private func keep(_ pairing: TVPairing?) throws {
        if keeps {
            try lifetime.check()
            try TVKeychain.save(pairing.map { SavedTV(pairing: $0, remote: remote) })
        }
        tv = pairing; opensItself = pairing != nil && remote != nil
    }

    // MARK: Opening the TV app

    func showRemoteCode() async throws {
        guard let tv else { return }
        connecting = true; defer { connecting = false }
        cancelRemoteSetup()
        pairing = try await TVRemotePairing.start(host: tv.host, name: tv.name)
    }
    func finishRemote(code: String) async throws {
        guard let tv, let pairing else { throw TVError.remoteCode }
        connecting = true; defer { connecting = false }
        remote = try await pairing.finish(code: code)
        self.pairing = nil
        try keep(tv)
    }
    func cancelRemoteSetup() { pairing?.cancel(); pairing = nil }

    /// At its last address, or wherever a TV with the same certificate is now.
    private func openApp(on tv: TVPairing) async throws {
        guard let remote else { throw TVError.closed(tv.name) }
        do { try await TVRemote.openApp(.hostPort(host: .init(tv.host), port: .init(integerLiteral: AndroidTVRemote.remotePort)), pin: remote, name: tv.name) }
        catch let first as TVError where first != .noAppLinks {
            for service in await TVService.find(AndroidTVRemote.service, within: 2, where: { _ in true }) {
                do { try await TVRemote.openApp(service.endpoint, pin: remote, name: tv.name); return }
                catch is CancellationError { throw CancellationError() } catch { continue }
            }
            throw first
        }
    }

    /// Turns the TV on and opens its app, with nothing to play.
    func wake() async throws {
        guard let tv else { return }
        connecting = true; defer { connecting = false }
        try await openApp(on: tv)
    }

    // MARK: Remote control

    func openKeys() {
        guard let tv, let remote else { return }
        keys.open(host: tv.host, pin: remote, name: tv.name)
    }
    func press(_ key: AndroidTVRemote.Key, _ press: AndroidTVRemote.Press = .short) { openKeys(); keys.send(AndroidTVRemote.press(key, press)) }
    func type(_ text: String) { openKeys(); keys.type(text) }
    /// From wherever the TV is.
    func openOnTV() { press(.wake); keys.send(AndroidTVRemote.open(link: AndroidTVRemote.openLink)) }

    // MARK: Playing

    /// Says what the remote asks for, and shows it before the TV confirms it.
    func control(_ order: TVControl) {
        if var playing = now.playing {
            playing.take(order)
            now.playing = playing
        }
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("--ui-tv-preview") { return }
        #endif
        Task {
            if line == nil, let tv { _ = try? await connect(tv) }
            try? await line?.send(order)
        }
    }
    func play(_ request: TVPlayRequest) async throws {
        guard let tv else { throw TVError.unreachable(L("The TV")) }
        connecting = true; defer { connecting = false }
        do {
            if let answer = try? await ask(request), answer != "closed" { return try check(answer) }
            _ = try await connect(tv)
            let answer = try await ask(request)
            if answer != "closed" { return try check(answer) }
        } catch let error as TVError {
            // Not running, or not reachable: the TV itself may still be there.
            guard case .unreachable = error, remote != nil else { throw error }
        }
        hangUp()
        try await openApp(on: tv)
        let end = Date(timeIntervalSinceNow: 25)
        while Date() < end {
            try await Task.sleep(for: .milliseconds(800))
            do {
                guard try await connect(tv).visible != false else { continue }
                let answer = try await ask(request)
                if answer != "closed" { return try check(answer) }
            } catch let error as TVError { guard case .unreachable = error else { throw error } }
        }
        throw TVError.closed(tv.name)
    }
    private func check(_ answer: String) throws { if answer != "accepted" { throw TVError.refused } }

    /// Sends the request and waits for the TV's word on it.
    private func ask(_ request: TVPlayRequest) async throws -> String {
        guard let line, let tv else { throw TVError.unreachable(self.tv?.name ?? L("The TV")) }
        let id = request.id.uuidString
        do { try await line.send(request) } catch { hangUp(); throw TVError.unreachable(tv.name) }
        let limit = Task { try await Task.sleep(for: .seconds(8)); self.answer(id, "") }
        defer { limit.cancel() }
        let answer = await withCheckedContinuation { continuation in
            // Already gone while the request was on its way.
            if self.line == nil { continuation.resume(returning: "") } else { answers[id] = continuation }
        }
        if answer.isEmpty { hangUp(); throw TVError.unreachable(tv.name) }
        if answer == "accepted" {
            now.problem = nil
            // An older AniNext TV doesn't tell the title itself.
            if now.playing?.id != id { now.playing = TVPlaying(id: id, title: request.title, detail: request.detail, position: request.position) }
            started?()
        }
        return answer
    }
    private func answer(_ id: String, _ text: String) { answers.removeValue(forKey: id)?.resume(returning: text) }

    // MARK: Connection

    /// Collects what was watched on the TV, if it can be reached. Says nothing when it can't.
    func refresh() async {
        guard let tv, line == nil, !connecting else { return }
        _ = try? await connect(tv)
    }
    func hangUp() {
        reader?.cancel(); reader = nil
        line?.close(); line = nil
        if now.playing != nil { now.playing = nil }
        let waiting = answers; answers = [:]
        waiting.values.forEach { $0.resume(returning: "") }
    }
    private static func endpoint(_ tv: TVPairing) -> NWEndpoint { .hostPort(host: .init(tv.host), port: .init(rawValue: tv.port) ?? .init(integerLiteral: TVPairing.port)) }

    @discardableResult private func connect(_ tv: TVPairing) async throws -> TVMessage {
        hangUp()
        do {
            let (line, hello, _) = try await TVLine.open(Self.endpoint(tv), secret: tv.secret, name: tv.name, within: 3)
            // Another TV may have this address now.
            if hello.id == nil || hello.id == tv.id { listen(to: line, hello: hello); return hello }
            line.close()
        } catch let error as TVError {
            guard case .unreachable = error else { throw error }
        }
        // The router may have given it another address.
        let id = tv.id
        guard let service = await TVService.find(TVPairing.service, within: 2, where: { $0.id == id }).first else {
            try Task.checkCancellation(); throw TVError.unreachable(tv.name)
        }
        let (line, hello, host) = try await TVLine.open(service.endpoint, secret: tv.secret, name: tv.name, within: 3)
        if let host, host != tv.host { var moved = tv; moved.host = host; try? keep(moved) }
        listen(to: line, hello: hello)
        return hello
    }
    private func listen(to line: TVLine, hello: TVMessage) {
        hangUp()
        self.line = line
        take(hello, from: line)
        reader = Task { [weak self] in
            while let message = try? await line.next() {
                guard !Task.isCancelled, let self, self.line === line else { return }
                self.take(message, from: line)
            }
            guard !Task.isCancelled, let self, self.line === line else { return }
            self.hangUp()
        }
    }
    private func take(_ message: TVMessage, from line: TVLine) {
        for result in message.results ?? [] where collect?(result) == true { Task { try? await line.send(TVCollected(result)) } }
        switch message.type {
        case "accepted", "closed", "refused": if let id = message.id { answer(id, message.type) }
        case "hello", "now": if let on = message.on.flatMap({ TVPlaying($0) }) { now.playing = on }
        case "state":
            if var playing = now.playing, playing.id == message.id {
                if ["stopped", "ended", "error"].contains(message.state) { now.playing = nil }
                else { playing.take(state: message.state, position: message.on?.position, duration: message.on?.duration); now.playing = playing }
            }
            if message.state == "error", let error = message.error, let id = message.id.flatMap(UUID.init(uuidString:)) { failed?(id, error) }
        default: break
        }
    }
}
