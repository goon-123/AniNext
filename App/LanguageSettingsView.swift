import SwiftUI
import AnimeCore

/// A language AniNext speaks. iOS picks it from the device's languages; a choice made
/// here is kept where iOS keeps its own for one app, so both show the same.
struct AppLanguage: Identifiable, Equatable {
    /// The name of its folder in the app, such as "es" or "pt-BR".
    let id: String
    /// Its own name for itself: "Español".
    var title: String {
        let name = Locale(identifier: id).localizedString(forIdentifier: id) ?? id
        return name.prefix(1).uppercased() + name.dropFirst()
    }

    static let all: [AppLanguage] = Bundle.main.localizations.filter { $0 != "Base" }.map(AppLanguage.init)
        .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    /// What the app is showing now.
    static var current: AppLanguage { AppLanguage(id: Bundle.main.preferredLocalizations.first ?? "en") }

    private static let key = "AppleLanguages"
    private static var saved: [String]? {
        Bundle.main.bundleIdentifier.flatMap { UserDefaults.standard.persistentDomain(forName: $0)?[key] as? [String] }
    }
    /// The one picked for AniNext; nil follows the device.
    static var chosen: AppLanguage? {
        guard let saved, !saved.isEmpty else { return nil }
        return Bundle.preferredLocalizations(from: all.map(\.id), forPreferences: saved).first.map(AppLanguage.init)
    }
    static func choose(_ language: AppLanguage?) {
        if let language { UserDefaults.standard.set([language.id], forKey: key) }
        else { UserDefaults.standard.removeObject(forKey: key) }
    }
    /// What the app will show the next time it opens.
    static var next: AppLanguage {
        if let chosen { return chosen }
        return Bundle.preferredLocalizations(from: all.map(\.id), forPreferences: UserDefaults.standard.stringArray(forKey: key)).first.map(AppLanguage.init) ?? current
    }
}

struct LanguageSettingsView: View {
    @State private var chosen = AppLanguage.chosen
    var body: some View {
        Form {
            if AppLanguage.next != .current {
                Section {
                    Label("Close AniNext and open it again to see it in \(AppLanguage.next.title).", systemImage: "arrow.clockwise.circle.fill")
                        .foregroundStyle(Theme.accent).accessibilityIdentifier("language-reopen")
                }
            }
            Section {
                row(nil, title: L("Same as this device"), id: "device")
                ForEach(AppLanguage.all) { row($0, title: $0.title, id: $0.id) }
            } footer: {
                Text("Titles, descriptions, reviews and news stay in the language their websites send them in.")
            }
        }.navigationTitle(SettingsPage.language.title).navigationBarTitleDisplayMode(.inline)
    }
    private func row(_ language: AppLanguage?, title: String, id: String) -> some View {
        Button { AppLanguage.choose(language); chosen = language } label: {
            HStack {
                Text(title).foregroundStyle(Color.primary)
                Spacer()
                if chosen == language { Image(systemName: "checkmark").fontWeight(.semibold).foregroundStyle(Theme.accent) }
            }.contentShape(Rectangle())
        }.accessibilityAddTraits(chosen == language ? .isSelected : []).accessibilityIdentifier("language-" + id)
    }
}
