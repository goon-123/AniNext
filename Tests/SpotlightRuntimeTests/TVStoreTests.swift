import XCTest
import Network
import AnimeCore
@testable import AnimeCompanion

/// AniNext against a TV written for the test, over a real connection on this Mac.
final class TVStoreTests: XCTestCase {
    private let secret = Data(1...10)
    private func stream() throws -> StremioStream {
        try JSONDecoder().decode(StremioStream.self, from: Data(#"{"url":"https://video.example/a.mkv","behaviorHints":{"proxyHeaders":{"request":{"Referer":"https://site.example/"}}}}"#.utf8))
    }
    private func anime() throws -> Anime { try JSONDecoder().decode(Anime.self, from: Data(#"{"id":1,"title":{"romaji":"Made up"},"episodes":12}"#.utf8)) }
    @MainActor private func playback(_ port: UInt16, secret: Data? = nil) throws -> (PlaybackStore, UserDefaults) {
        let suite = "com.animecompanion.tv-tests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        let tv = TVStore(defaults: defaults, tv: TVPairing(id: "tv", name: "Test TV", host: "127.0.0.1", port: port, secret: secret ?? self.secret), keeps: false)
        tv.isOn = true
        return (PlaybackStore(defaults: defaults, tv: tv), defaults)
    }
    private func wait(_ seconds: Double = 5, for what: String, _ done: @MainActor () -> Bool) async throws {
        let end = Date(timeIntervalSinceNow: seconds)
        while await !done() { if Date() > end { return XCTFail("No " + what) }; try await Task.sleep(for: .milliseconds(30)) }
    }

    @MainActor func testPlaysOnTheTVAndBringsBackWhatWasWatched() async throws {
        let tv = FakeTV(secret: secret); defer { tv.stop() }
        let (playback, defaults) = try playback(try await tv.start())
        playback.autoMarkEpisodes = true
        XCTAssertEqual(playback.destination, "Test TV")
        var watched: [PlaybackEpisode] = []
        let watching = playback.watchedOnTV.sink { watched.append($0) }; defer { watching.cancel() }
        await playback.play(stream: try stream(), anime: try anime(), episode: 9, subtitle: nil, restart: false)
        XCTAssertFalse(playback.openingPlayer)
        let request = try XCTUnwrap(tv.messages.first { $0["type"] as? String == "play" }), id = try XCTUnwrap(request["id"] as? String)
        XCTAssertEqual(request["url"] as? String, "https://video.example/a.mkv"); XCTAssertEqual(request["headers"] as? [String: String], ["Referer": "https://site.example/"])
        XCTAssertEqual(request["audio"] as? String, "en", "English, until another language is chosen")
        XCTAssertNil(defaults.data(forKey: "playback.pending"), "No player on this device was opened")

        tv.send(["type": "results", "results": [["id": id, "position": 700, "duration": 1440, "played": 690, "age": 1, "revision": 3], ["id": "another phone's", "position": 1, "played": 1, "age": 1, "revision": 1]]])
        try await wait(for: "progress") { playback.saved(animeID: 1, episode: 9)?.position == 700 }
        try await wait(for: "answer") { tv.messages.contains { $0["type"] as? String == "collected" } }
        XCTAssertEqual(tv.messages.filter { $0["type"] as? String == "collected" }.compactMap { $0["id"] as? String }, [id], "What another phone played is left for it")
        XCTAssertTrue(watched.isEmpty)

        tv.send(["type": "results", "results": [["id": id, "position": 1430, "duration": 1440, "played": 1400, "age": 0, "revision": 9]]])
        try await wait(for: "watched episode") { watched == [PlaybackEpisode(animeID: 1, episode: 9)] }
        XCTAssertEqual(PlaybackStore(defaults: defaults, tv: TVStore(defaults: defaults, keeps: false)).saved(animeID: 1, episode: 9)?.finished, true)
    }
    @MainActor func testCollectsLaterWhatTheTVKept() async throws {
        let tv = FakeTV(secret: secret); defer { tv.stop() }
        let (playback, _) = try playback(try await tv.start())
        await playback.play(stream: try stream(), anime: try anime(), episode: 9, subtitle: nil, restart: false)
        let id = try XCTUnwrap(tv.messages.first { $0["type"] as? String == "play" }?["id"] as? String)
        playback.setActive(false)
        tv.kept = [["id": id, "position": 300, "duration": 1440, "played": 300, "age": 1, "revision": 2]]
        playback.setActive(true)
        try await wait(for: "progress") { playback.saved(animeID: 1, episode: 9)?.position == 300 }
    }
    @MainActor func testSaysWhyNothingPlays() async throws {
        let tv = FakeTV(secret: secret); defer { tv.stop() }
        let port = try await tv.start()
        let (wrong, _) = try playback(port, secret: Data(count: 10))
        await wrong.play(stream: try stream(), anime: try anime(), episode: 9, subtitle: nil, restart: false)
        XCTAssertEqual(wrong.playerMessage, TVError.code("Test TV").localizedDescription)
        XCTAssertTrue(tv.messages.isEmpty, "Nothing private is sent to a TV that doesn't know the code")
        let (right, _) = try playback(port)
        tv.answer = "refused"
        await right.play(stream: try stream(), anime: try anime(), episode: 9, subtitle: nil, restart: false)
        XCTAssertEqual(right.playerMessage, TVError.refused.localizedDescription)
        tv.answer = "closed"
        await right.play(stream: try stream(), anime: try anime(), episode: 9, subtitle: nil, restart: false)
        XCTAssertEqual(right.playerMessage, TVError.closed("Test TV").localizedDescription)
        tv.answer = "accepted"
        await right.play(stream: try stream(), anime: try anime(), episode: 9, subtitle: nil, restart: false)
        let id = try XCTUnwrap(tv.messages.last { $0["type"] as? String == "play" }?["id"] as? String)
        tv.send(["type": "state", "id": id, "state": "error", "position": 0, "error": "format"])
        try await wait(for: "the TV's problem") { right.playerMessage?.contains("H.264") == true }
    }
    @MainActor func testTheRemoteFollowsAndSteersTheVideo() async throws {
        let tv = FakeTV(secret: secret); defer { tv.stop() }
        let (playback, _) = try playback(try await tv.start())
        let now = playback.tv.now
        var started = 0
        playback.tv.started = { started += 1 }
        await playback.play(stream: try stream(), anime: try anime(), episode: 9, subtitle: nil, restart: false)
        let id = try XCTUnwrap(tv.messages.last { $0["type"] as? String == "play" }?["id"] as? String)
        XCTAssertEqual(started, 1); XCTAssertEqual(now.playing?.title, "Made up", "Also with an older AniNext TV, which doesn't tell it")
        let on: [String: Any] = ["type": "now", "id": id, "title": "Made up", "detail": "Episode 9", "state": "playing", "position": 10, "duration": 1440,
                                 "chapters": [["title": "Opening", "start": 28], ["title": "Episode", "start": 118]]]
        tv.send(on)
        try await wait(for: "chapters") { now.playing?.chapters.count == 2 }
        playback.tv.control(.seek(118)); XCTAssertEqual(now.playing?.chapter(at: now.playing?.position(at: Date()) ?? 0), 1)
        playback.tv.control(.pause); XCTAssertEqual(now.playing?.isPlaying, false)
        try await wait(for: "both wishes") { tv.messages.filter { $0["type"] as? String == "control" }.compactMap { $0["action"] as? String } == ["seek", "pause"] }
        XCTAssertEqual(tv.messages.first { $0["type"] as? String == "control" }?["position"] as? Double, 118)

        XCTAssertNil(now.playing?.speed, "This TV didn't say that it can")
        tv.send(on.merging(["speed": 1, "audio": [["id": "1", "language": "jpn", "selected": true], ["id": "2", "language": "eng"]]]) { $1 })
        try await wait(for: "tracks") { now.playing?.audio.count == 2 }
        playback.tv.control(.speed(1.5)); playback.tv.control(.audio("2"))
        XCTAssertEqual(now.playing?.speed, 1.5); XCTAssertEqual(now.playing?.audio.map(\.selected), [false, true])
        try await wait(for: "the track") { tv.messages.contains { $0["track"] as? String == "2" } }
        XCTAssertTrue(tv.messages.contains { $0["speed"] as? Double == 1.5 })

        // The phone sleeps meanwhile and asks again.
        playback.setActive(false); XCTAssertNil(now.playing)
        tv.on = on
        playback.setActive(true)
        try await wait(for: "the video that is on") { now.playing?.chapters.count == 2 }
        tv.send(["type": "state", "id": id, "state": "stopped", "position": 200, "duration": 1440])
        try await wait(for: "the end") { now.playing == nil }
    }
    @MainActor func testOffersToTurnTheTVOnOnce() async throws {
        let tv = FakeTV(secret: secret); defer { tv.stop() }
        let (playback, _) = try playback(try await tv.start())
        var offers = 0
        playback.offerTVSetup = { offers += 1 }
        tv.answer = "refused"
        await playback.play(stream: try stream(), anime: try anime(), episode: 9, subtitle: nil, restart: false); XCTAssertEqual(offers, 0)
        tv.answer = "closed"
        for _ in 0..<2 { await playback.play(stream: try stream(), anime: try anime(), episode: 9, subtitle: nil, restart: false) }
        XCTAssertEqual(offers, 1)
    }
    @MainActor func testPairingKeepsTheAddressThatAnswered() async throws {
        let tv = FakeTV(secret: secret); defer { tv.stop() }
        let port = try await tv.start()
        let (playback, _) = try playback(1)
        playback.tv.forget(); XCTAssertNil(playback.tv.tv); XCTAssertFalse(playback.tv.isOn)
        try await playback.tv.pair(TVPairing(id: "x", name: "?", host: "127.0.0.1", port: port, secret: secret), patience: 5)
        XCTAssertEqual(playback.tv.tv, TVPairing(id: "tv", name: "Fake TV", host: "127.0.0.1", port: port, secret: secret))
        XCTAssertTrue(playback.tv.isOn)
    }
    /// The key and certificate are made, kept and found again on a real Keychain.
    func testMakesAKeyForTheTVsRemoteService() throws {
        TVRemoteIdentity.remove(); defer { TVRemoteIdentity.remove() }
        XCTAssertThrowsError(try TVRemoteIdentity.load(create: false))
        let made = try TVRemoteIdentity.load(create: true), found = try TVRemoteIdentity.load(create: false)
        XCTAssertEqual(made.key.modulus.count, 256); XCTAssertEqual(found.key.modulus, made.key.modulus); XCTAssertEqual(found.key.exponent, Data([1, 0, 1]))
    }
}

/// The TV's half of the connection.
private final class FakeTV: @unchecked Sendable {
    private let queue = DispatchQueue(label: "fake-tv"), secret: Data
    private var listener: NWListener?, connection: NWConnection?, channel: TVSecureChannel?
    private var heard: [[String: Any]] = [], keeps: [[String: Any]] = [], shows: [String: Any]?, says = "accepted"
    init(secret: Data) { self.secret = secret }
    var messages: [[String: Any]] { queue.sync { heard } }
    var kept: [[String: Any]] { get { queue.sync { keeps } } set { queue.sync { keeps = newValue } } }
    /// What it says is on, in its greeting.
    var on: [String: Any]? { get { queue.sync { shows } } set { queue.sync { shows = newValue } } }
    var answer: String { get { queue.sync { says } } set { queue.sync { says = newValue } } }

    func start() async throws -> UInt16 {
        let listener = try NWListener(using: .tcp, on: .any)
        self.listener = listener
        listener.newConnectionHandler = { [weak self] connection in
            guard let self else { return }
            self.connection = connection; connection.start(queue: self.queue)
            connection.receive(minimumIncompleteLength: 36, maximumLength: 36) { data, _, _, _ in
                guard let data, data.count == 36 else { return }
                let own = TVSecureChannel.nonce()
                self.channel = TVSecureChannel(secret: self.secret, clientNonce: Data(data.suffix(32)), serverNonce: own, client: false)
                connection.send(content: TVSecureChannel.magic + own, completion: .idempotent)
                self.write(["type": "hello", "id": "tv", "name": "Fake TV", "protocol": 1, "visible": true, "results": self.keeps, "now": self.shows ?? NSNull()])
                self.read(connection)
            }
        }
        return try await withCheckedThrowingContinuation { continuation in
            listener.stateUpdateHandler = { state in
                switch state {
                case .ready: listener.stateUpdateHandler = nil; continuation.resume(returning: listener.port!.rawValue)
                case .failed(let error): listener.stateUpdateHandler = nil; continuation.resume(throwing: error)
                default: break
                }
            }
            listener.start(queue: queue)
        }
    }
    private func read(_ connection: NWConnection) {
        connection.receive(minimumIncompleteLength: 4, maximumLength: 4) { [weak self] header, _, _, _ in
            guard let size = header.flatMap(TVSecureChannel.length) else { return }
            connection.receive(minimumIncompleteLength: size, maximumLength: size) { sealed, _, _, _ in
                guard let self, let sealed, let data = try? self.channel?.open(sealed), let message = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { connection.cancel(); return }
                self.heard.append(message)
                if message["type"] as? String == "play" { self.write(["type": self.says, "id": message["id"] ?? ""]) }
                self.read(connection)
            }
        }
    }
    private func write(_ message: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: message), let frame = try? channel?.frame(data) else { return }
        connection?.send(content: frame, completion: .idempotent)
    }
    func send(_ message: [String: Any]) { queue.sync { write(message) } }
    func stop() { queue.sync { connection?.cancel(); listener?.cancel() } }
}
