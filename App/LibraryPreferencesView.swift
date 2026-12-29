import SwiftUI
import AnimeCore

/// My Library's page in Settings. Its own options hold what changes more often.
struct LibraryPreferencesView: View {
    @AppStorage(LibraryLook.storageKey) private var look = LibraryLook.matching.rawValue
    var body: some View {
        Form {
            Section {
                Picker("Layout", selection: Binding(get: { LibraryLook(saved: look) }, set: { look = $0.rawValue })) {
                    Text("Same as the view").tag(LibraryLook.matching)
                    Text("Shelves (iPhone)").tag(LibraryLook.shelves)
                    Text("Wall of covers (iPad)").tag(LibraryLook.wall)
                    Text("Grid").tag(LibraryLook.grid)
                }.accessibilityIdentifier("settings-library-look")
                LibraryMarksPicker().accessibilityIdentifier("settings-library-marks")
            } footer: {
                Text("A green dot and DUB on each cover, or words under the title with nothing on the picture. Both are also in My Library's own options.")
            }
            Section {
                ForEach(LibraryScope.allCases) { scope in
                    if scope == .anime { LibraryDefaultPicker(scope: scope).settingsAnchor(.libraryStart) }
                    else { LibraryDefaultPicker(scope: scope) }
                }
            } header: { Text("Open each library on") } footer: {
                Text("You can browse another status at any time. Sort order and direction are saved separately for Anime, MangaBaka and All stories.")
            }
            SavedCategoryPreferenceSection()
        }.navigationTitle(SettingsPage.library.title).navigationBarTitleDisplayMode(.inline)
    }
}

struct LibraryDefaultPicker: View {
    let scope: LibraryScope
    @AppStorage private var saved: String
    init(scope: LibraryScope) {
        self.scope = scope
        _saved = AppStorage(wrappedValue: scope.initialStatus, scope.defaultStatusKey)
    }
    var body: some View {
        Picker(scope.label, selection: $saved) {
            ForEach(scope.statuses) { Text($0.label).tag($0.id) }
        }.accessibilityIdentifier("library-default-" + scope.rawValue)
    }
}

