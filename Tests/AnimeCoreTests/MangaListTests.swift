import XCTest
@testable import AnimeCore
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Extension lists besides Keiyoushi's. Every list here is made up.
final class MangaListTests: XCTestCase {
    private let key = String(repeating: "ab", count: 32), otherKey = String(repeating: "cd", count: 32)
    private let address = "https://raw.githubusercontent.com/owned/lists/repo"

    func testEveryLinkToAListIsTheSameList() throws {
        for link in ["https://github.com/Owned/Lists", "https://github.com/owned/lists/", "https://github.com/owned/lists/tree/repo",
                     "https://github.com/owned/lists/blob/repo/index.pb", "https://github.com/owned/lists/raw/refs/heads/repo/index.min.json",
                     "https://raw.githubusercontent.com/Owned/lists/repo/index.pb", " https://raw.githubusercontent.com/owned/lists/refs/heads/repo/repo.json\n",
                     "mihon://extension-store?url=https://raw.githubusercontent.com/owned/lists/repo/index.pb",
                     "tachiyomi://add-repo?url=https%3A%2F%2Fraw.githubusercontent.com%2Fowned%2Flists%2Frepo%2Findex.min.json"] {
            XCTAssertEqual(try MangaRepository(link).id, address, link)
        }
        let list = try MangaRepository(address)
        XCTAssertFalse(list.isKeiyoushi)
        XCTAssertEqual(list.indexURL.absoluteString, address + "/index.pb")
        XCTAssertEqual(list.label, "owned/lists")
        XCTAssertEqual(list.pageURL?.absoluteString, "https://github.com/owned/lists")
        XCTAssertEqual(try JSONDecoder().decode(MangaRepository.self, from: JSONEncoder().encode(list)), list)
        let website = try MangaRepository("https://lists.example.org/manga/index.min.json")
        XCTAssertEqual(website.id, "https://lists.example.org/manga")
        XCTAssertEqual(website.label, "lists.example.org")
        XCTAssertNotEqual(try MangaRepository("https://github.com/owned/lists/tree/other"), list)
    }

    func testLinksThatCannotBeAListAreRefused() {
        for link in ["", "manga", "http://github.com/owned/lists", "https://github.com/owned", "https://github.com/owned/lists/issues",
                     "https://github.com/owned/lists/raw/repo/package.json", "https://user:pass@lists.example.org/index.pb", "https://lists.example.org/index.pb?token=x",
                     "https://localhost/index.pb", "https://192.168.1.5/index.pb", "https://box.local/index.pb", "https://lists.example.org:8443/index.pb",
                     "https://lists.example.org/../index.pb", "mihon://extension-store"] {
            XCTAssertThrowsError(try MangaRepository(link), link) { XCTAssertEqual($0 as? MangaExtensionError, .invalidRepository, link) }
        }
    }

    func testAListKeepsWhatItCanUseAndKeiyoushiStaysStrict() throws {
        let list = try MangaRepository(address)
        let good = entry("one", code: 3), newer = entry("one", code: 5)
        let local = entry("two", code: 1, apk: "https://192.168.0.2/two.apk"), foreign = entry("three", code: 1, package: "com.example.app")
        let catalog = try MangaExtensionCatalog.decode(index([good, local, foreign, newer]), repository: list)
        XCTAssertEqual(catalog.name, "Owned list")
        XCTAssertEqual(catalog.signingKey, key)
        XCTAssertEqual(catalog.extensions.map(\.versionCode), [5])
        XCTAssertEqual(catalog.extensions.first?.list, address)
        XCTAssertThrowsError(try MangaExtensionCatalog.decode(index([local]), repository: list), "Nothing usable is no list")
        XCTAssertThrowsError(try MangaExtensionCatalog.decode(index([good], key: "none"), repository: list))
        XCTAssertThrowsError(try MangaExtensionCatalog.decode(index([good])), "Another publisher is never taken for Keiyoushi")
    }

    func testTheOlderFormatIsReadWithItsNamesAndAddresses() throws {
        let list = try MangaRepository(address)
        let catalog = try MangaExtensionCatalog.decodeLegacy(legacy, information: information(key), repository: list)
        XCTAssertEqual(catalog.extensions.map(\.name), ["Older", "Second"], "An entry that doesn't fit is left out")
        let first = try XCTUnwrap(catalog.extensions.first)
        XCTAssertEqual(first.apiVersion, "1.6")
        XCTAssertEqual(first.apkURL.absoluteString, address + "/apk/older-v1.6.31.apk")
        XCTAssertEqual(first.iconURL?.absoluteString, address + "/icon/eu.kanade.tachiyomi.extension.en.older.png")
        XCTAssertEqual(first.sources.map(\.id), ["4654438345013653772", "12"])
        XCTAssertFalse(first.adult)
        XCTAssertTrue(catalog.extensions[1].adult)
        XCTAssertThrowsError(try MangaExtensionCatalog.decodeLegacy(legacy, information: information("short"), repository: list))
        XCTAssertThrowsError(try MangaExtensionCatalog.decodeLegacy(legacy, information: information(key), repository: .keiyoushi))
    }

    func testTheClientFallsBackToTheOlderFormatOnly404() async throws {
        let list = try MangaRepository(address)
        let old = ListTransport([address + "/index.min.json": legacy, address + "/repo.json": information(key)])
        let catalog = try await MangaRepositoryClient(transport: old).catalog(repository: list)
        XCTAssertEqual(catalog.extensions.count, 2)
        do { _ = try await MangaRepositoryClient(transport: ListTransport([:])).catalog(repository: list); XCTFail("No list there") }
        catch { XCTAssertEqual(error as? MangaExtensionError, .invalidRepository) }
        let busy = ListTransport([address + "/index.min.json": legacy, address + "/repo.json": information(key)], missing: 503)
        do { _ = try await MangaRepositoryClient(transport: busy).catalog(repository: list); XCTFail("A busy server is no older list") } catch {}
        let asked = await busy.asked
        XCTAssertEqual(asked, [address + "/index.pb"])
    }

    func testListsTogetherOfferEachExtensionOnceAndUpdateOnlyTheirOwn() throws {
        let a = try MangaExtensionCatalog.decode(index([entry("one", code: 3), entry("two", code: 1)]), repository: MangaRepository(address))
        let b = try MangaExtensionCatalog.decode(index([entry("one", code: 9), entry("three", code: 1)]), repository: MangaRepository("https://lists.example.org"))
        let all = try XCTUnwrap(MangaExtensionCatalog.merged([a, b]))
        XCTAssertEqual(all.extensions.count, 3)
        XCTAssertEqual(all.extensions.first { $0.name == "one" }?.versionCode, 3, "The first list offers it")
        XCTAssertNil(MangaExtensionCatalog.merged([]))
        let installed = try installation(a.extensions.first { $0.name == "one" })
        XCTAssertNil(a.update(for: installed))
        XCTAssertNil(b.update(for: installed), "The same package of another list is another publisher's")
        let next = try MangaExtensionCatalog.decode(index([entry("one", code: 4)]), repository: MangaRepository(address))
        XCTAssertEqual(next.update(for: installed)?.versionCode, 4)
    }

    func testListsAreKeptWithTheirKeyAndRemovedWithoutTheirExtensions() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let repository = try MangaRepository(address), storage = MangaExtensionStorage(directory: directory)
        let catalog = try MangaExtensionCatalog.decode(index([entry("one", code: 3)]), repository: repository)
        let list = try MangaExtensionList(repository: repository, name: catalog.name, signingKey: catalog.signingKey)
        var state = try await storage.saveCatalog(CachedMangaCatalog(catalog: catalog), list: list)
        XCTAssertEqual(state.lists, [list]); XCTAssertTrue(state.hasLists); XCTAssertFalse(state.repositoryAdded)
        _ = try await storage.commit(installation(catalog.extensions.first), apk: Data([1]))

        let restarted = MangaExtensionStorage(directory: directory)
        state = try await restarted.load()
        XCTAssertEqual(state.lists, [list])
        let cached = try await restarted.cachedCatalog(repository)
        XCTAssertEqual(cached?.catalog.extensions.first?.list, address)
        let keiyoushi = try await restarted.cachedCatalog()
        XCTAssertNil(keiyoushi)

        let replaced = try MangaExtensionList(repository: repository, name: "Owned list", signingKey: otherKey)
        do { _ = try await restarted.saveCatalog(CachedMangaCatalog(catalog: catalog), list: replaced); XCTFail("Another key was taken") }
        catch { XCTAssertEqual(error as? MangaExtensionError, .listKeyChanged) }
        state = try await restarted.removeList(address)
        XCTAssertFalse(state.hasLists)
        XCTAssertEqual(state.installations.count, 1, "What is installed stays")
        let gone = try await restarted.cachedCatalog(repository)
        XCTAssertNil(gone)
    }

    func testAStateFromBeforeSeveralListsIsReadAsItWas() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data(#"{"repositoryAdded":true,"installations":[]}"#.utf8).write(to: directory.appendingPathComponent("state.json"))
        let state = try await MangaExtensionStorage(directory: directory).load()
        XCTAssertTrue(state.repositoryAdded); XCTAssertTrue(state.lists.isEmpty)
    }

    func testListsSyncAndBrokenOnesAreRefused() throws {
        let list = try MangaExtensionList(repository: MangaRepository(address), name: "Owned list", signingKey: key)
        var payload = DeviceSyncPayload(); payload.lists[list.id] = list
        let values = try payload.encodedValues()
        XCTAssertEqual(values.keys.filter { $0.hasPrefix("list.") }.count, 1)
        XCTAssertEqual(try DeviceSyncPayload(values: values).lists, [address: list])
        var wrong = values
        let name = try XCTUnwrap(values.keys.first { $0.hasPrefix("list.") })
        wrong["list." + DeviceSyncCoding.component("https://lists.example.org")] = values[name]
        XCTAssertThrowsError(try DeviceSyncPayload(values: wrong), "A list has to be the one its name says")

        let theirs = try XCTUnwrap(MangaExtensionCatalog.decode(index([entry("one", code: 3)]), repository: MangaRepository(address)).extensions.first)
        let other = try MangaExtensionCatalog.decode(index([entry("one", code: 9)]), repository: MangaRepository("https://lists.example.org"))
        let item = try DeviceSyncMangaExtension(descriptor: theirs, enabled: true)
        XCTAssertEqual(item.package(installed: nil, catalog: other), theirs, "Another list's package is not taken instead")
    }

    /// A small package signed with a key made for this test.
    private func signedPackage() throws -> Data {
        try Data(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("MangaRuntimeTests/OwnedFixtures/signed-package.zip"))
    }
    func testThePartsOfASignedPackageAreFound() throws {
        let data = try signedPackage(), file = try MangaPackageSignature(data)
        let signer = try XCTUnwrap(file.signers.first)
        XCTAssertEqual(file.signers.count, 1)
        XCTAssertEqual(signer.digests.map(\.algorithm), [0x0103]); XCTAssertEqual(signer.signatures.map(\.algorithm), [0x0103])
        XCTAssertEqual(signer.digests[0].value.count, 32); XCTAssertEqual(signer.signatures[0].value.count, 256)
        XCTAssertEqual(file.sections.count, 3)
        XCTAssertTrue(file.sections[0].starts(with: [0x50, 0x4b, 3, 4])); XCTAssertTrue(file.sections[1].starts(with: [0x50, 0x4b, 1, 2]))
        XCTAssertTrue(file.sections[2].starts(with: [0x50, 0x4b, 5, 6]))
        // What is hashed, without the hash itself: each piece with its length, then all of them.
        var hashed: [Data] = []
        _ = file.contentDigest { hashed.append($0); return Data([UInt8(hashed.count)]) }
        XCTAssertEqual(hashed.count, 4)
        XCTAssertEqual(hashed[2].prefix(5), Data([0xa5, 22, 0, 0, 0]))
        XCTAssertEqual(hashed[3], Data([0x5a, 3, 0, 0, 0, 1, 2, 3]))
    }
    func testPackagesWithoutAUsableSignatureAreRefused() throws {
        let data = try signedPackage()
        for broken in [Data(), Data("fixture-apk".utf8), Data(repeating: 0, count: 4_000), data.dropLast(3), data.dropFirst(40), Data(data.prefix(700))] {
            XCTAssertThrowsError(try MangaPackageSignature(Data(broken))) { XCTAssertEqual($0 as? MangaExtensionError, .signatureMismatch) }
        }
        // No single changed byte may crash the reader.
        for offset in data.indices {
            var changed = data; changed[offset] ^= 0xff
            _ = try? MangaPackageSignature(changed)
        }
        XCTAssertThrowsError(try MangaPackageSignature.verify(data, signingKey: otherKey)) { XCTAssertEqual($0 as? MangaExtensionError, .signatureMismatch) }
    }
    func testAPackageOutsideGitHubReleasesNeedsItsListsKey() async throws {
        let list = try MangaRepository(address)
        let entry = try XCTUnwrap(MangaExtensionCatalog.decodeLegacy(legacy, information: information(key), repository: list).extensions.first)
        let client = MangaRepositoryClient(transport: ListTransport([entry.apkURL.absoluteString: Data("unsigned".utf8)]))
        do { _ = try await client.verifiedPackage(entry, signingKey: nil); XCTFail("No key, no package") }
        catch { XCTAssertEqual(error as? MangaExtensionError, .invalidRepository) }
        do { _ = try await client.verifiedPackage(entry, signingKey: key); XCTFail("An unsigned package was accepted") }
        catch { XCTAssertEqual(error as? MangaExtensionError, .signatureMismatch) }
    }
    func testAListsReleaseOnGitHubIsCheckedWithItsPublishedNumber() async throws {
        let apk = "https://github.com/owned/lists/releases/download/v1.2/one.apk"
        let entry = try XCTUnwrap(MangaExtensionCatalog.decode(index([entry("one", code: 3, apk: apk)]), repository: MangaRepository(address)).extensions.first)
        let digest = String(repeating: "e", count: 64)
        let release = try JSONSerialization.data(withJSONObject: ["tag_name": "v1.2", "draft": false, "assets": [
            ["name": "one.apk", "browser_download_url": apk, "digest": "sha256:" + digest, "state": "uploaded"]]])
        let transport = ListTransport(["https://api.github.com/repos/owned/lists/releases/tags/v1.2": release, apk: Data("package".utf8)])
        let (descriptor, data) = try await MangaRepositoryClient(transport: transport).verifiedPackage(entry, signingKey: key)
        XCTAssertEqual(descriptor.sha256, digest); XCTAssertEqual(descriptor.list, address)
        XCTAssertEqual(data, Data("package".utf8))
    }
    func testAListsRepositoryThatWasRenamedStillInstalls() async throws {
        let apk = "https://github.com/owned/lists/releases/download/7/one.apk"
        let entry = try XCTUnwrap(MangaExtensionCatalog.decode(index([entry("one", code: 3, apk: apk)]), repository: MangaRepository(address)).extensions.first)
        let digest = String(repeating: "e", count: 64)
        func install(_ address: String, digest: String?) async throws -> MangaExtensionDescriptor {
            var asset: [String: Any] = ["name": "one.apk", "browser_download_url": address, "state": "uploaded"]
            asset["digest"] = digest.map { "sha256:" + $0 }
            let release = try JSONSerialization.data(withJSONObject: ["tag_name": "7", "draft": false, "assets": [asset]])
            let transport = ListTransport(["https://api.github.com/repos/owned/lists/releases/tags/7": release, apk: Data("package".utf8)])
            return try await MangaRepositoryClient(transport: transport).verifiedPackage(entry, signingKey: key).0
        }
        // GitHub answers under the new name.
        let renamed = try await install("https://github.com/new-owner/lists/releases/download/7/one.apk", digest: digest)
        XCTAssertEqual(renamed.sha256, digest)
        // Another release, another website or no number: then only the signature counts, and this package has none.
        for (address, digest) in [("https://github.com/owned/lists/releases/download/8/one.apk", digest), ("https://example.com/owned/lists/releases/download/7/one.apk", digest), (apk, nil)] {
            do { _ = try await install(address, digest: digest); XCTFail("Accepted \(address)") }
            catch { XCTAssertEqual(error as? MangaExtensionError, .signatureMismatch) }
        }
    }

    // MARK: Made-up lists

    private var legacy: Data {
        Data("""
        [{"name":"Tachiyomi: Older","pkg":"eu.kanade.tachiyomi.extension.en.older","apk":"older-v1.6.31.apk","lang":"en","code":31,"version":"1.6.31","nsfw":0,
          "sources":[{"name":"Older","lang":"en","id":"4654438345013653772","baseUrl":"https://example.com"},{"name":"Older 2","lang":"en","id":12}]},
         {"name":"Tachiyomi: Second","pkg":"eu.kanade.tachiyomi.extension.en.second","apk":"second-v1.6.1.apk","lang":"en","code":1,"version":"1.6.1","nsfw":1,
          "sources":[{"name":"Second","lang":"en","id":"5","baseUrl":"https://example.com"}]},
         {"name":"Outside","pkg":"eu.kanade.tachiyomi.extension.en.outside","apk":"../outside.apk","lang":"en","code":1,"version":"1.6.1","nsfw":0,
          "sources":[{"name":"Outside","lang":"en","id":"6","baseUrl":"https://example.com"}]},
         {"name":"No version"}]
        """.utf8)
    }
    private func information(_ key: String) -> Data {
        Data(#"{"meta":{"name":"Owned list","website":"https://example.com","signingKeyFingerprint":"\#(key)"}}"#.utf8)
    }
    private func installation(_ entry: MangaExtensionDescriptor?) throws -> InstalledMangaExtension {
        var entry = try XCTUnwrap(entry); entry.sha256 = String(repeating: "a", count: 64)
        let inspection = try JSONDecoder().decode(MangaExtensionInspection.self, from: JSONSerialization.data(withJSONObject: [
            "packageName": entry.packageName, "versionName": entry.versionName,
            "sources": [["index": 0, "id": "7", "name": "Owned", "language": "en", "homeURL": "https://example.com", "supportsLatest": true]]]))
        return try InstalledMangaExtension(descriptor: entry, inspection: inspection)
    }
    private func varint(_ value: UInt64) -> Data {
        var number = value, result = Data()
        repeat { let byte = UInt8(number & 0x7f); number >>= 7; result.append(byte | (number > 0 ? 0x80 : 0)) } while number > 0
        return result
    }
    private func bytes(_ field: UInt64, _ data: Data) -> Data { varint(field << 3 | 2) + varint(UInt64(data.count)) + data }
    private func text(_ field: UInt64, _ text: String) -> Data { bytes(field, Data(text.utf8)) }
    private func number(_ field: UInt64, _ value: UInt64) -> Data { varint(field << 3) + varint(value) }
    private func entry(_ name: String, code: UInt64, apk: String? = nil, package: String? = nil) -> Data {
        let source = number(1, 7) + text(2, name) + text(3, "en") + text(4, "https://example.com")
        var entry = text(1, name) + text(2, package ?? "eu.kanade.tachiyomi.extension.en." + name)
        entry += bytes(3, text(1, apk ?? "https://lists.example.org/apk/\(name).apk") + text(2, "https://lists.example.org/icon/\(name).png"))
        entry += text(4, "1.6") + number(5, code)
        entry += text(6, "1.6.\(code)") + number(7, 1) + bytes(8, source)
        return entry
    }
    private func index(_ entries: [Data], key: String? = nil) -> Data {
        text(1, "Owned list") + text(3, key ?? self.key) + bytes(101, entries.reduce(Data()) { $0 + bytes(1, $1) })
    }
}

private actor ListTransport: HTTPTransport {
    let files: [String: Data], missing: Int
    private(set) var asked: [String] = []
    init(_ files: [String: Data], missing: Int = 404) { self.files = files; self.missing = missing }
    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let url = try XCTUnwrap(request.url), data = files[url.absoluteString]
        asked.append(url.absoluteString)
        return (data ?? Data("none".utf8), HTTPURLResponse(url: url, statusCode: data == nil ? missing : 200, httpVersion: nil, headerFields: nil)!)
    }
}
