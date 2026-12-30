import Foundation
import Security
import AnimeCore

/// Keeps each source's website session between launches, in the Keychain of
/// this device alone, as a browser keeps its cookies. Without it every start
/// of the app had to verify every website again.
final class MangaSessionKeeper: MangaSessionKeeping, @unchecked Sendable {
    static let shared = MangaSessionKeeper()
    private struct Kept: Codable, Equatable {
        var cookies: [MangaKeptCookie] = []
        /// The page whose check the website passed last time.
        var check: URL?
        var isEmpty: Bool { cookies.isEmpty && check == nil }
    }
    private let service: String
    private let lock = NSLock()
    private let queue = DispatchQueue(label: "com.animecompanion.source-sessions", qos: .utility)
    /// What was read or is to be written, by source.
    private var known: [String: Kept] = [:]
    private var waiting = Set<String>()
    private var scheduled = false
    init(service: String = "com.animecompanion.source-sessions") { self.service = service }

    /// Before the first request of any source.
    static func start() {
        #if DEBUG
        // Tests with drawn sources start without a session.
        if ProcessInfo.processInfo.arguments.contains("--ui-webtoon-preview") { return }
        #endif
        MangaSourceCookieJar.shared.keep(with: shared)
        let saved = UserDefaults.standard
        if let agent = saved.string(forKey: agentKey), saved.string(forKey: systemKey) == system { MangaSourceCookieJar.adoptBrowserUserAgent(agent) }
    }
    private static let agentKey = "manga.sourceBrowserAgent", systemKey = "manga.sourceBrowserSystem"
    private static var system: String { ProcessInfo.processInfo.operatingSystemVersionString }
    /// A passed check belongs to the browser that passed it, and that changes with iOS.
    static func remember(agent: String) {
        UserDefaults.standard.set(agent, forKey: agentKey)
        UserDefaults.standard.set(system, forKey: systemKey)
    }

    // MARK: Checks

    /// The page to open for a website that has checked the browser before.
    func check(source: String) -> URL? { lock.lock(); defer { lock.unlock() }; return kept(source).check }
    func passed(source: String, page: URL?) {
        guard let page else { return }
        change(source) { $0.check = page }
    }
    func move(from old: String, to new: String) {
        guard old != new, let page = check(source: old) else { return }
        passed(source: new, page: page)
        forget(source: old)
    }
    func forget(source: String) { change(source) { $0 = Kept() } }

    // MARK: Cookies

    func cookies(source: String) -> [HTTPCookie] {
        lock.lock(); defer { lock.unlock() }
        return kept(source).cookies.compactMap(\.cookie)
    }
    func changed(source: String, cookies: [HTTPCookie]) {
        let cookies = MangaKeptCookie.kept(cookies)
        change(source) { $0.cookies = cookies }
    }
    func clearAll() { lock.lock(); known = [:]; waiting = []; lock.unlock() }

    /// Writes what is still waiting, before the app may be ended.
    func flush() { queue.async { self.write() } }

    // MARK: The Keychain

    private func change(_ source: String, _ edit: (inout Kept) -> Void) {
        lock.lock(); defer { lock.unlock() }
        let before = kept(source)
        var value = before
        edit(&value)
        guard value != before else { return }
        known[source] = value
        waiting.insert(source)
        guard !scheduled else { return }
        scheduled = true
        // A website can change its cookies with every answer.
        queue.asyncAfter(deadline: .now() + 1.5) { self.write() }
    }
    private func write() {
        lock.lock()
        let all = waiting.compactMap { source in known[source].map { (source, $0) } }
        waiting = []; scheduled = false
        lock.unlock()
        // Nothing is written while the app is being reset.
        let session = AppDataSession()
        for (source, value) in all { try? session.perform { save(value, source) } }
    }
    /// Only with the lock held.
    private func kept(_ source: String) -> Kept {
        if let value = known[source] { return value }
        var request = query(source)
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &result)
        let value = (result as? Data).flatMap { try? JSONDecoder().decode(Kept.self, from: $0) } ?? Kept()
        // Locked right after a restart: ask again the next time.
        if status == errSecSuccess || status == errSecItemNotFound { known[source] = value }
        return value
    }
    private func save(_ value: Kept, _ source: String) {
        let base = query(source)
        guard !value.isEmpty, let data = try? JSONEncoder().encode(value) else { SecItemDelete(base as CFDictionary); return }
        if SecItemUpdate(base as CFDictionary, [kSecValueData as String: data] as CFDictionary) == errSecItemNotFound {
            var request = base
            request[kSecValueData as String] = data
            request[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            SecItemAdd(request as CFDictionary, nil)
        }
    }
    /// A source's key is made of checksums and IDs, not of a website's name.
    private func query(_ source: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: source]
    }
}
