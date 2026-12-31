import Foundation
import Security
import AnimeCore

/// How pages are translated. Kept on this device only: not in backups, sync or exports.
@MainActor
final class PageTranslationSettings: ObservableObject {
    static let shared = PageTranslationSettings()
    private let defaults: UserDefaults
    private static let key = "reader.translation"
    /// Everything that makes a page look different once translated.
    struct Choice: Codable, Equatable, Sendable {
        var engine = PageTranslationEngine.google
        var target = PageTranslationLanguage.preferredTarget(AppLanguage.current.id)
        /// The language of the pages; nil goes by the source and the letters on the page.
        var source: String?
        var models: [String: String] = [:]
        /// The page that explains what is sent where was seen.
        var explained = false
        func model(_ engine: PageTranslationEngine) -> String { models[engine.rawValue] ?? "" }
    }
    @Published var choice: Choice {
        didSet {
            guard choice != oldValue, let data = try? JSONEncoder().encode(choice) else { return }
            defaults.set(data, forKey: Self.key)
        }
    }
    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        #if DEBUG
        if PageTranslationPreview.active { choice = Choice(target: "en"); return }
        #endif
        choice = defaults.data(forKey: Self.key).flatMap { try? JSONDecoder().decode(Choice.self, from: $0) } ?? Choice()
    }

    /// What the reader works with, or why it can't start.
    func translator() throws -> any PageTranslator {
        switch choice.engine {
        case .google: return GooglePageTranslator()
        case .device: return DevicePageTranslator()
        case .claude, .chatGPT, .gemini:
            guard let key = try PageTranslationKeychain.read(choice.engine), !choice.model(choice.engine).isEmpty else {
                throw PageTranslationError.noKey(choice.engine.title)
            }
            return AIPageTranslator(engine: choice.engine, model: choice.model(choice.engine), key: key)
        }
    }

    /// What pages are made with; a preview answers without a network.
    func tools() throws -> PageTranslation.Tools {
        #if DEBUG
        if let made = PageTranslationPreview.translator {
            return .init(translator: made, archive: Self.archive) { page, _ in PageTranslationPreview.lines(on: page) }
        }
        #endif
        return .init(translator: try translator(), archive: Self.archive)
    }
    nonisolated static let archive = PageTranslationArchive(folder: FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("PageTranslations", isDirectory: true))
}

/// The person's own keys. They stay in this device's Keychain and are only ever sent to the
/// service they belong to. "Reset App" removes them with everything under this prefix.
enum PageTranslationKeychain {
    private static func query(_ engine: PageTranslationEngine) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "com.animecompanion.page-translation", kSecAttrAccount as String: engine.rawValue]
    }
    static func read(_ engine: PageTranslationEngine) throws -> String? {
        var request = query(engine)
        request[kSecReturnData as String] = true; request[kSecMatchLimit as String] = kSecMatchLimitOne
        var found: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &found)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = found as? Data else {
            throw PageTranslationError.unavailable(L("Your \(engine.title) key could not be read. Unlock this device and try again."))
        }
        return String(decoding: data, as: UTF8.self)
    }
    static func save(_ key: String, _ engine: PageTranslationEngine) throws {
        try AppDataSession().perform {
            let values: [String: Any] = [kSecValueData as String: Data(key.utf8), kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
            var status = SecItemUpdate(query(engine) as CFDictionary, values as CFDictionary)
            if status == errSecItemNotFound { status = SecItemAdd(query(engine).merging(values) { $1 } as CFDictionary, nil) }
            guard status == errSecSuccess else { throw PageTranslationError.unavailable(L("Your \(engine.title) key could not be saved securely.")) }
        }
    }
    static func remove(_ engine: PageTranslationEngine) { SecItemDelete(query(engine) as CFDictionary) }
}
