import SwiftUI
import AnimeCore

// Pieces of the source lists on iPhone. The page itself is in MySources.swift.

/// How the iPhone lists its sources. Shares its key with iPad's groups.
enum PhoneSourceOrder: String, CaseIterable {
    case alphabetical, recent, language, extensionPackage
    static let storageKey = "manga.sources.grouping"
    /// A row is an extension on iPhone, so there is nothing to group by it.
    static let offered: [PhoneSourceOrder] = [.alphabetical, .recent, .language]
    var label: String {
        switch self {
        case .alphabetical, .extensionPackage: return L("By name")
        case .recent: return L("Recently used")
        case .language: return L("By language")
        }
    }
}

extension MangaExtensionStore {
    /// Every source that is on, by name.
    func listedSources(mature: Bool) -> [MangaSourceReference] {
        state.installations.filter { $0.enabled && (mature || !$0.descriptor.adult) }
            .flatMap { entry in entry.activeSources.map { MangaSourceReference(installation: entry, source: $0) } }
            .sorted {
                let order = $0.name.localizedStandardCompare($1.name)
                return order == .orderedSame ? $0.language < $1.language : order == .orderedAscending
            }
    }
}

struct PhoneSourceIcon: View {
    @EnvironmentObject private var extensions: MangaExtensionStore
    let source: MangaSourceReference
    let size: CGFloat
    var cornerRadius: CGFloat = 10
    var body: some View {
        if let entry = extensions.installed(source.extensionID)?.descriptor { MangaExtensionIcon(entry: entry, size: size, cornerRadius: cornerRadius) }
        else { Image(systemName: "book.closed").frame(width: size, height: size) }
    }
}

/// What holding a source offers.
struct PhoneSourceMenu: View {
    @EnvironmentObject private var extensions: MangaExtensionStore
    @EnvironmentObject private var reading: MangaReadingStore
    let source: MangaSourceReference
    /// Menus don't get the page's own environment.
    let navigator: StackNavigator?
    var body: some View {
        let pinned = reading.state.pinnedSources.contains(source.id)
        Button(pinned ? "Unpin" : "Pin to top", systemImage: pinned ? "pin.slash" : "pin") { Task { await reading.pin(source) } }
        if let entry = extensions.installed(source.extensionID) {
            Button("Settings and languages", systemImage: "gearshape") { navigator?.open { MangaExtensionDetailView(store: extensions, descriptor: entry.descriptor) } }
            Button("Check that it works", systemImage: "stethoscope") { navigator?.open { MangaSourceBatchCheckView(sources: [source]) } }
            Button("Turn off \(entry.descriptor.name)", systemImage: "pause.circle") { Task { await extensions.setEnabled(entry.id, false) } }.disabled(extensions.busy)
        }
        if let url = URL(string: source.homeURL), url.scheme == "https" { Link(destination: url) { Label("Open website", systemImage: "safari") } }
        Divider()
        Button("Manage sources", systemImage: "puzzlepiece.extension") { navigator?.open { MySourcesView() } }
    }
}
