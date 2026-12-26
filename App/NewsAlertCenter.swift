import SwiftUI
import UserNotifications
import BackgroundTasks
import AnimeCore

/// "Alerts for your library": a notification when a series someone follows is in
/// the news. Off until it is turned on, and everything happens on this device.
@MainActor final class NewsAlertCenter: ObservableObject {
    static let shared = NewsAlertCenter()
    nonisolated static let task = "com.animecompanion.ios.news"
    private static let stateKey = "news.libraryAlerts.v1", titlesKey = "news.libraryAlerts.titles.v1"
    @Published private(set) var isOn: Bool
    /// The story of a notification that was just tapped.
    @Published var opened: URL?
    /// Counts taps, so the app goes to News once for each.
    @Published private(set) var taps = 0
    func tapped(_ story: URL) { opened = story; taps += 1 }
    private var checking = false
    private static let isPreview: Bool = {
        #if DEBUG
        return ProcessInfo.processInfo.arguments.contains { $0.hasPrefix("--ui-") }
        #else
        return false
        #endif
    }()
    /// The names of followed series, kept for a check while the app is closed.
    private struct Name: Codable { let title: String; let aliases: [String] }

    private init() {
        if Self.isPreview, !ProcessInfo.processInfo.arguments.contains("--ui-news-keep-state") { UserDefaults.standard.removeObject(forKey: Self.stateKey) }
        isOn = UserDefaults.standard.data(forKey: Self.stateKey) != nil
    }
    /// False when notifications are not allowed for the app.
    func turnOn() async -> Bool {
        if !Self.isPreview {
            guard (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) == true else { return false }
        }
        keep(NewsAlerts()); isOn = true
        return true
    }
    func turnOff() {
        isOn = false
        for key in [Self.stateKey, Self.titlesKey] { UserDefaults.standard.removeObject(forKey: key) }
        if !Self.isPreview { BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: Self.task) }
    }
    /// Asks iOS for a moment later on. It decides when, by how often the app is used.
    func schedule() {
        guard isOn, !Self.isPreview else { return }
        let request = BGAppRefreshTaskRequest(identifier: Self.task)
        request.earliestBeginDate = Date(timeIntervalSinceNow: 3 * 3_600)
        try? BGTaskScheduler.shared.submit(request)
    }
    func checkInBackground() async {
        schedule()
        await check(using: NewsClient(), library: nil)
    }
    /// Without a library, the names kept at the last visit are used.
    func check(using news: NewsClient, library: [NewsLibraryTitle]?) async {
        guard isOn, !checking, !Self.isPreview else { return }
        checking = true
        defer { checking = false }
        if let library, !library.isEmpty { remember(library) }
        guard let snapshot = try? await news.snapshot(), isOn, !Task.isCancelled else { return }
        var state = UserDefaults.standard.data(forKey: Self.stateKey).flatMap { try? JSONDecoder().decode(NewsAlerts.self, from: $0) } ?? NewsAlerts()
        let preferences: NewsPreferences = saved("news.preferences.v1") ?? NewsPreferences()
        let reader: NewsReaderState = saved("news.reader.v1") ?? NewsReaderState()
        let names = remembered
        let (alerts, after) = await Task.detached(priority: .utility) { [state] in
            var state = state
            return (state.take(from: snapshot.articles, preferences: preferences, reader: reader, library: NewsLibrary(names)), state)
        }.value
        guard isOn else { return }
        state = after; keep(state)
        for alert in alerts {
            let content = UNMutableNotificationContent()
            content.title = alert.title; content.body = alert.article.title; content.sound = .default
            content.threadIdentifier = "news"; content.userInfo = ["news": alert.article.url.absoluteString]
            try? await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "news." + NewsFeed.storyKey(alert.article), content: content, trigger: nil))
        }
    }
    private func keep(_ state: NewsAlerts) { UserDefaults.standard.set(try? JSONEncoder().encode(state), forKey: Self.stateKey) }
    private func remember(_ library: [NewsLibraryTitle]) {
        UserDefaults.standard.set(try? JSONEncoder().encode(library.prefix(3_000).map { Name(title: $0.title, aliases: $0.aliases) }), forKey: Self.titlesKey)
    }
    private var remembered: [NewsLibraryTitle] {
        let names = UserDefaults.standard.data(forKey: Self.titlesKey).flatMap { try? JSONDecoder().decode([Name].self, from: $0) } ?? []
        return names.map { NewsLibraryTitle(title: $0.title, aliases: $0.aliases) }
    }
    private func saved<T: Decodable>(_ key: String) -> T? {
        UserDefaults.standard.string(forKey: key).flatMap { try? JSONDecoder().decode(T.self, from: Data($0.utf8)) }
    }
}
