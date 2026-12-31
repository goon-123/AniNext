import SwiftUI
import UIKit
import AnimeCore

/// The iPhone has calmer pages of its own for Explore, My Library and Sources.
/// iPad has the ones with room for more. Settings can turn either on for either device.
enum PhoneDesign {
    static let onTablet: Bool = { UIDevice.current.userInterfaceIdiom == .pad }()
    /// Changes only in `refresh`, so a page never mixes the two.
    private(set) static var isOn = saved == .phone
    private static var saved: DeviceView { DeviceView(saved: UserDefaults.standard.string(forKey: DeviceView.storageKey), isTablet: onTablet) }
    /// iPad's pages on an iPad, with room for a sidebar and side-by-side pages.
    static var wide: Bool { onTablet && !isOn }
    /// The iPhone's pages on an iPad, which then lays out like one large iPhone.
    static var enlarged: Bool { onTablet && isOn }
    /// Takes up the view chosen in Settings. True when it changed.
    @MainActor static func refresh() -> Bool {
        let next = saved == .phone
        guard next != isOn else { return false }
        isOn = next; return true
    }
    /// My Library has its own choice.
    static var libraryShelves: Bool { shelves(UserDefaults.standard.string(forKey: LibraryLook.storageKey)) }
    /// So has Explore's Manga & Novels page.
    static var phoneReading: Bool { phoneReading(UserDefaults.standard.string(forKey: ReadingPageLook.storageKey)) }
    static func phoneReading(_ look: String?) -> Bool { ReadingPageLook(saved: look) == .tiles }
    static func shelves(_ look: String?) -> Bool { library(look) == .shelves }
    /// My Library's layout as it is drawn.
    static func library(_ look: String?) -> LibraryLook { LibraryLook(saved: look).resolved(in: isOn ? .phone : .tablet) }
}
private struct EnlargedPhoneView: ViewModifier {
    let applies: Bool
    func body(content: Content) -> some View {
        if applies { content.environment(\.horizontalSizeClass, .compact) } else { content }
    }
}
extension View {
    /// iPad then puts its tabs at the bottom and uses the iPhone's sizes.
    func enlargedPhoneView() -> some View { modifier(EnlargedPhoneView(applies: PhoneDesign.enlarged)) }
    /// One of the iPhone's pages, in the iPhone's sizes wherever it is.
    func phoneSizes() -> some View { modifier(EnlargedPhoneView(applies: PhoneDesign.onTablet)) }
}
extension ExploreSurface {
    /// Where Explore's anime page and its manga page keep their rows on this device.
    @MainActor static var animePage: Self { PhoneDesign.isOn ? .phoneAnime : .anime }
    @MainActor static var readingPage: Self { PhoneDesign.phoneReading ? .phoneReading : .reading }
    /// The iPhone's pages used to share iPad's arrangement: what was added or
    /// hidden there comes along once.
    @MainActor static func startPages() {
        if PhoneDesign.isOn { copyShared(to: .phoneAnime) }
        startReadingPage()
    }
    @MainActor static func startReadingPage() {
        let defaults = UserDefaults.standard
        guard PhoneDesign.phoneReading else {
            // iPad's manga page had its feeds in a row of links and as rows. They
            // are inside For you since build 248; the ones made before go there once.
            let flag = "explore.reading.feedsInForYou.v1"
            let feeds = DiscoveryFeeds(saved: defaults.string(forKey: DiscoveryFeeds.storageKey) ?? "").arranged.map(\.id)
            guard !defaults.bool(forKey: flag), !feeds.isEmpty else { return }
            var value = ExplorePreferences(surface: .reading, saved: defaults.string(forKey: Self.reading.storageKey) ?? "")
            value.gatherFeeds(feeds)
            defaults.set(value.saved, forKey: Self.reading.storageKey); defaults.set(true, forKey: flag)
            return
        }
        copyShared(to: .phoneReading)
    }
    private static func copyShared(to surface: ExploreSurface) {
        let defaults = UserDefaults.standard
        guard defaults.string(forKey: surface.storageKey) == nil, let saved = defaults.string(forKey: surface.shared.storageKey), !saved.isEmpty else { return }
        if let value = ExplorePreferences.phone(surface, from: ExplorePreferences(surface: surface.shared, saved: saved)) { defaults.set(value.saved, forKey: surface.storageKey) }
    }
}

// MARK: The header

/// Anime, and Manga & Novels, in Explore's header. The one on screen is
/// bright, with a line under it.
struct PhoneExploreTabs: View {
    let written: Bool
    let change: () -> Void
    var body: some View {
        ViewThatFits(in: .horizontal) {
            words(18, spacing: 20)
            words(17, spacing: 16)
            words(15, spacing: 12)
            words(15, spacing: 12, reading: L("Manga"))
        }.accessibilityElement(children: .contain).accessibilityIdentifier("explore-media-switch")
    }
    private func words(_ size: CGFloat, spacing: CGFloat, reading: String = L("Manga & Novels")) -> some View {
        HStack(spacing: spacing) {
            word(L("Anime"), size: size, selected: !written).accessibilityIdentifier("explore-media-anime")
            word(reading, size: size, selected: written).accessibilityLabel("Manga & Novels").accessibilityIdentifier("explore-media-written")
        }
    }
    private func word(_ title: String, size: CGFloat, selected: Bool) -> some View {
        Button { if !selected { change() } } label: {
            Text(title).font(.system(size: size, weight: .bold)).foregroundStyle(.primary.opacity(selected ? 1 : 0.72)).lineLimit(1).fixedSize()
                .frame(minHeight: 44)
                .overlay(alignment: .bottom) { if selected { Capsule().fill(Theme.accent).frame(height: 3).padding(.bottom, 6) } }
                .contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(selected ? [.isSelected, .isHeader] : [])
    }
}

// MARK: The top of a page

/// One of the tiles a page opens with.
struct PhoneKind: Identifiable {
    let id: String
    let title: String
    let detail: String
    let tint: Color
    /// Colors that stay calm under white words, for tiles and stacks.
    static let tints = [Color(red: 0.09, green: 0.25, blue: 0.25), Color(red: 0.15, green: 0.19, blue: 0.42), Color(red: 0.35, green: 0.13, blue: 0.19),
                        Color(red: 0.33, green: 0.23, blue: 0.09), Color(red: 0.09, green: 0.25, blue: 0.42), Color(red: 0.29, green: 0.12, blue: 0.36)]
    static let ground = Color(red: 0.157, green: 0.161, blue: 0.188)
}

/// The page's question over its tiles, two across.
struct PhoneGreeting<Route: Hashable>: View {
    let question: String
    let kinds: [PhoneKind]
    let covers: [String: HomeArtwork]
    let identifier: String
    let route: (PhoneKind) -> Route
    var body: some View {
        VStack(spacing: 18) {
            PhoneQuestion(text: question)
            PhoneKindGrid(kinds: kinds, covers: covers, identifier: identifier, route: route)
        }.padding(.horizontal, Spotlight.margin)
    }
}
struct PhoneQuestion: View {
    let text: String
    var body: some View {
        Text(text).wideText(28, relativeTo: .title).multilineTextAlignment(.center).lineLimit(2).minimumScaleFactor(0.8)
            .frame(maxWidth: .infinity).accessibilityAddTraits(.isHeader)
    }
}
struct PhoneKindGrid<Route: Hashable>: View {
    let kinds: [PhoneKind]
    let covers: [String: HomeArtwork]
    let identifier: String
    var across = 2
    let route: (PhoneKind) -> Route
    @Environment(\.dynamicTypeSize) private var textSize
    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: textSize.isAccessibilitySize ? 1 : across), spacing: 12) {
            ForEach(kinds) { kind in
                NavigationLink(value: route(kind)) { PhoneKindTile(kind: kind, cover: covers[kind.id]) }.buttonStyle(.plain)
                    .accessibilityLabel(kind.title + ", " + kind.detail)
                    .accessibilityIdentifier(identifier + kind.id)
            }
        }
    }
}
struct PhoneKindTile: View {
    let kind: PhoneKind
    let cover: HomeArtwork?
    /// One of three across.
    var small = false
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: small ? 16 : 18, style: .continuous)
        VStack(alignment: .leading, spacing: 2) {
            Spacer(minLength: 0)
            HStack(spacing: 8) {
                Text(kind.title).font(.headline.weight(.bold)).lineLimit(1).minimumScaleFactor(0.7)
                if !small { Image(systemName: "chevron.right").font(.footnote.weight(.bold)) }
            }
            Text(kind.detail).font(.footnote).foregroundStyle(.white.opacity(0.86)).lineLimit(1).minimumScaleFactor(0.7)
        }
        .foregroundStyle(.white).shadow(color: .black.opacity(0.5), radius: 3, y: 1)
        .padding(.horizontal, small ? 11 : 14).padding(.vertical, small ? 10 : 13).frame(maxWidth: .infinity, minHeight: small ? 92 : 112, alignment: .bottomLeading)
        .background {
            LinearGradient(stops: [.init(color: .clear, location: 0.3), .init(color: .black.opacity(0.62), location: 1)], startPoint: .top, endPoint: .bottom)
        }
        .background(alignment: .trailing) {
            if let cover {
                HomeCover(artwork: cover, width: small ? 60 : 86, cornerRadius: small ? 8 : 10).rotationEffect(.degrees(12)).offset(x: small ? 16 : 14, y: small ? -8 : 0).transition(.opacity)
            }
        }
        .background { LinearGradient(colors: [PhoneKind.ground, kind.tint], startPoint: .topLeading, endPoint: .trailing) }
        // One flat picture: the turned cover, the shades and the soft shadow
        // aren't put together again in every frame of a scroll.
        .drawingGroup()
        .clipShape(shape).contentShape(shape)
    }
}

/// A picture for each tile: a title of that kind the page has already, or the
/// most popular one there is. The next launch opens with the same pictures.
@MainActor final class PhoneKindCovers: ObservableObject {
    @Published private(set) var covers: [String: HomeArtwork] = [:]
    private struct Saved: Codable { let url: URL; let date: Date }
    private let page: String
    private var key = ""
    private var saved: [String: Saved] = [:]
    /// A tile gets a new picture once a day at most, and never while it is on the screen.
    private static let age: TimeInterval = 86_400
    init(_ page: String) { self.page = page }
    private var storageKey: String { "explore.tilePictures." + page + "." + key }

    /// Shows what the last launch had, before anything is loaded.
    func start(key: String) {
        guard self.key != key else { return }
        self.key = key
        saved = Self.read(storageKey)
        // After the content ratings changed: pictures anyone can see, until this page has its own.
        covers = Self.read(calmKey).merging(saved) { $1 }.mapValues { .picture($0.url) }
    }
    private var calmKey: String { "explore.tilePictures." + page + ".calm" }
    private static func read(_ key: String) -> [String: Saved] {
        UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode([String: Saved].self, from: $0) } ?? [:]
    }
    private static func isCalm(_ cover: HomeArtwork) -> Bool {
        switch cover {
        case .anime(let anime): return anime.isAdult == false
        case .series(let series): return series.contentRating == MangaBakaContentRating.safe.rawValue
        case .source, .picture: return false
        }
    }
    /// `known` wins; `find` is only asked for a tile that would stay empty, or
    /// whose picture is old, and not at all while the page still waits for titles
    /// (`complete`).
    func fill(_ ids: [String], key: String, known: [String: HomeArtwork], complete: Bool = true, find: @escaping @MainActor (String) async -> HomeArtwork?) async {
        start(key: key)
        let old = ids.filter { id in saved[id].map { Date().timeIntervalSince($0.date) > Self.age } ?? true }
        set(known.filter { old.contains($0.key) })
        guard complete else { return }
        for id in old where known[id] == nil {
            let cover = await find(id)
            guard !Task.isCancelled, self.key == key else { return }
            if let cover { set([id: cover]) }
        }
    }
    /// An empty tile shows its picture now, any other one from the next launch on.
    private func set(_ found: [String: HomeArtwork]) {
        guard !found.isEmpty else { return }
        let empty = found.filter { covers[$0.key] == nil }
        if !empty.isEmpty { covers.merge(empty) { shown, _ in shown } }
        for (id, cover) in found { if let url = cover.coverURL { saved[id] = Saved(url: url, date: Date()) } }
        if let data = try? JSONEncoder().encode(saved) { UserDefaults.standard.set(data, forKey: storageKey) }
        let calm = found.filter { Self.isCalm($0.value) }.compactMapValues { $0.coverURL.map { Saved(url: $0, date: Date()) } }
        if !calm.isEmpty, let data = try? JSONEncoder().encode(Self.read(calmKey).merging(calm) { $1 }) { UserDefaults.standard.set(data, forKey: calmKey) }
    }
}

// MARK: The end of a page

/// One row of the card that ends a page.
struct PhoneFootRow: View {
    let title: String
    var value: String? = nil
    var body: some View {
        HStack(spacing: 8) {
            Text(title).foregroundStyle(.primary)
            Spacer(minLength: 8)
            if let value { Text(value).font(.subheadline).foregroundStyle(.secondary).lineLimit(1) }
            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary).accessibilityHidden(true)
        }.padding(.horizontal, 16).frame(minHeight: 52).contentShape(Rectangle())
    }
}
/// The end of Manga & Novels: two settings, and who the catalog is from.
struct PhoneReadingFoot: View {
    let customize: () -> Void
    @State private var credits = false
    var body: some View {
        VStack(spacing: 8) {
            VStack(spacing: 0) {
                Button(action: customize) { PhoneFootRow(title: L("Customize this page")) }.buttonStyle(.plain)
                    .accessibilityLabel("Customize Explore").accessibilityIdentifier("explore-customize-page")
                Rectangle().fill(Spotlight.line).frame(height: 1).padding(.leading, 16).accessibilityHidden(true)
                MangaBakaContentButton(title: L("Content ratings"), row: true)
            }.background(Spotlight.panel, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            Button { credits = true } label: {
                Text("Catalog from MangaBaka, CC BY-NC-SA 4.0 · Credits").font(.footnote).foregroundStyle(.secondary).minimumScaleFactor(0.8)
                    .multilineTextAlignment(.center).frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityIdentifier("explore-credits")
        }
        .sheet(isPresented: $credits) {
            AppNavigationStack {
                Form { Section { MangaBakaAttribution(large: true).padding(.vertical, 6) }.listRowBackground(Theme.surface) }
                    .scrollContentBackground(.hidden).background(Theme.background.ignoresSafeArea())
                    .navigationTitle("Credits").navigationBarTitleDisplayMode(.inline)
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { credits = false }.accessibilityIdentifier("explore-credits-done") } }
            }.presentationDetents([.medium, .large])
        }
    }
}
