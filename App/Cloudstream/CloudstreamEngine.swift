import Foundation
import CryptoKit
import AnimeCore

/// The engine for Cloudstream extensions: one request, one answer, in JSON.
final class CloudstreamEngine: @unchecked Sendable {
    static let shared = CloudstreamEngine()
    static var isBundled: Bool { CloudstreamHost.isBundled }
    /// Everything Cloudstream keeps on this device.
    static let folder = URL.applicationSupportDirectory.appendingPathComponent("Cloudstream", isDirectory: true)
    static var extensions: URL { folder.appendingPathComponent("Extensions", isDirectory: true) }

    private let lock = NSLock()
    private var last = 0
    private var checks: [String] = []
    /// The websites that wanted a check of their own or a page of a browser, which the trial doesn't open.
    var websiteChecks: [String] { lock.withLock { checks } }

    private init() {
        CloudstreamHost.shared.onEvent = { [weak self] text in
            guard let self, let question = CloudstreamExchange.question(in: text) else { return }
            self.lock.withLock { self.checks.append([question.kind, question.site].compactMap { $0 }.joined(separator: " ")) }
            // Nothing: the extension goes on without it. A check is for a person, never for AniNext.
            self.send("webReply", ["rid": question.request], id: self.next()) { _ in }
        }
    }
    private func next() -> Int { lock.withLock { last += 1; return last } }
    private func send(_ method: String, _ values: [String: Any], id: Int, answer: @escaping @Sendable (Result<String, Error>) -> Void) {
        do {
            let text = try CloudstreamExchange.request(method, values, id: id)
            CloudstreamHost.shared.send(text, folder: Self.folder.path) { answer(.success($0)) }
        } catch { answer(.failure(error)) }
    }

    /// The first request starts the engine.
    func ask<Value: Decodable & Sendable>(_ method: String, _ values: [String: Any] = [:], as type: Value.Type) async throws -> Value {
        try Task.checkCancellation()
        try Self.prepare()
        let id = next()
        let text: String = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in send(method, values, id: id) { continuation.resume(with: $0) } }
        } onCancel: {
            // It still answers, with an error.
            send("cancel", ["id": id], id: next()) { _ in }
        }
        try Task.checkCancellation()
        return try CloudstreamExchange.answer(type, in: text)
    }
    private static func prepare() throws {
        guard !FileManager.default.fileExists(atPath: extensions.path) else { return }
        try FileManager.default.createDirectory(at: extensions, withIntermediateDirectories: true)
        var place = folder, values = URLResourceValues(); values.isExcludedFromBackup = true
        try? place.setResourceValues(values)
    }

    func file(_ plugin: CloudstreamPlugin) -> URL { Self.extensions.appendingPathComponent(plugin.fileName) }
    /// Downloads an extension and keeps it when it is the file its list describes.
    func install(_ plugin: CloudstreamPlugin) async throws {
        guard let expected = plugin.sha256 else { throw CloudstreamFailure(type: "Checksum", message: L("This list has no checksum for the extension, so it wasn’t installed.")) }
        try Self.prepare()
        let data = try await Self.download(plugin.url, limit: 30_000_000)
        let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        guard digest == expected else { throw CloudstreamFailure(type: "Checksum", message: L("The downloaded file isn’t the one this list describes, so it wasn’t installed.")) }
        try data.write(to: file(plugin), options: .atomic)
    }
    static func download(_ url: URL, limit: Int) async throws -> Data {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 60)
        request.setValue("AniNext", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200, data.count <= limit else { throw ServiceError.invalidResponse }
        return data
    }
    func remove(_ plugin: CloudstreamPlugin) async {
        _ = try? await ask("unloadPlugin", ["path": file(plugin).path], as: CloudstreamAnything.self)
        try? FileManager.default.removeItem(at: file(plugin))
    }
    /// A running engine keeps its memory until the app ends, but nothing of it stays on the device.
    func removeEverything() { try? FileManager.default.removeItem(at: Self.folder) }

    /// The memory iOS counts for AniNext, in megabytes; the engine is in it.
    static var appMemory: Int {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
        }
        return result == KERN_SUCCESS ? Int(info.phys_footprint / 1_048_576) : 0
    }
}
