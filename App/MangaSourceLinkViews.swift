import SwiftUI
import AnimeCore

/// The source a linked series reads from. The whole card opens the sources
/// sheet, which compares, switches, opens and removes it.
struct LinkedSourceCard: View {
    @EnvironmentObject private var reading: MangaReadingStore
    @EnvironmentObject private var extensions: MangaExtensionStore
    @EnvironmentObject private var contentPreferences: AppStore
    let title: MangaTitleReference
    let chapters: [SourceMangaChapter]
    @ObservedObject var loader: LinkedSourcesLoader
    let openSources: () -> Void

    var body: some View {
        let set = SeriesSourceSet(titleID: title.id, title: title, chapters: chapters, reading: reading,
                                  showMature: contentPreferences.mangaBakaContent.allowsMatureSources)
        let hint = set.hint(for: title.id)
        Button(action: openSources) {
            HStack(spacing: 16) {
                MangaCover(title: title, width: 54).frame(width: 54, height: 80)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                    .overlay(alignment: .bottomTrailing) {
                        SourceIcon(source: title.source, size: 24)
                            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.black.opacity(0.35))).offset(x: 7, y: 7)
                    }.padding(.bottom, 4)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Reading from").font(.caption.weight(.semibold)).foregroundStyle(LinkStyle.tint)
                        .textCase(.uppercase).tracking(0.5)
                    HStack(spacing: 6) {
                        Text(title.source.name).font(.headline).lineLimit(1)
                        SourceCount(count: set.sources.count)
                        if loader.busy { ProgressView().controlSize(.mini) }
                    }
                    Text(hint.notable ? hint.text : title.manga.title).font(.subheadline)
                        .foregroundStyle(hint.notable ? MangaStyle.accent : .secondary).lineLimit(2).multilineTextAlignment(.leading)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.up.chevron.down").font(.footnote.weight(.bold)).foregroundStyle(.secondary)
            }
            .padding(16).foregroundStyle(.primary)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: 20))
            .overlay(RoundedRectangle(cornerRadius: 20).strokeBorder(LinkStyle.tint.opacity(0.22), lineWidth: 1))
            .contentShape(RoundedRectangle(cornerRadius: 20))
        }
        .buttonStyle(.plain)
        .modifier(SourceMenuDescription(name: title.source.name, count: set.sources.count, hint: hint.text))
        .task(id: set.group?.members ?? []) { await loader.checkOthers(than: title, in: set, extensions: extensions, reading: reading) }
    }
}

/// Offered on a source page that was opened to find a source for a MangaBaka
/// entry: use this one. Nothing shows once it's linked.
struct MangaSourceLinkControl: View {
    @EnvironmentObject private var extensions: MangaExtensionStore
    @EnvironmentObject private var account: MangaBakaStore
    @EnvironmentObject private var links: MangaSourceLinkStore
    @EnvironmentObject private var reading: MangaReadingStore
    @EnvironmentObject private var contentPreferences: AppStore
    let title: MangaTitleReference
    let requestedTarget: MangaSourceLinkTarget?
    var chapters: [SourceMangaChapter] = []
    @State private var chosen: MangaSourceLinkTarget?
    @State private var choosing = false
    @State private var saving = false
    @State private var request: SeriesSaveRequest?
    /// Set when the picker linked a series, to save it once the picker closes.
    @State private var savePending: MangaBakaLinkChoice?
    /// The entry to offer, unless this series already has it.
    private var target: MangaSourceLinkTarget? {
        guard account.connected, let accountID = account.profile?.id,
              let value = chosen ?? requestedTarget, value.accountID == accountID else { return nil }
        if let link = links.link(for: value), reading.memberIDs(of: title.id).contains(link.title.id) { return nil }
        return value
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let target { offer(target, current: links.link(for: target)) }
            if let error = links.error { Text(error).font(.caption).foregroundStyle(.orange) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(target == nil ? 0 : 14)
        .background(target == nil ? Color.clear : Theme.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .accessibilityElement(children: .contain).accessibilityIdentifier("manga-library-link-control")
        .task { await links.load() }
        .sheet(isPresented: $choosing, onDismiss: {
            guard let choice = savePending else { return }
            savePending = nil
            Task { await finish(choice) }
        }) {
            AppNavigationStack { MangaBakaLinkSheet(title: title) { chosen = $0.target; savePending = $0 } }
        }
        .seriesSaveSheet($request)
    }
    @ViewBuilder private func offer(_ target: MangaSourceLinkTarget, current: MangaSourceLink?) -> some View {
        Text(target.title).font(.subheadline.bold()).lineLimit(2)
        if let current { Text("Linked to " + current.title.source.name + " now").font(.caption).foregroundStyle(.secondary) }
        if let current {
            Button {
                saving = true
                Task { await finish(.init(target: target, saves: true, joins: current.title)); saving = false }
            } label: { Label("Add beside \(current.title.source.name)", systemImage: "square.3.layers.3d").font(.subheadline.weight(.semibold)) }
                .buttonStyle(.borderedProminent).buttonBorderShape(.capsule).tint(MangaStyle.accent).foregroundStyle(Theme.onAccent)
                .disabled(saving || links.loading || links.unreadable).accessibilityIdentifier("manga-link-source-alongside")
        }
        HStack(spacing: 10) {
            Button {
                saving = true
                Task {
                    if await links.setSource(title, for: target) { await finish(.init(target: target, saves: true, joins: nil)) }
                    saving = false
                }
            } label: {
                Label(saving ? "Saving link…" : current == nil ? "Use this reading source" : "Replace linked source", systemImage: "link.badge.plus")
                    .font(.subheadline.weight(.semibold))
            }
            .buttonStyle(.borderedProminent).buttonBorderShape(.capsule).tint(MangaStyle.accent).foregroundStyle(Theme.onAccent)
            .disabled(saving || links.loading || links.unreadable).accessibilityIdentifier("manga-link-source-to-entry")
            Button("Other entry…") { choosing = true }.font(.caption).accessibilityLabel("Choose a different library entry")
        }
    }
    private func finish(_ choice: MangaBakaLinkChoice) async {
        request = await reading.finishLink(choice, title: title, chapters: chapters, extensions: extensions,
                                           showMature: contentPreferences.mangaBakaContent.allowsMatureSources)
    }
}

struct MangaSourceLinkBadge: View {
    @EnvironmentObject private var account: MangaBakaStore
    @EnvironmentObject private var links: MangaSourceLinkStore
    let series: MangaBakaSeries
    var body: some View {
        if let target = account.sourceLinkTarget(for: series), let link = links.link(for: target) {
            LinkedPill(text: link.title.source.name, compact: true)
                .accessibilityLabel("Linked to \(link.title.source.name)")
        }
    }
}

struct MangaLibrarySourceMenu: View {
    @EnvironmentObject private var account: MangaBakaStore
    @EnvironmentObject private var links: MangaSourceLinkStore
    @Environment(\.stackNavigator) private var navigator
    let series: MangaBakaSeries
    var body: some View {
        if series.type != "novel", let target = account.sourceLinkTarget(for: series) {
            if let link = links.link(for: target) {
                Button { navigator?.open(LinkedMangaRoute(link: link)) } label: { Label("Continue reading", systemImage: "play.fill") }
                Button { navigator?.findReadingSource(for: series, linkingTo: target) } label: {
                    Label("Change linked source", systemImage: "link")
                }
            } else {
                Button { navigator?.findReadingSource(for: series, linkingTo: target) } label: {
                    Label("Find a reading source", systemImage: "magnifyingglass")
                }
            }
        }
    }
}
