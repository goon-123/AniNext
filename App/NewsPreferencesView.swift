import SwiftUI
import AnimeCore

struct NewsPreferencesView: View {
    @Environment(\.dismiss) private var dismiss
    @Binding var preferences: NewsPreferences
    @Binding var compact: Bool
    var showsAdult = false
    @ObservedObject private var alerts = NewsAlertCenter.shared
    @State private var mutedText = ""
    @State private var refused = false
    var body: some View {
        AppNavigationStack {
            Form {
                Section {
                    ForEach(NewsTopic.allCases.filter { $0 != .all }, id: \.self) { topic in
                        Toggle(isOn: Binding(get: { preferences.followedTopics.contains(topic) }, set: { enabled in
                            if enabled { preferences.followedTopics.insert(topic) } else { preferences.followedTopics.remove(topic) }
                        })) { Label(topic.label, systemImage: topic.symbol) }.accessibilityIdentifier("news-follow-\(topic.rawValue)")
                    }
                } header: { Text("Your interests") } footer: {
                    Text("For You combines these topics with title matches from your libraries. Dubs start followed. Topics are inferred from headlines and publisher categories.")
                }
                Section {
                    Toggle(isOn: Binding(get: { alerts.isOn }, set: { on in
                        if on { Task { if await !alerts.turnOn() { refused = true } } } else { alerts.turnOff() }
                    })) { Label("Alerts for your library", systemImage: "bell.badge") }.accessibilityIdentifier("news-library-alerts")
                } footer: { Text("A notification when a series in your library is in the news. AniNext looks when you open it, and in the background when iOS lets it, so an alert can come later than the story. Publishers and muted words below apply too.") }
                Section {
                    if showsAdult { Toggle("Show only Fapservice", isOn: $preferences.adultOnly).accessibilityIdentifier("news-enable-only-adult") }
                    ForEach(showsAdult ? NewsSource.allCases : NewsSource.standard, id: \.self) { toggle($0) }.disabled(showsAdult && preferences.adultOnly)
                } header: { Text("Publishers") } footer: {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Applies to Latest and For You. Your saved stories and history remain available.")
                        if showsAdult { Text("Fapservice is for adults (18+). It is here while adult anime is on, and never in notifications. Show only Fapservice leaves the others out while adult anime is on; with it off, News is as usual.") }
                    }
                }
                HomeNewsPublishers(preferences: $preferences, showsAdult: showsAdult)
                Section {
                    TextField("Words or phrases, separated by commas", text: $mutedText, axis: .vertical)
                        .lineLimit(3...5).textInputAutocapitalization(.never).autocorrectionDisabled()
                        .accessibilityIdentifier("news-muted-keywords")
                } header: { Text("Mute keywords") } footer: { Text("Hide matching words or phrases from Latest and For You. Saved and History stay searchable. This cannot guarantee spoiler-free headlines.") }
                Section("Appearance") { Toggle("Compact story layout", isOn: $compact).accessibilityIdentifier("news-compact-layout") }
                Section {
                    Text("Bookmarks save the headline, excerpt and link on this device. Full articles open on the original website and need an internet connection. Reading history and interests stay on this device.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }.navigationTitle("Customize News").navigationBarTitleDisplayMode(.inline)
                .onAppear { mutedText = preferences.mutedKeywords.joined(separator: ", ") }
                .onChange(of: mutedText) { _, value in
                    preferences.mutedKeywords = Array(value.components(separatedBy: CharacterSet(charactersIn: ",\n"))
                        .map { String($0.trimmingCharacters(in: .whitespacesAndNewlines).prefix(100)) }.filter { !$0.isEmpty }.prefix(30))
                }
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() }.accessibilityIdentifier("news-preferences-done") } }
        }.presentationDetents([.large])
            .alert("Notifications are off", isPresented: $refused) {
                Button("Open Settings") { if let url = URL(string: UIApplication.openNotificationSettingsURLString) { UIApplication.shared.open(url) } }
                Button("Not now", role: .cancel) {}
            } message: { Text("Allow notifications for AniNext in Settings to get these alerts.") }
    }
    private func toggle(_ source: NewsSource) -> some View {
        Toggle(source.label, isOn: Binding(get: { preferences.isOn(source) }, set: { preferences.turn(source, on: $0) })).accessibilityIdentifier("news-enable-\(source.rawValue)")
    }
}
