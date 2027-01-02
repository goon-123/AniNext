import XCTest
import AnimeCore

/// Packages of lists that don't publish through GitHub releases: the
/// signature inside has to be the list's. The package is made for this test.
final class MangaPackageSignatureTests: XCTestCase {
    private struct OneFile: HTTPTransport {
        let data: Data
        func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
            (data, HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
    }
    private let key = "1588ffbf0bd2feadd73024493eaa0e5c63493dafe4e23f465ed1a9014f5c0b72"
    private func entry() throws -> MangaExtensionDescriptor {
        let index = Data("""
        [{"name":"Owned","pkg":"eu.kanade.tachiyomi.extension.en.owned","apk":"owned.apk","lang":"en","code":1,"version":"1.6.1","nsfw":0,
          "sources":[{"name":"Owned","lang":"en","id":"7","baseUrl":"https://example.com"}]}]
        """.utf8)
        let about = Data(#"{"meta":{"name":"Owned list","signingKeyFingerprint":"\#(key)"}}"#.utf8)
        return try XCTUnwrap(MangaExtensionCatalog.decodeLegacy(index, information: about, repository: MangaRepository("https://lists.example.org")).extensions.first)
    }
    private func package() throws -> Data {
        let folder = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "OwnedFixtures", withExtension: nil))
        return try Data(contentsOf: folder.appendingPathComponent("signed-package.zip"))
    }
    func testAPackageSignedWithTheListsKeyIsAccepted() async throws {
        let package = try package()
        let (descriptor, data) = try await MangaRepositoryClient(transport: OneFile(data: package)).verifiedPackage(entry(), signingKey: key)
        XCTAssertEqual(data, package)
        XCTAssertEqual(descriptor.sha256, "5b14c2590833deb80d8622da2ddc4096f3a4fb9caa052c01cc7c3f8d6e6a4265")
    }
    func testAnotherKeyAndAnyChangeAreRefused() async throws {
        let package = try package()
        var changed = package; changed[60] ^= 1
        var end = package; end[end.count - 12] ^= 1
        for (data, key) in [(package, String(repeating: "0", count: 64)), (changed, key), (end, key), (Data("no package".utf8), key)] {
            do {
                _ = try await MangaRepositoryClient(transport: OneFile(data: data)).verifiedPackage(entry(), signingKey: key)
                XCTFail("Accepted")
            } catch { XCTAssertEqual(error as? MangaExtensionError, .signatureMismatch) }
        }
    }
}
