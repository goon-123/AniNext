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
        // Added later, so what was saved before may lack them.
        /// The model AniNext would pick at each service.
        var recommended: [String: String]?
        /// The downloaded model in use.
        var localModel: String?
        /// Only the chosen translator, also when it can't.
        var alone: Bool?
        var switches: Bool { get { alone != true } set { alone = newValue ? nil : true } }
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

    /// Who a service's pages are made by. For Gemini also its recommended model, which
    /// has a limit of its own.
    private func translators(_ engine: PageTranslationEngine) throws -> [any PageTranslator] {
        switch engine {
        case .google: return [GooglePageTranslator()]
        case .device: return [DevicePageTranslator(asks: choice.engine == .device)]
        case .intelligence: return [IntelligencePageTranslator()]
        case .local:
            guard let model = localModel else { throw PageTranslationError.unavailable(L("Download a model first.")) }
            return [LocalPageTranslator(model: model, file: PageLocalModelStore.file(model))]
        case .claude, .chatGPT, .gemini:
            let model = choice.model(engine)
            guard let key = try PageTranslationKeychain.read(engine), !model.isEmpty else { throw PageTranslationError.noKey(engine.title) }
            var models = [model]
            if engine == .gemini, choice.switches, let other = choice.recommended?[engine.rawValue], other != model { models.append(other) }
            return models.map { AIPageTranslator(engine: engine, model: $0, key: key) }
        }
    }
    /// The chosen translator, and those that stand in for it.
    func translators() throws -> [any PageTranslator] {
        var all = try translators(choice.engine)
        let turns = PageTranslationEngine.turns(startingWith: choice.engine, switching: choice.switches) {
            switch $0 {
            case .google: true
            case .device: DevicePageTranslator.isAvailable
            case .intelligence: IntelligencePageTranslator.obstacle == nil
            case .local: LocalPageTranslator.obstacle == nil && localModel != nil
            case .claude, .chatGPT, .gemini: true
            }
        }
        // Without a key a service has none to offer.
        for engine in turns.dropFirst() { all += (try? translators(engine)) ?? [] }
        return all
    }
    /// The chosen model, or another that's there.
    var localModel: PageLocalModel? {
        let ready = PageLocalModel.all.filter { PageLocalModelStore.isReady($0) && $0.runs(on: ProcessInfo.processInfo.physicalMemory) }
        return ready.first { $0.id == choice.localModel } ?? ready.first
    }
    /// Why a service is left alone right now, and until when.
    func rest(_ engine: PageTranslationEngine) -> PageTranslationRests.Rest? {
        let name = engine.needsKey ? engine.rawValue + ":" + choice.model(engine) : engine == .local ? "local:" + (localModel?.id ?? "") : engine.rawValue
        return Self.rests.rest(name)
    }
    nonisolated static let rests = PageTranslationRests()

    /// What pages are made with; a preview answers without a network.
    func tools() throws -> PageTranslation.Tools {
        #if DEBUG
        if PageTranslationPreview.active {
            let made: [any PageTranslator] = PageTranslationPreview.translator.map { [$0] } ?? [PageTranslationPreview.Full(), PageTranslationPreview.Made()]
            return .init(turns: PageTranslationTurns(made, rests: Self.rests), archive: Self.archive) { page, _ in PageTranslationPreview.lines(on: page) }
        }
        #endif
        return .init(turns: PageTranslationTurns(try translators(), rests: Self.rests), archive: Self.archive)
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
