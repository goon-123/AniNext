import Foundation
import CZlib

public struct MangaExtensionCatalog: Codable, Sendable {
    public let name: String
    public let signingKey: String
    public var extensions: [MangaExtensionDescriptor]

    public init(name: String, signingKey: String, extensions: [MangaExtensionDescriptor]) {
        self.name = name; self.signingKey = signingKey; self.extensions = extensions
    }

    /// Only the list an extension came from updates it: another list's package
    /// with the same name is another publisher's.
    public func update(for installed: InstalledMangaExtension) -> MangaExtensionDescriptor? {
        extensions.first { $0.id == installed.id && $0.list == installed.descriptor.list && $0.versionCode > installed.descriptor.versionCode }
    }
    public func updates(for installed: [InstalledMangaExtension], includeAdult: Bool = true) -> [MangaExtensionDescriptor] {
        installed.compactMap { update(for: $0) }.filter { includeAdult || !$0.adult }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
    /// Several lists as one, each extension once: the first list that has it offers it.
    public static func merged(_ catalogs: [Self]) -> Self? {
        guard let first = catalogs.first else { return nil }
        guard catalogs.count > 1 else { return first }
        var seen = Set<String>()
        let entries = catalogs.flatMap(\.extensions).filter { seen.insert($0.id).inserted }
        return Self(name: first.name, signingKey: first.signingKey, extensions: sorted(entries))
    }
    private static func sorted(_ entries: [MangaExtensionDescriptor]) -> [MangaExtensionDescriptor] {
        entries.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// The current index: gzip-compressed protobuf. Unknown protobuf fields are
    /// skipped so additive upstream schema changes remain readable. Keiyoushi's
    /// has to be exactly right; in other lists an entry AniNext can't use is left out.
    public static func decode(_ data: Data, repository: MangaRepository = .keiyoushi) throws -> Self {
        guard data.count <= 8_000_000 else { throw MangaExtensionError.oversized }
        let decoded = try gunzipIfNeeded(data)
        let root = try Fields(decoded)
        let name = try root.string(1), signingKey = try root.string(3).lowercased()
        guard let listData = root.bytes(101), root.bytes(102) == nil else { throw MangaExtensionError.invalidCatalog }
        let list = try Fields(listData)
        guard repository.isKeiyoushi else {
            return try other(name: name, signingKey: signingKey, repository: repository,
                             entries: list.allBytes(1).compactMap { try? descriptor(Fields($0), repository: repository) })
        }
        guard name == "Keiyoushi", signingKey == MangaRepository.fingerprint else { throw MangaExtensionError.invalidCatalog }
        let entries = try list.allBytes(1).map { try descriptor(Fields($0), repository: repository) }
        guard !entries.isEmpty, entries.count <= 10_000, Set(entries.map(\.id)).count == entries.count else { throw MangaExtensionError.invalidCatalog }
        return Self(name: name, signingKey: signingKey, extensions: sorted(entries))
    }

    /// The older format: index.min.json names the extensions, repo.json the list
    /// and its key. Packages and icons lie next to them.
    public static func decodeLegacy(_ data: Data, information: Data, repository: MangaRepository) throws -> Self {
        guard !repository.isKeiyoushi else { throw MangaExtensionError.invalidCatalog }
        guard data.count <= 16_000_000, information.count <= 100_000 else { throw MangaExtensionError.oversized }
        guard let about = try? JSONDecoder().decode(LegacyInformation.self, from: information).meta,
              let items = try? JSONDecoder().decode([Lossy<LegacyEntry>].self, from: data) else { throw MangaExtensionError.invalidCatalog }
        let entries = items.compactMap { item -> MangaExtensionDescriptor? in
            guard let entry = item.value, entry.apk.range(of: "^[A-Za-z0-9_.-]+\\.apk$", options: .regularExpression) != nil else { return nil }
            let sources = (entry.sources ?? []).compactMap(\.value).map { MangaSourceDescriptor(id: $0.id, name: $0.name, language: $0.lang, homeURL: $0.baseUrl ?? "") }
            var name = entry.name
            if name.hasPrefix("Tachiyomi: ") { name.removeFirst(11) }
            // "1.6.31": the source format, then the extension's own number.
            let api = entry.version.split(separator: ".").prefix(2).joined(separator: ".")
            return try? descriptor(name: name, package: entry.pkg, api: api, version: entry.version, code: entry.code,
                                   apk: repository.file("apk/" + entry.apk), icon: repository.file("icon/\(entry.pkg).png").absoluteString,
                                   warning: entry.nsfw == 1 ? 3 : 0, sources: sources, repository: repository)
        }
        return try other(name: about.name, signingKey: about.signingKeyFingerprint.lowercased(), repository: repository, entries: entries)
    }
    private static func other(name: String, signingKey: String, repository: MangaRepository, entries: [MangaExtensionDescriptor]) throws -> Self {
        let name = String(name.components(separatedBy: .newlines).joined(separator: " ").trimmingCharacters(in: .whitespaces).prefix(80))
        _ = try MangaExtensionList(repository: repository, name: name, signingKey: signingKey)
        // The newest of a package that is listed twice.
        let newest = Dictionary(entries.map { ($0.id, $0) }, uniquingKeysWith: { $0.versionCode >= $1.versionCode ? $0 : $1 })
        guard !newest.isEmpty, newest.count <= 10_000 else { throw MangaExtensionError.invalidCatalog }
        return Self(name: name, signingKey: signingKey, extensions: sorted(Array(newest.values)))
    }

    private static func descriptor(_ fields: Fields, repository: MangaRepository) throws -> MangaExtensionDescriptor {
        guard let resourcesData = fields.bytes(3), fields.integer(7) <= 3 else { throw MangaExtensionError.invalidCatalog }
        let resources = try Fields(resourcesData)
        guard let apk = URL(string: try resources.string(1)) else { throw MangaExtensionError.invalidCatalog }
        let sources = try fields.allBytes(8).map { data -> MangaSourceDescriptor in
            let source = try Fields(data)
            return MangaSourceDescriptor(id: String(Int64(bitPattern: source.integer(1))), name: try source.string(2),
                language: try source.string(3), homeURL: try source.string(4))
        }
        return try descriptor(name: fields.string(1), package: fields.string(2), api: fields.string(4), version: fields.string(6),
                              code: Int64(bitPattern: fields.integer(5)), apk: apk, icon: resources.string(2),
                              warning: Int(fields.integer(7)), sources: sources, repository: repository)
    }
    private static func descriptor(name: String, package: String, api: String, version: String, code: Int64, apk: URL, icon: String,
                                   warning: Int, sources: [MangaSourceDescriptor], repository: MangaRepository) throws -> MangaExtensionDescriptor {
        guard !name.isEmpty, !version.isEmpty, code > 0, !sources.isEmpty, sources.count <= 512,
              package.range(of: "^eu\\.kanade\\.tachiyomi\\.extension\\.[A-Za-z0-9_.]+$", options: .regularExpression) != nil,
              let p = URLComponents(url: apk, resolvingAgainstBaseURL: false),
              p.scheme == "https", let host = p.host, p.user == nil, p.password == nil,
              p.query == nil, p.fragment == nil, p.port == nil, p.path.hasSuffix(".apk"),
              !p.path.split(separator: "/").contains(where: { $0 == "." || $0 == ".." }) else { throw MangaExtensionError.invalidCatalog }
        if repository.isKeiyoushi {
            guard host == "github.com", p.path.hasPrefix("/keiyoushi/extensions/releases/download/") else { throw MangaExtensionError.invalidCatalog }
        } else {
            guard MangaRepository.isPublic(host.lowercased()) else { throw MangaExtensionError.invalidCatalog }
        }
        var entry = MangaExtensionDescriptor(name: name, packageName: package, apiVersion: api, versionCode: code, versionName: version,
                                             apkURL: apk, iconURL: URL(string: icon), contentWarning: warning, sources: sources, sha256: nil)
        if !repository.isKeiyoushi { entry.list = repository.id }
        return entry
    }

    private static func gunzipIfNeeded(_ data: Data) throws -> Data {
        guard data.starts(with: [0x1f, 0x8b]) else { return data }
        var stream = z_stream()
        guard inflateInit2_(&stream, MAX_WBITS + 16, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK else { throw MangaExtensionError.invalidCatalog }
        defer { inflateEnd(&stream) }
        return try data.withUnsafeBytes { raw -> Data in
            stream.next_in = UnsafeMutablePointer(mutating: raw.bindMemory(to: Bytef.self).baseAddress)
            stream.avail_in = uInt(data.count)
            var output = Data(), buffer = [UInt8](repeating: 0, count: 16_384)
            while true {
                let (status, written) = buffer.withUnsafeMutableBytes { block -> (Int32, Int) in
                    stream.next_out = block.bindMemory(to: Bytef.self).baseAddress
                    stream.avail_out = uInt(block.count)
                    let code = inflate(&stream, Z_NO_FLUSH)
                    return (code, block.count - Int(stream.avail_out))
                }
                guard output.count + written <= 16_000_000 else { throw MangaExtensionError.oversized }
                output.append(contentsOf: buffer.prefix(written))
                if status == Z_STREAM_END {
                    guard stream.avail_in == 0 else { throw MangaExtensionError.invalidCatalog }
                    return output
                }
                guard status == Z_OK, written > 0 else { throw MangaExtensionError.invalidCatalog }
            }
        }
    }
}

private struct LegacyInformation: Decodable {
    struct Meta: Decodable { let name: String; let signingKeyFingerprint: String }
    let meta: Meta
}
/// One entry that doesn't fit leaves the rest readable.
private struct Lossy<Value: Decodable>: Decodable {
    let value: Value?
    init(from decoder: Decoder) throws { value = try? Value(from: decoder) }
}
private struct LegacyEntry: Decodable {
    struct Source: Decodable {
        let id: String, name: String, lang: String, baseUrl: String?
        private enum CodingKeys: String, CodingKey { case id, name, lang, baseUrl }
        init(from decoder: Decoder) throws {
            let box = try decoder.container(keyedBy: CodingKeys.self)
            // Text in most lists, a number in some.
            if let text = try? box.decode(String.self, forKey: .id) { id = text } else { id = String(try box.decode(Int64.self, forKey: .id)) }
            guard Int64(id) != nil else { throw MangaExtensionError.invalidCatalog }
            name = try box.decode(String.self, forKey: .name); lang = try box.decode(String.self, forKey: .lang)
            baseUrl = try box.decodeIfPresent(String.self, forKey: .baseUrl)
        }
    }
    let name: String, pkg: String, apk: String, code: Int64, version: String
    let nsfw: Int?
    let sources: [Lossy<Source>]?
}

/// The small index schema needs length-delimited values and int64s, not a
/// generated dependency. Int64 IDs never pass through Double/NSNumber.
private struct Fields {
    private enum Value { case bytes(Data), integer(UInt64) }
    private var fields: [Int: [Value]] = [:]
    init(_ data: Data) throws {
        let bytes = [UInt8](data)
        var offset = 0
        func varint() throws -> UInt64 {
            var result: UInt64 = 0
            for index in 0..<10 {
                guard offset < bytes.count else { throw MangaExtensionError.invalidCatalog }
                let byte = bytes[offset]; offset += 1
                guard index < 9 || byte <= 1 else { throw MangaExtensionError.invalidCatalog }
                result |= UInt64(byte & 0x7f) << (index * 7)
                if byte & 0x80 == 0 { return result }
            }
            throw MangaExtensionError.invalidCatalog
        }
        while offset < bytes.count {
            let key = try varint(), field = key >> 3, wire = key & 7
            guard field > 0, field < 1 << 29 else { throw MangaExtensionError.invalidCatalog }
            switch wire {
            case 0: fields[Int(field), default: []].append(.integer(try varint()))
            case 2:
                let length = try varint()
                guard length <= UInt64(bytes.count - offset) else { throw MangaExtensionError.invalidCatalog }
                let end = offset + Int(length)
                fields[Int(field), default: []].append(.bytes(Data(bytes[offset..<end]))); offset = end
            case 1, 5:
                let count = wire == 1 ? 8 : 4
                guard offset + count <= bytes.count else { throw MangaExtensionError.invalidCatalog }
                offset += count
            default: throw MangaExtensionError.invalidCatalog
            }
        }
    }
    func bytes(_ field: Int) -> Data? { if case .bytes(let value) = fields[field]?.last { return value }; return nil }
    func integer(_ field: Int) -> UInt64 { if case .integer(let value) = fields[field]?.last { return value }; return 0 }
    func string(_ field: Int) throws -> String {
        guard let data = bytes(field) else { return "" }
        guard let text = String(data: data, encoding: .utf8) else { throw MangaExtensionError.invalidCatalog }
        return text
    }
    func allBytes(_ field: Int) throws -> [Data] {
        try (fields[field] ?? []).map { value in
            guard case .bytes(let data) = value else { throw MangaExtensionError.invalidCatalog }
            return data
        }
    }
}
