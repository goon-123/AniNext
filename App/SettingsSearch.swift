import SwiftUI
import UIKit
import AnimeCore

/// A Settings page, and the row to point out on it when search opened it.
struct SettingsRoute: Hashable {
    let page: SettingsPage
    var anchor: SettingsAnchor? = nil
}

private struct SettingsHighlightKey: EnvironmentKey { static let defaultValue: SettingsAnchor? = nil }
extension EnvironmentValues {
    /// The row a search result pointed at, for a moment after its page opens.
    var settingsHighlight: SettingsAnchor? {
        get { self[SettingsHighlightKey.self] }
        set { self[SettingsHighlightKey.self] = newValue }
    }
}

private struct SettingsAnchorRow: ViewModifier {
    @Environment(\.settingsHighlight) private var highlight
    let anchor: SettingsAnchor
    /// What stands behind the row otherwise. Nil is the list's own.
    var ground: Color? = nil
    /// Off for a row of several choices, where it would read each of them as chosen.
    var announces = true
    func body(content: Content) -> some View {
        let on = highlight == anchor
        content.id(anchor)
            .listRowBackground(on ? AnyView(Theme.surface.overlay(Theme.accent.opacity(0.28))) : ground.map { AnyView($0) })
            .accessibilityAddTraits(on && announces ? .isSelected : [])
    }
}
extension View {
    /// Marks a settings row that search can scroll to and highlight.
    func settingsAnchor(_ anchor: SettingsAnchor, ground: Color? = nil, announces: Bool = true) -> some View {
        modifier(SettingsAnchorRow(anchor: anchor, ground: ground, announces: announces))
    }
    /// For one row of several made in a loop.
    @ViewBuilder func settingsAnchor(_ anchor: SettingsAnchor, when marks: Bool) -> some View {
        if marks { modifier(SettingsAnchorRow(anchor: anchor)) } else { self }
    }
}

/// Scrolls to the row search asked for once the page is in, and highlights it briefly.
struct SettingsHighlighter<Page: View>: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let anchor: SettingsAnchor?
    @ViewBuilder let page: () -> Page
    @State private var shown: SettingsAnchor?
    @State private var done = false
    var body: some View {
        ScrollViewReader { proxy in
            page().environment(\.settingsHighlight, shown)
                .task {
                    guard let anchor, !done else { return }
                    // Lists can only scroll to a row after the page has laid out.
                    do { try await Task.sleep(for: .milliseconds(450)) } catch { return }
                    done = true
                    withAnimation(AppMotion.content(reduceMotion)) { proxy.scrollTo(anchor, anchor: .center); shown = anchor }
                    try? await Task.sleep(for: .seconds(2.5))
                    withAnimation(.easeOut(duration: 0.4)) { shown = nil }
                }
        }
    }
}

/// Settings found by name, description or another word for them. Tapping one
/// opens its page at that row.
struct SettingsSearchResults: View {
    let query: String
    var body: some View {
        let found = SettingsIndex.search(query, tablet: PhoneDesign.wide)
        List {
            ForEach(found) { item in
                SettingsLink(route: SettingsRoute(page: item.page, anchor: item.anchor)) {
                    HStack(spacing: 12) {
                        SettingsPageIcon(page: item.page.category ?? item.page)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.title)
                            Text(item.detail).font(.caption).foregroundStyle(.secondary)
                            if !item.path.isEmpty { Text(item.path).font(.caption2).foregroundStyle(.tertiary) }
                        }.padding(.vertical, 2)
                    }
                }.accessibilityIdentifier("settings-result-" + (item.anchor?.rawValue ?? item.page.rawValue))
            }
        }
        .overlay { if found.isEmpty { ContentUnavailableView.search(text: query) } }
        .accessibilityIdentifier("settings-results")
    }
}

struct SettingsPageIcon: View {
    let page: SettingsPage
    var body: some View {
        Image(systemName: page.symbol).font(.body.weight(.semibold)).foregroundStyle(Theme.accent)
            .frame(width: 34, height: 34).background(Theme.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
            .accessibilityHidden(true)
    }
}

extension SettingsPage {
    var symbol: String {
        switch self {
        case .accounts: return "person.crop.circle"
        case .appearance: return "paintpalette"
        case .videoSources: return "tv"
        case .tv: return "tv.badge.wifi"
        case .player: return "play.rectangle"
        case .readingExtensions: return "puzzlepiece.extension"
        case .reader: return "book"
        case .homeExplore: return "house"
        case .library: return "books.vertical"
        case .content: return "bubble.left.and.bubble.right"
        case .sync: return "arrow.triangle.2.circlepath"
        case .storage: return "internaldrive"
        case .language: return "globe"
        case .setupGuide: return "sparkles"
        case .about: return "info.circle"
        case .gridDensity: return "square.grid.3x3"
        case .seriesAppearance: return "rectangle.on.rectangle"
        case .navigation: return "rectangle.bottomthird.inset.filled"
        case .tabletLayout: return "ipad.and.iphone"
        case .pageDesigns: return "rectangle.3.group"
        case .cloudstream: return "flask"
        default: return "gearshape"
        }
    }
}

/// Titles per row and cover size for every grid, with a sample that follows them.
struct GridDensitySettingsView: View {
    @AppStorage("library.shared.grid.minimum.v1") private var minimum = 140.0
    var body: some View {
        Form {
            Section {
                VStack(alignment: .leading, spacing: 12) {
                    HStack { Text("Cover size"); Spacer(); Text("\(Int(minimum)) pt").monospacedDigit().foregroundStyle(.secondary) }
                    Slider(value: $minimum, in: 100...260, step: 10).accessibilityLabel("Cover size")
                        .accessibilityValue("\(Int(minimum)) points").accessibilityIdentifier("settings-grid-size")
                    GridDensityPreview(minimum: minimum)
                }.padding(.vertical, 5)
            } header: { Text("Automatic grids") } footer: { Text("Grids set to Automatic fit as many covers of this size as they can.") }
            Section {
                LibraryGridSettings(regular: PhoneDesign.wide)
            } header: { Text("Titles per row") } footer: { Text("Each page keeps its own choice. You can also pinch any grid.") }
        }.navigationTitle(SettingsPage.gridDensity.title).navigationBarTitleDisplayMode(.inline)
    }
}

/// One row of a grid at this cover size, drawn to scale.
private struct GridDensityPreview: View {
    let minimum: Double
    @State private var width: CGFloat = 0
    var body: some View {
        let spacing = 14.0
        // The page's margins are narrower than this row's.
        let count = max(1, Int((Double(width) + 40 + spacing) / (minimum + spacing)))
        HStack(spacing: 8) {
            ForEach(0..<count, id: \.self) { index in
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(LinearGradient(colors: [Theme.accent.opacity(index.isMultiple(of: 2) ? 0.55 : 0.35), Theme.accent.opacity(0.15)],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                    .aspectRatio(0.68, contentMode: .fit).frame(maxHeight: 190)
            }
        }
        .frame(maxWidth: .infinity)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .animation(.snappy(duration: 0.25), value: count)
        .accessibilityElement().accessibilityLabel("Preview, \(count) per row")
    }
}

/// Reader preferences outside the reader; the same ones its own settings change.
struct ReaderSettingsView: View {
    @EnvironmentObject private var reading: MangaReadingStore
    @State private var preferences = WebtoonPreferences()
    @State private var loaded = false
    var body: some View {
        Form { WebtoonSettingsSections(preferences: $preferences) }
            .disabled(!loaded)
            .navigationTitle(SettingsPage.reader.title).navigationBarTitleDisplayMode(.inline)
            .task {
                guard !loaded else { return }
                await reading.load()
                preferences = reading.state.preferences
                loaded = true
            }
            // Sliders send many values; the last one is saved.
            .task(id: preferences) {
                guard loaded, preferences != reading.state.preferences else { return }
                do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
                await reading.preferences(preferences)
            }
            .onDisappear {
                guard loaded, preferences != reading.state.preferences else { return }
                let value = preferences
                Task { await reading.preferences(value) }
            }
            .accessibilityIdentifier("reader-settings")
    }
}

/// Downloaded videos, and what's cached on this device.
struct StorageSettingsView: View {
    @ObservedObject private var downloads = OfflineDownloadStore.shared
    @AppStorage(AppTabPreferences.storageKey) private var tabsSaved = AppTabPreferences().saved
    @State private var clearing = false
    @State private var cleared = false
    var body: some View {
        Form {
            Section {
                PageLink { DownloadsView() } label: {
                    LabeledContent { Text(size) } label: { Label("Saved videos", systemImage: "arrow.down.circle") }
                }.settingsAnchor(.savedVideos).accessibilityIdentifier("settings-downloads")
                Toggle("Use mobile data", isOn: $downloads.allowsCellular).accessibilityIdentifier("downloads-allow-cellular")
                Toggle("Show the Downloads tab", isOn: Binding(get: {
                    AppTabPreferences(saved: tabsSaved).visible.contains(.downloads)
                }, set: { shown in
                    var tabs = AppTabPreferences(saved: tabsSaved); tabs.setVisible(.downloads, shown); tabsSaved = tabs.saved
                })).accessibilityIdentifier("downloads-show-in-dock")
                NavigationLink(value: SettingsRoute(page: .downloads)) { Text(SettingsPage.downloads.title) }.accessibilityIdentifier("settings-downloads-help")
            } header: { Text("Downloads") } footer: { Text("The tab changes when Settings closes. Your downloads are always here too.") }
            Section {
                Button(action: clear) {
                    HStack {
                        Label(cleared ? "Image cache cleared" : "Clear image cache", systemImage: cleared ? "checkmark" : "photo.stack")
                        Spacer()
                        if clearing { ProgressView() }
                    }
                }.disabled(clearing || cleared).settingsAnchor(.imageCache).accessibilityIdentifier("settings-clear-images")
            } header: { Text("Pictures") } footer: {
                Text("Covers and pages you've viewed load again when needed. Covers of saved series, downloads and progress are kept.")
            }
        }.navigationTitle(SettingsPage.storage.title).navigationBarTitleDisplayMode(.inline)
            .accessibilityIdentifier("storage-settings")
    }
    private var size: String {
        let bytes = downloads.items.reduce(Int64(0)) { $0 + $1.received }
        return bytes == 0 ? L("None") : bytes.formatted(.byteCount(style: .file))
    }
    private func clear() {
        clearing = true
        Task {
            URLCache.shared.removeAllCachedResponses()
            await ArtworkPipeline.shared.clearBrowsing()
            await MangaImagePipeline.shared.clearMemory()
            await MangaImagePipeline.covers.clearMemory()
            clearing = false; cleared = true
        }
    }
}
