import AuthenticationServices
import Security
import UIKit
import AnimeCore

enum AppConfiguration {
    static let callback = URL(string: "animecompanion://oauth/anilist")!
    /// The app ID the person typed, or the one that comes with AniNext.
    static var clientID: String? { ownClientID ?? bundledClientID }
    /// Only for people who registered an app of their own on AniList.
    static var ownClientID: String? {
        get { number(UserDefaults.standard.string(forKey: "anilist.clientID")) }
        set { UserDefaults.standard.set(number(newValue), forKey: "anilist.clientID") }
    }
    /// The public number of AniNext's registration on AniList (project.yml). It isn't a secret:
    /// AniList shows it in the address of its sign-in page.
    static var bundledClientID: String? {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("--ui-anilist-app") { return "1" }
        #endif
        return number(Bundle.main.object(forInfoDictionaryKey: "AniListClientID").map { "\($0)" })
    }
    private static func number(_ text: String?) -> String? {
        guard let text = text?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty, Int(text) != nil else { return nil }
        return text
    }
}

enum KeychainTokenStore {
    private static let base: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "com.animecompanion.anilist", kSecAttrAccount as String: "oauth"]
    static func load() throws -> OAuthToken? {
        var query = base; query[kSecReturnData as String] = true; query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data else { throw ServiceError.message(L("Unable to read the saved AniList connection.")) }
        return try JSONDecoder().decode(OAuthToken.self, from: data)
    }
    static func save(_ token: OAuthToken) throws {
        let data = try JSONEncoder().encode(token)
        let updates = [kSecValueData as String: data] as CFDictionary
        let status = SecItemUpdate(base as CFDictionary, updates)
        if status == errSecItemNotFound {
            var query = base
            query[kSecValueData as String] = data
            query[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            guard SecItemAdd(query as CFDictionary, nil) == errSecSuccess else { throw ServiceError.message(L("Unable to save the AniList connection securely.")) }
        } else if status != errSecSuccess { throw ServiceError.message(L("Unable to update the saved AniList connection.")) }
    }
    static func delete() throws {
        let status = SecItemDelete(base as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw ServiceError.message(L("Unable to remove the saved connection.")) }
    }
}

@MainActor
final class AuthSession: NSObject, ASWebAuthenticationPresentationContextProviding {
    private var session: ASWebAuthenticationSession?
    func cancel() { session?.cancel(); session = nil }
    func signIn(clientID: String) async throws -> OAuthToken {
        guard session == nil else { throw ServiceError.message(L("AniList sign-in is already open.")) }
        let state = UUID().uuidString
        var url = URLComponents(string: "https://anilist.co/api/v2/oauth/authorize")!
        // Keep the registered redirect URI; state binds the callback to this sign-in attempt.
        // The registered AniList application decides which redirect URI receives the token.
        url.queryItems = [
            URLQueryItem(name: "client_id", value: clientID),
            URLQueryItem(name: "response_type", value: "token"),
            URLQueryItem(name: "state", value: state)
        ]
        return try await withCheckedThrowingContinuation { continuation in
            let web = ASWebAuthenticationSession(url: url.url!, callbackURLScheme: AppConfiguration.callback.scheme) { callback, error in
                Task { @MainActor in
                    self.session = nil
                    if let error { continuation.resume(throwing: error); return }
                    guard let callback else { continuation.resume(throwing: ServiceError.invalidResponse); return }
                    do { continuation.resume(returning: try OAuthCallback.parse(callback, expectedRedirect: AppConfiguration.callback, expectedState: state)) }
                    catch { continuation.resume(throwing: error) }
                }
            }
            web.presentationContextProvider = self
            web.prefersEphemeralWebBrowserSession = false
            session = web
            if !web.start() { session = nil; continuation.resume(throwing: ServiceError.message(L("Could not open AniList sign-in."))) }
        }
    }
    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive }?.windows.first { $0.isKeyWindow } ?? ASPresentationAnchor()
    }
}
