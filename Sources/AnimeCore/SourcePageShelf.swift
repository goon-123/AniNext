import Foundation

/// The last first page of each source, and the last chapter list of each
/// series opened, kept on the device: they show at once the next time, while
/// the website is asked for what's new. The system may clear this folder.
public actor SourcePageShelf {
    public static let shared = SourcePageShelf(directory: FileManager.default
        .urls(for: .cachesDirectory, in: .userDomainMask).first!.appendingPathComponent("SourcePages", isDirectory: true))
    private let directory: URL
    private let limit: Int
    private var writes = 0
    /// Files kept: a chapter list is some 20 to 200 KB.
    public init(directory: URL, limit: Int = 400) { self.directory = directory; self.limit = limit }

    /// Popular or Latest of a source as it was last time.
    public func page(source: String, mode: String) -> SourceMangaPage? { read("page|\(mode)|\(source)") }
    public func keep(_ page: SourceMangaPage, source: String, mode: String) {
        guard !page.mangas.isEmpty else { return }
        write(page, "page|\(mode)|\(source)")
    }
    public func book(title: String) -> MangaBook? { read("book|\(title)") }
    public func keep(_ book: MangaBook, title: String) {
        guard !book.chapters.isEmpty else { return }
        write(book, "book|\(title)")
    }
    public func removeAll() { try? FileManager.default.removeItem(at: directory) }

    private func file(_ key: String) -> URL { directory.appendingPathComponent(Self.name(key)) }
    static func name(_ key: String) -> String { CoverArchive.fileName(key).replacingOccurrences(of: ".cover", with: ".json") }
    private func read<Value: Decodable>(_ key: String) -> Value? {
        let file = file(key)
        guard let data = try? Data(contentsOf: file) else { return nil }
        guard let value = try? JSONDecoder().decode(Value.self, from: data) else { try? FileManager.default.removeItem(at: file); return nil }
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: file.path)
        return value
    }
    private func write<Value: Encodable>(_ value: Value, _ key: String) {
        guard let data = try? JSONEncoder().encode(value), data.count <= 4_000_000 else { return }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? data.write(to: file(key), options: .atomic)
        writes += 1
        if writes % 20 == 1 { trim() }
    }
    /// The ones not opened for longest go first.
    private func trim() {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        guard files.count > limit else { return }
        let dated = files.map { ($0, (try? $0.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast) }
        for (file, _) in dated.sorted(by: { $0.1 < $1.1 }).prefix(files.count - limit) { try? FileManager.default.removeItem(at: file) }
    }
}
