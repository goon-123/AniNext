import XCTest
@testable import AnimeCore

/// Made-up addresses, codes and keys. The encrypted values are the same as in
/// AndroidTV's SecureChannelTest, worked out by a third implementation.
final class TVLinkTests: XCTestCase {
    private func hex(_ text: String) -> Data {
        let digits = Array(text)
        return Data(stride(from: 0, to: digits.count, by: 2).map { UInt8(String(digits[$0...$0 + 1]), radix: 16)! })
    }
    private let secret = Data(1...10)
    private func stream(_ object: [String: Any]) throws -> StremioStream {
        try JSONDecoder().decode(StremioStream.self, from: JSONSerialization.data(withJSONObject: object))
    }

    // MARK: Pairing

    func testQRCodeGivesTheTV() throws {
        let link = URL(string: "animecompanion://tv?v=1&id=abc-1&name=Living%20Room&host=192.168.1.40&port=47833&secret=AEBAGBAFAYDQQCIK")!
        XCTAssertEqual(TVPairing(url: link), TVPairing(id: "abc-1", name: "Living Room", host: "192.168.1.40", port: 47833, secret: secret))
        XCTAssertEqual(TVPairing.secret(code: "aeba-gbaf aydq-qcik"), secret)
        XCTAssertNil(TVPairing.secret(code: "AEBA-GBAF-AYDQ-QCI")); XCTAssertNil(TVPairing.secret(code: "AEBA-GBAF-AYDQ-QCI1"))
    }
    func testLinksThatCouldSendStreamsElsewhereAreRefused() {
        func link(host: String = "192.168.1.40", more: String = "") -> URL {
            URL(string: "animecompanion://tv?v=1&id=a&name=TV&host=\(host)&port=47833&secret=AEBAGBAFAYDQQCIK" + more)!
        }
        XCTAssertNotNil(TVPairing(url: link()))
        for host in ["8.8.8.8", "tv.example", "192.168.1", "192.168.1.400", "172.32.0.1", "127.0.0.1", "192.168.+1.1"] {
            XCTAssertNil(TVPairing(url: link(host: host)), host)
        }
        XCTAssertNil(TVPairing(url: link(more: "&host=10.0.0.1")), "Said twice")
        XCTAssertNil(TVPairing(url: URL(string: "animecompanion://playback/success?request-id=1")!))
        XCTAssertFalse(TVPairing.isPairing(URL(string: "animecompanion://playback/success")!))
    }

    // MARK: Playing

    func testRequestCarriesHeadersSubtitlesAndPlace() throws {
        let video = try stream(["url": "https://video.example/a.mkv?t=a+b%2F", "behaviorHints": ["filename": "Show 09.mkv", "proxyHeaders": ["request": ["Referer": "https://site.example/"]]],
                                "subtitles": [["lang": "English", "url": "https://video.example/en.srt"], ["lang": "Spanish", "url": "https://video.example/es.srt"], ["url": "nonsense"]]])
        XCTAssertNotNil(video.unavailableReason); XCTAssertNil(video.unavailableReason(onTV: true), "The TV sends the headers itself")
        let request = try TVPlayRequest(id: UUID(), stream: video, title: "Show", detail: "Episode 9", position: 125.5, subtitle: URL(string: "https://video.example/es.srt"))
        XCTAssertEqual(request.url, "https://video.example/a.mkv?t=a+b%2F"); XCTAssertEqual(request.headers, ["Referer": "https://site.example/"])
        XCTAssertEqual(request.subtitles.map(\.selected), [false, true])
        let sent = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(request)) as? [String: Any])
        XCTAssertEqual(sent["type"] as? String, "play"); XCTAssertEqual(sent["position"] as? Double, 125.5); XCTAssertEqual(sent["detail"] as? String, "Episode 9")
        let other = try TVPlayRequest(id: UUID(), stream: video, title: "Show", position: .nan, subtitle: URL(string: "https://other.example/en.srt"))
        XCTAssertEqual(other.position, 0); XCTAssertEqual(other.subtitles.map(\.selected), [true, false, false])
    }
    func testTorrentsAndWebPagesStillCantPlay() throws {
        for object in [["infoHash": "aa"], ["externalUrl": "https://site.example"], ["url": "magnet:?xt=urn"]] {
            let video = try stream(object)
            XCTAssertNotNil(video.unavailableReason(onTV: true)); XCTAssertThrowsError(try TVPlayRequest(id: UUID(), stream: video, title: "Show"))
        }
    }
    func testProxyStreamsAreOfferedOnlyForTheTV() throws {
        let video = try stream(["url": "https://video.example/a.mkv", "behaviorHints": ["proxyHeaders": ["request": ["Referer": "x"]]]])
        let source = AddonStreamSource(id: .init(addonID: UUID(), index: 0), addonName: "Fixture", stream: video)
        XCTAssertNotNil(StreamPick(source: source, index: 0).problem); XCTAssertNil(StreamPick(source: source, index: 0, onTV: true).problem)
    }

    // MARK: Progress

    func testProgressFromTheTVFollowsTheSameRulesAsAPlayer() throws {
        let now = Date(timeIntervalSince1970: 100_000)
        let pending = PendingPlayback(episode: .init(animeID: 1, episode: 9), title: "Show", createdAt: now.addingTimeInterval(-3000), startPosition: 0)
        func result(_ position: Double, _ duration: Double?, played: Double, age: Double = 60) -> TVResult {
            TVResult(id: "a", position: position, duration: duration, played: played, age: age, revision: 1)
        }
        func progress(_ result: TVResult, saved: PlaybackProgress? = nil, autoMark: Bool = true) -> PlaybackProgress? {
            result.progress(for: pending, saved: saved, autoMark: autoMark, threshold: 90, now: now)
        }
        XCTAssertEqual(progress(result(1400, 1440, played: 1380))?.finished, true)
        XCTAssertEqual(progress(result(1400, 1440, played: 1380), autoMark: false)?.finished, false)
        let half = try XCTUnwrap(progress(result(700, 1440, played: 690)))
        XCTAssertEqual(half.position, 700); XCTAssertFalse(half.finished); XCTAssertEqual(half.updatedAt, now.addingTimeInterval(-60))
        XCTAssertEqual(progress(result(1440, 1440, played: 5))?.finished, false, "Skipping to the end isn't watching")
        XCTAssertEqual(progress(result(30, 30, played: 30))?.finished, false, "A service's short \"not ready yet\" clip isn't an episode")
        let newer = PlaybackProgress(position: 900, duration: 1440, finished: false, updatedAt: now.addingTimeInterval(-10))
        XCTAssertNil(progress(result(700, 1440, played: 690), saved: newer), "What was watched since on this device stays")
        XCTAssertNil(progress(result(.infinity, 1440, played: 1))); XCTAssertNil(progress(result(-1, 1440, played: 1))); XCTAssertNil(progress(result(1, .nan, played: 1)))
    }
    func testReadsTheTVsMessages() throws {
        let hello = try JSONDecoder().decode(TVMessage.self, from: Data(#"{"type":"hello","id":"t","name":"TV","visible":false,"protocol":1,"later":{},"results":[{"id":"a","position":1.5,"duration":null,"played":2,"age":3,"revision":4}]}"#.utf8))
        XCTAssertNil(hello.on)
        XCTAssertEqual(hello.results, [TVResult(id: "a", position: 1.5, duration: nil, played: 2, age: 3, revision: 4)]); XCTAssertEqual(hello.visible, false)
    }

    func testFollowsTheVideoOnTheTV() throws {
        func message(_ text: String) throws -> TVMessage { try JSONDecoder().decode(TVMessage.self, from: Data(text.utf8)) }
        let start = Date(timeIntervalSince1970: 1_000)
        let on = #"{"type":"now","id":"a","title":"Show","detail":null,"chapters":[{"title":"Episode","start":118},{"title":"Opening","start":28.5},{"title":null,"start":1324}],"state":"playing","position":30,"duration":1440}"#
        var playing = try XCTUnwrap(TVPlaying(try XCTUnwrap(try message(on).on), now: start))
        XCTAssertEqual(playing.chapters.map(\.start), [28.5, 118, 1324]); XCTAssertEqual(playing.end(of: 2), 1440)
        XCTAssertEqual(playing.position(at: start.addingTimeInterval(4)), 34, "It goes on between two messages")
        XCTAssertEqual(playing.position(at: start.addingTimeInterval(9_000)), 1440)
        XCTAssertNil(playing.chapter(at: 5)); XCTAssertEqual(playing.chapter(at: 118), 1); XCTAssertEqual(playing.chapter(at: 1400), 2)
        XCTAssertEqual(playing.before(200), 118); XCTAssertEqual(playing.before(119), 28.5); XCTAssertEqual(playing.before(10), 0)
        XCTAssertEqual(playing.after(118), 1324); XCTAssertNil(playing.after(1400))
        playing.take(state: "paused", position: nil, duration: nil, now: start.addingTimeInterval(10))
        XCTAssertEqual(playing.position(at: start.addingTimeInterval(60)), 40)
        let state = try message(#"{"type":"state","id":"a","state":"playing","position":50,"duration":null,"error":null}"#)
        playing.take(state: state.state, position: state.on?.position, duration: state.on?.duration, now: start)
        XCTAssertEqual(playing.position(at: start), 50); XCTAssertEqual(playing.duration, 1440)
        let greeting = try message(#"{"type":"hello","id":"t","now":\#(on)}"#)
        XCTAssertEqual(greeting.on?.id, "a"); XCTAssertEqual(greeting.id, "t")
        XCTAssertNil(try message(#"{"type":"hello","id":"t","now":null}"#).on)
    }
    func testTellsTheTVWhatTheRemoteWants() throws {
        func fields(_ order: TVControl) throws -> NSDictionary? { try JSONSerialization.jsonObject(with: JSONEncoder().encode(order)) as? NSDictionary }
        XCTAssertEqual(try fields(.pause), ["type": "control", "action": "pause"])
        XCTAssertEqual(try fields(.seek(118)), ["type": "control", "action": "seek", "position": 118])
        XCTAssertEqual(TVControl.seek(-4), .seek(0)); XCTAssertEqual(TVControl.seek(.nan), .seek(0))
    }

    func testSpeedSoundAndSubtitles() throws {
        let said = #"{"type":"now","id":"a","title":"Show","state":"playing","position":10,"duration":100,"speed":1,"player":"vlc","audio":[{"id":"1","language":"jpn","channels":2,"selected":true},{"id":"2","language":"eng","name":"Dub","channels":6}],"text":[{"id":"3","language":"eng","name":"English"},{"id":"4","language":null,"name":null,"selected":true}]}"#
        let start = Date(timeIntervalSince1970: 0), message = try JSONDecoder().decode(TVMessage.self, from: Data(said.utf8))
        var on = try XCTUnwrap(message.on.flatMap { TVPlaying($0, now: start) })
        XCTAssertTrue(on.usesVLC); XCTAssertEqual(on.speed, 1); XCTAssertEqual(on.audio.map(\.selected), [true, false])
        let english = Locale(identifier: "en")
        XCTAssertEqual(on.audio.enumerated().map { $1.title(number: $0 + 1, in: english) }, ["Japanese", "English · Dub · 5.1"])
        XCTAssertEqual(on.subtitles.enumerated().map { $1.title(number: $0 + 1, in: english) }, ["English", "Track 2"])
        on.take(.speed(2), now: start.addingTimeInterval(5)); XCTAssertEqual(on.position(at: start.addingTimeInterval(10)), 25, accuracy: 0.01)
        on.take(.audio("2")); XCTAssertEqual(on.audio.map(\.selected), [false, true])
        on.take(.subtitles(nil)); XCTAssertEqual(on.subtitles.map(\.selected), [false, false])
        func sent(_ order: TVControl) throws -> [String: String] {
            (try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(order)) as? [String: Any])).mapValues { "\($0)" }
        }
        XCTAssertEqual(try sent(.speed(1.5)), ["type": "control", "action": "speed", "speed": "1.5"]); XCTAssertEqual(try sent(.subtitles(nil)), ["type": "control", "action": "text"])
        XCTAssertEqual(TVControl.speed(9).speed, 5); XCTAssertEqual(TVControl.speed(0).speed, 0.25); XCTAssertEqual(TVControl.speed(1.1000000238).speed, 1.1); XCTAssertEqual(TVControl.speed(.nan).speed, 1)
        XCTAssertEqual(TVControl.usualSpeeds.map(TVControl.cleanSpeed), TVControl.usualSpeeds)
        XCTAssertEqual(try sent(.audio("2")), ["type": "control", "action": "audio", "track": "2"]); XCTAssertEqual(try sent(.player(vlc: true)), ["type": "control", "action": "player", "player": "vlc"])

        let older = #"{"type":"now","id":"a","title":"Show","state":"playing"}"#
        XCTAssertNil(try JSONDecoder().decode(TVMessage.self, from: Data(older.utf8)).on.flatMap { TVPlaying($0) }?.speed)
    }
    func testSaysWhichLanguageToPlay() throws {
        var request = try TVPlayRequest(id: UUID(), stream: try stream(["url": "https://video.example/a.mkv"]), title: "Show")
        XCTAssertNil(request.audio)
        request.prefer(audio: "en", device: "es"); XCTAssertEqual([request.audio, request.understands], ["en", "en"])
        request.prefer(audio: "ja", device: "es"); XCTAssertEqual([request.audio, request.understands], ["ja", "es"], "Somebody who wants Japanese still reads along")
        request.prefer(audio: "", device: "es"); XCTAssertEqual([request.audio, request.understands], [nil, nil])
    }

    // MARK: Android TV's remote service

    func testRemoteMessagesMatchTheProtocol() {
        XCTAssertEqual(AndroidTVRemote.pairingRequest(name: "AniNext"), hex("080210c80152140a0961747672656d6f74651207416e694e657874"))
        XCTAssertEqual(AndroidTVRemote.pairingOptions, hex("080210c801a201080a04080310061801"))
        XCTAssertEqual(AndroidTVRemote.pairingConfiguration, hex("080210c801f201080a04080310061001"))
        XCTAssertEqual(AndroidTVRemote.pairingSecret(Data(0..<32)), hex("080210c801c202220a20000102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f"))
        XCTAssertEqual(AndroidTVRemote.configuration(features: 639), hex("0a1c08a304121718012201312a0961747672656d6f74653205312e302e30"))
        XCTAssertEqual(AndroidTVRemote.active(features: 639), hex("120308a304")); XCTAssertEqual(AndroidTVRemote.pong(300), hex("4a0308ac02"))
        XCTAssertEqual(AndroidTVRemote.wake, hex("520508e0011003")); XCTAssertEqual(AndroidTVRemote.open(link: AndroidTVRemote.openLink), hex("d205120a10616e696e65787474763a2f2f6f70656e"))
    }
    /// As in the Apache-licensed `androidtvremote2`, whose text edit has this shape.
    func testRemotePressesKeysAndTypes() {
        XCTAssertEqual(AndroidTVRemote.press(.ok), hex("520408171003")); XCTAssertEqual(AndroidTVRemote.press(.ok, .down), hex("520408171001"))
        XCTAssertEqual(AndroidTVRemote.press(.mute), hex("520508a4011003"))
        XCTAssertEqual(AndroidTVRemote.configuration(features: 615, wanted: AndroidTVRemote.wantedByRemote), hex("0a1c08e704121718012201312a0961747672656d6f74653205312e302e30"))
        XCTAssertEqual(AndroidTVRemote.active(features: 3, wanted: AndroidTVRemote.wantedByRemote), hex("12020803"))
        XCTAssertEqual(AndroidTVRemote.type("hé", into: .init(app: 5, field: 2)), hex("aa0113080510021a0d08011209080210021a0368c3a9"))
        XCTAssertEqual(AndroidTVRemote.remoteStep(hex("a201080a02080512020802")), .field(.init(app: 5, field: 2)))
        XCTAssertEqual(AndroidTVRemote.remoteStep(hex("aa010408051002")), .field(.init(app: 5, field: 2)))
        XCTAssertEqual(AndroidTVRemote.remoteStep(hex("b2010412020807")), .field(.init(field: 7)))
        XCTAssertEqual(AndroidTVRemote.remoteStep(hex("9203063064380c4001")), .volume(level: 12, of: 100, muted: true))
    }
    func testReadsWhatTheRemoteServiceAnswers() {
        XCTAssertEqual(AndroidTVRemote.pairingStep(hex("080210c8015a040a025456")), .requestAccepted)
        XCTAssertEqual(AndroidTVRemote.pairingStep(hex("080210c801a201080a04080310061801")), .options)
        XCTAssertEqual(AndroidTVRemote.pairingStep(hex("080210c801fa0100")), .ready); XCTAssertEqual(AndroidTVRemote.pairingStep(hex("080210c801ca02030a0178")), .paired)
        XCTAssertEqual(AndroidTVRemote.pairingStep(hex("0802109203")), .refused); XCTAssertEqual(AndroidTVRemote.pairingStep(hex("ff")), .other)
        XCTAssertEqual(AndroidTVRemote.remoteStep(hex("0a0908ff0412040a025456")), .configure(features: 639)); XCTAssertTrue(AndroidTVRemote.opensLinks(639)); XCTAssertFalse(AndroidTVRemote.opensLinks(127))
        XCTAssertEqual(AndroidTVRemote.remoteStep(hex("420508ac021001")), .ping(300)); XCTAssertEqual(AndroidTVRemote.remoteStep(hex("c202020801")), .started)
        XCTAssertEqual(AndroidTVRemote.remoteStep(hex("0aff")), .other)
    }
    func testMessagesArriveInPieces() throws {
        let message = Data(repeating: 7, count: 300)
        var all = ProtoReader.framed(message) + ProtoReader.framed(Data([1, 2])) + Data([0xac]), buffer = Data(), found: [Data] = []
        while !all.isEmpty {
            buffer.append(all.removeFirst()); all = Data(all)
            while let next = try ProtoReader.next(from: &buffer) { found.append(next) }
        }
        XCTAssertEqual(found, [message, Data([1, 2])]); XCTAssertEqual(buffer, Data([0xac]))
        var endless = Data(repeating: 0xff, count: 10)
        XCTAssertThrowsError(try ProtoReader.next(from: &endless))
    }
    func testKeysAndCertificate() throws {
        let key = hex("3010020900c1c1c1c1c1c1c1c10203010001")
        let read = try XCTUnwrap(AndroidTVRemote.PublicKey(pkcs1: key))
        XCTAssertEqual(read.modulus, Data(repeating: 0xc1, count: 8)); XCTAssertEqual(read.exponent, Data([1, 0, 1]))
        XCTAssertNil(AndroidTVRemote.PublicKey(pkcs1: Data([0x30, 0x84]))); XCTAssertNil(AndroidTVRemote.PublicKey(pkcs1: Data()))
        XCTAssertTrue(AndroidTVRemote.isCode("0b a1b2")); XCTAssertFalse(AndroidTVRemote.isCode("0BA1BG")); XCTAssertFalse(AndroidTVRemote.isCode("0BA1B"))
        var signed = Data()
        let certificate = AndroidTVRemote.certificate(key: key, name: "AniNext", serial: 0x80, from: Date(timeIntervalSince1970: 1_767_225_600), years: 20) { signed = $0; return Data([9]) }
        XCTAssertNotNil(certificate.range(of: signed)); XCTAssertNotNil(signed.range(of: Data("260101000000Z".utf8))); XCTAssertNotNil(signed.range(of: Data("460101000000Z".utf8)))
        XCTAssertNotNil(signed.range(of: Data([2, 2, 0, 0x80])), "A serial number is never negative")
    }

    #if canImport(CryptoKit)
    func testEncryptionMatchesTheTVs() throws {
        let client = Data(0..<32), server = Data(100..<132)
        var phone = TVSecureChannel(secret: secret, clientNonce: client, serverNonce: server)
        let first = try phone.frame(Data(#"{"type":"hello"}"#.utf8))
        XCTAssertEqual(TVSecureChannel.length(first.prefix(4)), 32); XCTAssertEqual(first.dropFirst(4), hex("483648970f5ab8e0d1f49c370634d5d3b988f5b589bbc93b75e3f2e8964b1567"))
        XCTAssertEqual(try phone.frame(Data(#"{"type":"play"}"#.utf8)).dropFirst(4), hex("ea9d7c731bbd4d73e5906ada586892b51e9a822033765703402108df0516b0"))
        let answer = hex("5f3d760675d6d13827969264e930fca5388920d08bb514665d7d7deaf5f69ff2")
        XCTAssertEqual(try phone.open(answer), Data(#"{"type":"hello"}"#.utf8))
        XCTAssertThrowsError(try phone.open(answer), "The same message again")
        var wrong = TVSecureChannel(secret: Data(count: 10), clientNonce: client, serverNonce: server)
        XCTAssertThrowsError(try wrong.open(answer)); XCTAssertThrowsError(try wrong.open(Data([1])))
        XCTAssertNil(TVSecureChannel.length(Data([0xff, 0, 0, 0]))); XCTAssertEqual(TVSecureChannel.nonce().count, 32)
    }
    func testTheRemoteCodeIsCheckedBeforeItIsSent() throws {
        let client = try XCTUnwrap(AndroidTVRemote.PublicKey(pkcs1: hex("3010020900c1c1c1c1c1c1c1c10203010001")))
        let server = try XCTUnwrap(AndroidTVRemote.PublicKey(pkcs1: hex("3010020900d2d2d2d2d2d2d2d20203010001")))
        XCTAssertEqual(AndroidTVRemote.secret(code: "0ba1b2", client: client, server: server), hex("0b84e8a1bb226ce6ff4c284ad4b9c6f4d11e9aedf69507393b885097e3671a87"))
        XCTAssertNil(AndroidTVRemote.secret(code: "0CA1B2", client: client, server: server)); XCTAssertNil(AndroidTVRemote.secret(code: "", client: client, server: server))
    }
    #endif
}
