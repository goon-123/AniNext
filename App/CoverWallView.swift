import SwiftUI
import AnimeCore

// My Library's wall: covers from edge to edge with a hairline between them.
// Each cover carries its title and what comes next, and the first title in the
// chosen order stands twice as large as the rest.

// MARK: One cover

/// Which list a title is on, where the wall shows several lists at once.
struct CoverTileStatus {
    let title: String
    let symbol: String
    let color: Color
    init(_ tone: TrackingStatusTone, title: String, reading: Bool = false) {
        self.title = title; symbol = tone.symbol(reading: reading); color = tone.color
    }
}

/// What a cover says about its title.
struct CoverTileText {
    let title: String
    var caption: CoverCaption?
    /// "Anime", "Novel": before the large cover's line, and alone where a cover says nothing else.
    var kind: String?
    var status: CoverTileStatus?
    /// Genres, or the source a series is read from.
    var note: String?
    /// "Manhwa": in the corner, or in the line on covers under the page's buttons.
    var badges: [String] = []
    /// New episodes are still coming: a green dot, as everywhere in the app.
    var airing = false
    /// English audio is out.
    var dub = false
    /// Its reading source and its MangaBaka page belong together.
    var linked = false
    /// Out of 10.
    var score: Double?
}

/// Where a cover stands on the wall.
struct CoverWallPlace: Equatable {
    let width: CGFloat
    let height: CGFloat
    var isLead = false
    /// Under the status bar and the page's round buttons.
    var isTop = false
    /// On iPhone the words stand under the cover: on a shelf, or in a list's own grid.
    /// `card` is the Grid layout's: rounded, with the title on the picture.
    enum Look { case overlay, shelf, grid, card }
    var look = Look.overlay
    var radius: CGFloat { switch look { case .overlay: return 0; case .shelf, .grid: return 12; case .card: return width < 110 ? 11 : 15 } }
    /// How tall the marks in the corners are: readable on a small cover, and in
    /// step with the title on a large one.
    var markHeight: CGFloat { min(34, max(22, (width * 0.15).rounded())) }
}

struct CoverWallTile<Cover: View, Corner: View>: View {
    let text: CoverTileText
    let place: CoverWallPlace
    let details: CoverDetails
    private let cover: Cover
    private let corner: Corner
    @ScaledMetric(relativeTo: .body) private var textScale: CGFloat = 1
    @Environment(\.libraryMarks) private var marks
    @Environment(\.libraryGridLook) private var gridLook
    init(text: CoverTileText, place: CoverWallPlace, details: CoverDetails, @ViewBuilder cover: () -> Cover, @ViewBuilder corner: () -> Corner) {
        self.text = text; self.place = place; self.details = details; self.cover = cover(); self.corner = corner()
    }

    /// Follows the device's text size as far as a cover has room.
    private var scale: CGFloat { min(1.4, max(0.88, textScale)) }
    /// Smaller on an iPhone, where two covers share a narrow screen and the picture comes first.
    private var titleSize: CGFloat { (PhoneDesign.isOn ? min(28, max(12.5, place.width * 0.094)) : min(42, max(13, place.width * 0.148))) * scale }
    private var lineSize: CGFloat { (PhoneDesign.isOn ? min(15, max(11, 9.5 + place.width * 0.018)) : min(18, max(11.5, 10 + place.width * 0.026))) * scale }
    private var inset: CGFloat { min(16, max(6, place.width * 0.062)) }
    private var badges: [String] { text.badges.filter { !$0.isEmpty } }
    private var barHeight: CGFloat { details.shows(.progress) && text.caption?.progress != nil ? 4 : 0 }

    @ViewBuilder var body: some View {
        switch place.look {
        case .overlay: overlaid
        case .card: carded
        case .shelf, .grid: captioned
        }
    }

    // MARK: The Grid layout

    private var carded: some View {
        let shape = RoundedRectangle(cornerRadius: place.radius, style: .continuous), inset = place.width < 110 ? 5.0 : 8.0
        return cover.frame(width: place.width, height: place.height).clipped()
            .overlay(alignment: .bottomLeading) { if gridLook.titles { cardTitle } }
            .overlay(alignment: .topLeading) { if gridLook.count, let left = text.caption?.left { cardCount(left).padding(inset) } }
            .overlay(alignment: .topTrailing) {
                VStack(alignment: .trailing, spacing: 4) {
                    corner
                    if gridLook.marks {
                        cardMarks
                        if text.linked { LinkedMark(diameter: place.markHeight) }
                    }
                }.padding(inset)
            }
            .clipShape(shape).contentShape(shape)
            .environment(\.colorScheme, .dark)
            .accessibilityElement(children: .ignore).accessibilityLabel(cardWords).accessibilityValue(text.status?.title ?? "")
    }
    private var cardTitle: some View {
        let size = min(20, max(11.5, 8 + place.width * 0.045)) * scale, edge = place.width < 110 ? 8.0 : 12.0
        return Text(text.title).font(.system(size: size, weight: .semibold).leading(.tight)).foregroundStyle(.white)
            .lineLimit(2).multilineTextAlignment(.leading).minimumScaleFactor(0.85)
            .padding(.horizontal, edge).padding(.bottom, edge).frame(width: place.width, height: (place.height * 0.6).rounded(), alignment: .bottomLeading)
            .background {
                LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black.opacity(0.5), location: 0.55), .init(color: .black.opacity(0.88), location: 1)],
                               startPoint: .top, endPoint: .bottom)
            }.allowsHitTesting(false)
    }
    private func cardCount(_ left: Int) -> some View {
        Text(left, format: .number.grouping(.never)).font(.system(size: markSize, weight: .bold)).foregroundStyle(Theme.onAccent).lineLimit(1).fixedSize()
            .padding(.horizontal, place.width < 110 ? 6 : 8).frame(minWidth: markHeight, minHeight: markHeight)
            .background(Theme.accent, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
    /// One small label for both: a green dot, DUB, or the two together.
    @ViewBuilder private var cardMarks: some View {
        // On the narrowest covers the two don't fit beside the number.
        let says = text.dub && !(text.airing && place.width < 110)
        if text.airing || says {
            HStack(spacing: 5) {
                if text.airing { Circle().fill(.green).frame(width: markSize * 0.6, height: markSize * 0.6) }
                if says { Text("DUB").font(.system(size: markSize * 0.88, weight: .bold)).foregroundStyle(.mint).lineLimit(1).fixedSize() }
            }.padding(.horizontal, place.width < 110 ? 6 : 8).frame(minHeight: markHeight)
                .background(.black.opacity(0.68), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
    }
    private var markSize: CGFloat { min(16, max(11, 8.5 + place.width * 0.03)) }
    private var markHeight: CGFloat { (markSize * 1.75).rounded() }
    /// Read aloud whole, also where a part of it is turned off.
    private var cardWords: String {
        var words = [text.title]
        if let left = text.caption?.left { words.append("\(left) left") } else if let caption = text.caption { words.append(caption.text) }
        if text.airing { words.append("Airing") }
        if text.dub { words.append("Dub") }
        return words.joined(separator: ", ")
    }

    // MARK: The wall
    private var overlaid: some View {
        ZStack(alignment: .bottomLeading) {
            cover.frame(width: place.width, height: place.height).clipped()
            if hasText { shade }
            VStack(alignment: .leading, spacing: max(1, place.width * 0.012)) {
                if details.shows(.title) {
                    Text(text.title).font(.system(size: titleSize, weight: .bold).width(.condensed).leading(.tight)).tracking(titleSize * -0.008)
                        .lineLimit(2).multilineTextAlignment(.leading).minimumScaleFactor(0.82)
                }
                if let line { line.font(.system(size: lineSize, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.78) }
                if let note = text.note, !note.isEmpty {
                    Text(note).font(.system(size: lineSize * 0.94)).foregroundStyle(.white.opacity(0.78)).lineLimit(1)
                }
            }
            .foregroundStyle(.white)
            .padding(.horizontal, inset).padding(.bottom, inset + barHeight)
            bar
        }
        .frame(width: place.width, height: place.height)
        // Marks on the first row stand below the page's buttons.
        .overlay(alignment: place.isTop ? .trailing : .topTrailing) { trailingCorner.padding(inset * 0.8) }
        .overlay(alignment: .topLeading) {
            if !place.isTop {
                leadingCorner.padding(inset * 0.8)
            } else if marks == .cover, text.airing {
                // The dot is inside the line of text here, which reads out only its words.
                Color.clear.frame(width: 1, height: 1).accessibilityElement().accessibilityLabel("Airing")
            }
        }
        .clipped().contentShape(Rectangle())
        .environment(\.colorScheme, .dark)
        .accessibilityElement(children: .combine).accessibilityValue(text.status?.title ?? "")
    }

    // MARK: Words under the cover

    private var captioned: some View {
        VStack(alignment: .leading, spacing: 0) {
            cover.frame(width: place.width, height: place.height).clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(alignment: .topTrailing) {
                    VStack(alignment: .trailing, spacing: 4) {
                        corner
                        // A shelf leaves the format out.
                        if place.look == .grid, marks == .cover { ForEach(badges, id: \.self) { CoverWallBadge(title: $0, tileWidth: place.width) } }
                        if text.linked { LinkedMark(diameter: place.markHeight) }
                    }.padding(6)
                }
                .overlay(alignment: .topLeading) { leadingCorner.padding(6) }
                .overlay(alignment: .bottomTrailing) { dubMark.padding(6) }
            if details.shows(.progress) { thinBar.padding(.top, 7) }
            if details.shows(.title) || details.shows(.status) || !(text.note ?? "").isEmpty || keepsMarksLine {
                // As tall as two lines of title, so a row of covers stands level.
                lines(title: text.title, line: plainLine, marks: keepsMarksLine ? marksLine : nil, note: text.note)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(width: place.width, height: CoverTileLines.height(scale: scale, title: details.shows(.title), marks: keepsMarksLine, note: text.note != nil), alignment: .topLeading)
                    .padding(.top, 6)
            }
        }
        .frame(width: place.width, alignment: .leading).contentShape(Rectangle())
        .accessibilityElement(children: .combine).accessibilityValue(text.status?.title ?? "")
    }
    private func lines(title: String, line: Text?, marks: Text?, note: String?) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            if details.shows(.title) { Text(title).font(.system(size: 14 * scale, weight: .semibold)).foregroundStyle(.primary).lineLimit(2).multilineTextAlignment(.leading) }
            if let line { line.font(.system(size: 13 * scale)).lineLimit(1).minimumScaleFactor(0.85) }
            if let marks { marks.font(.system(size: 13 * scale)).lineLimit(1).minimumScaleFactor(0.8) }
            if let note, !note.isEmpty { Text(note).font(.system(size: 12.5 * scale)).foregroundStyle(.secondary).lineLimit(1) }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
    /// Every cover beside each other keeps room for it, so they stand level.
    private var keepsMarksLine: Bool {
        marks == .words && ([.libraryAll, .libraryAnime].contains(details.collection) || details.shows(.score) || details.shows(.kind))
    }
    /// "Airing · Dub", with the score where covers show one.
    private var marksLine: Text? {
        var parts: [Text] = []
        if text.airing { parts.append(LibraryMarkWords.airing(size: 8 * scale)) }
        if text.dub { parts.append(LibraryMarkWords.dub) }
        // A shelf leaves the format out here too.
        if place.look == .grid { parts += badges.map { Text($0).foregroundStyle(Color.secondary) } }
        if let score { parts.append(LibraryMarkWords.score(score)) }
        return LibraryMarkWords.joined(parts)
    }
    private func ink(_ tone: CoverCaption.Tone) -> Color {
        switch tone { case .plain: return .secondary; case .behind: return Spotlight.time; case .caughtUp: return Spotlight.finished }
    }
    /// What comes next in its color, after the list a title is on where several are shown.
    private var plainLine: Text? {
        var words: Text?
        if details.shows(.kind), let kind = text.kind { words = Text(kind).foregroundStyle(Color.secondary) }
        guard details.shows(.status) else { return words }
        if let caption = text.caption { words = Text(caption.text).foregroundStyle(ink(caption.tone)) }
        guard let status = text.status else { return words }
        let mark: Text = Text(Image(systemName: status.symbol)).foregroundStyle(status.color)
        guard let words else { return mark }
        return mark + Text(" ") + words
    }
    private var thinBar: some View {
        let value = text.caption?.progress
        return Capsule().fill(Color.primary.opacity(value == nil ? 0 : 0.18)).frame(height: 3)
            .overlay(alignment: .leading) {
                if let value, let tone = text.caption?.tone { Capsule().fill(tone == .plain ? Theme.accent : ink(tone)).frame(width: max(3, place.width * CGFloat(value)), height: 3) }
            }
            .accessibilityElement().accessibilityLabel("Progress").accessibilityValue(value?.formatted(.percent.precision(.fractionLength(0))) ?? "").accessibilityHidden(value == nil)
    }

    // MARK: Words on the cover

    private var hasText: Bool { details.shows(.title) || line != nil || !(text.note ?? "").isEmpty }
    /// Dark enough under white text for any artwork.
    private var shade: some View {
        // Smaller words leave more of the cover clear; larger text takes it back.
        let lower = PhoneDesign.isOn && !place.isLead ? max(0, 0.12 - max(0, scale - 1) * 0.4) : 0
        return LinearGradient(stops: [.init(color: .clear, location: (place.isLead ? 0.40 : 0.24) + lower), .init(color: .black.opacity(0.58), location: (place.isLead ? 0.70 : 0.60) + lower / 2),
                               .init(color: .black.opacity(0.88), location: 1)], startPoint: .top, endPoint: .bottom)
            .allowsHitTesting(false).accessibilityHidden(true)
    }
    /// What comes next, in its color, with what a covered corner would have said.
    private var line: Text? {
        let caption = details.shows(.status) ? text.caption : nil
        let kind = details.shows(.kind) && (place.isLead || caption == nil) ? text.kind : nil
        var parts: [Text] = []
        if let caption {
            let words = place.isLead ? (kind == nil ? caption.long : caption.afterKind) : caption.text
            parts.append(Text(words).foregroundStyle(color(caption.tone)))
        }
        if marks == .words, text.airing {
            parts.append(Text(Image(systemName: "circle.fill")).font(.system(size: lineSize * 0.6)).foregroundStyle(.green) + Text(" Airing").foregroundStyle(CoverWallColor.done))
        }
        let says = place.isTop || marks == .words
        if says, text.dub { parts.append(Text("Dub").foregroundStyle(.mint)) }
        if says { parts += badges.map { Text($0).foregroundStyle(.white.opacity(0.86)) } }
        if says, let score { parts.append(Text(Image(systemName: "star.fill")).foregroundStyle(CoverWallColor.behind) + Text(" " + score).foregroundStyle(.white.opacity(0.86))) }
        if place.isTop, text.linked { parts.append(Text(Image(systemName: "link")).foregroundStyle(LinkStyle.tint)) }
        if let kind {
            let name = Text(kind).foregroundStyle(caption.map { color($0.tone) } ?? .white)
            parts.insert(name, at: 0)
        }
        let airing: Text? = marks == .cover && place.isTop && text.airing ? Text(Image(systemName: "circle.fill")).font(.system(size: lineSize * 0.7)).foregroundStyle(.green) : nil
        let status = details.shows(.status) ? text.status.map { Text(Image(systemName: $0.symbol)).foregroundStyle($0.color) } : nil
        let mark: Text? = airing.map { dot in status.map { dot + Text(" ") + $0 } ?? dot } ?? status
        guard var line = parts.first else { return mark }
        for part in parts.dropFirst() { line = line + Text(" · ").foregroundStyle(.white.opacity(0.6)) + part }
        return mark.map { $0 + Text(" ") + line } ?? line
    }
    private func color(_ tone: CoverCaption.Tone) -> Color {
        switch tone { case .plain: return .white.opacity(0.92); case .behind: return CoverWallColor.behind; case .caughtUp: return CoverWallColor.done }
    }
    @ViewBuilder private var bar: some View {
        if barHeight > 0, let caption = text.caption, let value = caption.progress {
            ZStack(alignment: .leading) {
                Rectangle().fill(.black.opacity(0.5))
                Rectangle().fill(.white.opacity(0.24))
                Rectangle().fill(caption.tone == .plain ? Theme.accent : color(caption.tone)).frame(width: place.width * CGFloat(value))
            }.frame(height: barHeight).allowsHitTesting(false)
                .accessibilityElement().accessibilityLabel("Progress").accessibilityValue(value.formatted(.percent.precision(.fractionLength(0))))
        }
    }
    /// The green dot, and the score where covers show one.
    @ViewBuilder private var leadingCorner: some View {
        if marks == .cover, text.airing || score != nil {
            VStack(alignment: .leading, spacing: 4) {
                if text.airing {
                    Circle().fill(.green).frame(width: place.markHeight * 0.42, height: place.markHeight * 0.42).padding(place.markHeight * 0.2).background(.black.opacity(0.65), in: Circle())
                        .accessibilityElement().accessibilityLabel("Airing")
                }
                if let score { CoverWallBadge(title: score, symbol: "star.fill", tileWidth: place.width) }
            }
        }
    }
    @ViewBuilder private var dubMark: some View { if marks == .cover, text.dub { CoverWallBadge(title: "DUB", tint: .mint, tileWidth: place.width).accessibilityLabel("Dub") } }
    @ViewBuilder private var trailingCorner: some View {
        if !place.isTop {
            VStack(alignment: .trailing, spacing: 4) {
                corner
                dubMark
                if marks == .cover { ForEach(badges, id: \.self) { CoverWallBadge(title: $0, tileWidth: place.width) } }
                if text.linked { LinkedMark(diameter: place.markHeight) }
            }
        } else { corner }
    }
    /// "8.4", when a score is shown and there is one.
    private var score: String? {
        guard details.shows(.score), let score = text.score, score > 0 else { return nil }
        return score.formatted(.number.precision(.fractionLength(0...1)))
    }
}

/// How much room the words under a cover take: two lines of title, what comes
/// next, and the marks and the note where there are any. Every tile used to lay
/// out a second, hidden set of words to find out.
@MainActor private enum CoverTileLines {
    private static var known: [CGFloat: (title: CGFloat, line: CGFloat, note: CGFloat)] = [:]
    static func height(scale: CGFloat, title: Bool, marks: Bool, note: Bool) -> CGFloat {
        let one: (title: CGFloat, line: CGFloat, note: CGFloat)
        if let value = known[scale] { one = value } else {
            func line(_ size: CGFloat, _ weight: UIFont.Weight = .regular) -> CGFloat { UIFont.systemFont(ofSize: size * scale, weight: weight).lineHeight }
            one = (line(14, .semibold), line(13), line(12.5))
            if known.count > 8 { known = [:] }
            known[scale] = one
        }
        var height = one.line
        if title { height += one.title * 2 + 1 }
        if marks { height += one.line + 1 }
        if note { height += one.note + 1 }
        return height.rounded(.up)
    }
}

extension CoverWallTile where Corner == EmptyView {
    init(text: CoverTileText, place: CoverWallPlace, details: CoverDetails, @ViewBuilder cover: () -> Cover) {
        self.init(text: text, place: place, details: details, cover: cover, corner: { EmptyView() })
    }
}

/// "Airing", "Dub" and a rating as words on a page, in its light or dark colors.
enum LibraryMarkWords {
    static let mint = Theme.adaptive(light: UIColor(red: 0.0, green: 0.44, blue: 0.40, alpha: 1), dark: .systemMint)
    static func airing(size: CGFloat) -> Text {
        Text(Image(systemName: "circle.fill")).font(.system(size: size)).foregroundStyle(StatusPalette.green) + Text(" Airing").foregroundStyle(StatusPalette.green)
    }
    static var dub: Text { Text("Dub").foregroundStyle(mint) }
    static func score(_ value: String) -> Text { Text(Image(systemName: "star.fill")).foregroundStyle(StatusPalette.yellow) + Text(" " + value).foregroundStyle(Color.secondary) }
    static func joined(_ parts: [Text]) -> Text? {
        guard var line = parts.first else { return nil }
        for part in parts.dropFirst() { line = line + Text(" · ").foregroundStyle(Color.secondary) + part }
        return line
    }
}

/// The wall's text always stands on dark artwork, so its colors never change
/// with the page's appearance.
enum CoverWallColor {
    static let behind = Color(red: 1, green: 0.847, blue: 0.302)
    static let done = Color(red: 0.494, green: 0.878, blue: 0.639)
}

struct CoverWallBadge: View {
    let title: String
    var symbol: String? = nil
    var tint = Color.white
    let tileWidth: CGFloat
    var body: some View {
        HStack(spacing: 3) {
            if let symbol { Image(systemName: symbol).imageScale(.small).foregroundStyle(CoverWallColor.behind) }
            Text(title)
        }.font(.system(size: min(16, max(11, 8.5 + tileWidth * 0.032)), weight: .semibold)).foregroundStyle(tint).lineLimit(1)
            .padding(.horizontal, tileWidth < 110 ? 5 : 7).padding(.vertical, tileWidth < 110 ? 2 : 3)
            .background(.black.opacity(0.68), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
    }
}

/// A cover filling its place on the wall.
struct CoverWallCover: View {
    let artwork: HomeArtwork
    let place: CoverWallPlace
    var body: some View {
        switch artwork {
        case .anime(let anime):
            ArtworkImage(url: anime.coverURL, pointSize: max(place.width, place.height)) { image in image.resizable().scaledToFill() } placeholder: {
                CoverWallBlank(color: PosterAccent(hex: anime.coverImage?.color), symbol: "play.rectangle")
            }.accessibilityHidden(true)
        case .series(let series):
            ArtworkImage(url: series.coverURL, pointSize: max(place.width, place.height)) { image in image.resizable().scaledToFill() } placeholder: {
                CoverWallBlank(color: nil, symbol: series.type == "novel" ? "text.book.closed" : "book.closed")
            }.accessibilityHidden(true)
        case .source(let title): MangaCover(title: title, width: max(place.width, place.height / CGFloat(CoverWallLayout.aspect)))
        case .picture(let url):
            ArtworkImage(url: url, pointSize: max(place.width, place.height)) { image in image.resizable().scaledToFill() } placeholder: { Theme.surface }
        }
    }
}

/// A title without artwork: its own color, or a quiet one.
struct CoverWallBlank: View {
    let color: PosterAccent?
    let symbol: String
    var body: some View {
        LinearGradient(colors: [(color ?? .fallback).backdrop.color, Color(white: 0.09)], startPoint: .topLeading, endPoint: .bottomTrailing)
            .overlay { Image(systemName: symbol).font(.title).foregroundStyle(.white.opacity(0.28)) }
    }
}

// MARK: The wall

/// Covers in the number of columns chosen for this part of the library. Pinch
/// to change it. `extra` stands among them as one more tile.
struct CoverWall<Item: Identifiable, Tile: View, Extra: View>: View {
    private let items: [Item]
    private let width: CGFloat
    /// The first title may stand larger than the rest.
    private let leads: Bool
    /// The first row is under the status bar and the page's buttons.
    private let underHeader: Bool
    /// Where `extra` goes, counted in the even rows. Nil leaves it out.
    private let extraIndex: Int?
    private let identifier: String
    private var density: SeriesGridDensity
    private var across = LibraryGridColumns()
    private let ahead: CoversToCome<Item>?
    private let tile: (Item, CoverWallPlace) -> Tile
    private let extra: (CoverWallPlace) -> Extra
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.libraryStyle) private var style
    @Environment(\.displayScale) private var displayScale
    @State private var pinch: CGFloat = 1
    @State private var coversAhead = CoversAhead()

    init(_ items: [Item], collection: SeriesCollection, width: CGFloat, leads: Bool = true, underHeader: Bool = true, identifier: String,
         extraIndex: Int?, ahead: CoversToCome<Item>? = nil, @ViewBuilder tile: @escaping (Item, CoverWallPlace) -> Tile,
         @ViewBuilder extra: @escaping (CoverWallPlace) -> Extra) {
        self.items = items; self.width = width; self.leads = leads; self.underHeader = underHeader; self.identifier = identifier
        self.extraIndex = extraIndex; self.ahead = ahead; self.tile = tile; self.extra = extra
        density = SeriesGridDensity(collection)
    }

    @ViewBuilder var body: some View {
        switch style {
        case .wall: wall
        case .grid: cards
        case .shelves, .list: grid
        }
    }

    /// The Grid layout: rounded covers with everything on the picture.
    private var cards: some View {
        let columns = across.columns(width: width), gap = CGFloat(LibraryGridLook.gap)
        let tileWidth = CGFloat(LibraryGridLook.coverWidth(width: Double(width), columns: columns))
        let place = CoverWallPlace(width: tileWidth, height: (tileWidth * CGFloat(LibraryGridLook.aspect)).rounded(), look: .card)
        return LazyVGrid(columns: Array(repeating: GridItem(.fixed(tileWidth), spacing: gap, alignment: .top), count: columns), alignment: .leading, spacing: gap) {
            ForEach(items) { item in tile(item, place).onAppear { reached(item, place: place, columns: columns) } }
            if extraIndex != nil { extra(place).clipShape(RoundedRectangle(cornerRadius: place.radius, style: .continuous)) }
        }
        .padding(.horizontal, CGFloat(LibraryGridLook.margin)).padding(.top, 2)
        .modifier(CoverPinch(columns: columns, width: width, collection: density.collection, pinch: $pinch, set: across.set) {
            LibraryGridLook.pinched(from: columns, magnification: $0, width: Double(width))
        })
        .accessibilityElement(children: .contain).accessibilityIdentifier(identifier)
        .onDisappear { coversAhead.stop() }
    }
    private func pinching(_ columns: Int) -> CoverPinch {
        CoverPinch(columns: columns, width: width, collection: density.collection, pinch: $pinch, set: density.set) {
            SeriesGridLayout.pinched(from: columns, magnification: $0, width: Double(width), accessible: density.accessible)
        }
    }

    /// A calmer grid for iPhone, with the words under each cover.
    private var grid: some View {
        let columns = density.wallColumns(width: width), gap: CGFloat = 12
        let tileWidth = max(1, ((width - Spotlight.margin * 2 - gap * CGFloat(columns - 1)) / CGFloat(columns)).rounded(.down))
        let place = CoverWallPlace(width: tileWidth, height: (tileWidth * 1.45).rounded(), look: .grid)
        return LazyVGrid(columns: Array(repeating: GridItem(.fixed(tileWidth), spacing: gap, alignment: .top), count: columns), alignment: .leading, spacing: 20) {
            ForEach(items) { item in tile(item, place).onAppear { reached(item, place: place, columns: columns) } }
            if extraIndex != nil { extra(place).clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous)) }
        }
        .padding(.horizontal, Spotlight.margin).padding(.top, 14)
        .modifier(pinching(columns))
        .accessibilityElement(children: .contain).accessibilityIdentifier(identifier)
        .onDisappear { coversAhead.stop() }
    }
    private func reached(_ item: Item, place: CoverWallPlace, columns: Int) {
        guard let ahead else { return }
        coversAhead.reached(item.id, in: items, count: columns * 4, size: CGSize(width: place.width, height: place.height), scale: displayScale, ahead)
    }
    private var wall: some View {
        let layout = CoverWallLayout(width: Double(width), columns: density.wallColumns(width: width), leads: leads)
        let beside = layout.beside(count: items.count), lead = layout.hasLead && !items.isEmpty
        let rest = Array(items.dropFirst(lead ? 1 + beside.map(\.count).reduce(0, +) : 0))
        let gap = CGFloat(CoverWallLayout.gap)
        return VStack(alignment: .leading, spacing: gap) {
            if lead, let first = items.first {
                HStack(alignment: .top, spacing: gap) {
                    tile(first, CoverWallPlace(width: CGFloat(layout.leadWidth), height: CGFloat(layout.leadHeight), isLead: true, isTop: underHeader))
                    if !beside.isEmpty {
                        VStack(alignment: .leading, spacing: gap) {
                            ForEach(Array(beside.enumerated()), id: \.offset) { row, range in
                                HStack(alignment: .top, spacing: gap) {
                                    ForEach(items[range]) { tile($0, place(layout, isTop: underHeader && row == 0)) }
                                }
                            }
                        }
                    }
                }
                .frame(width: width, alignment: .leading)
                // Pulling the page down stretches the first covers instead of uncovering what is behind them.
                .visualEffect { [underHeader] content, proxy in
                    content.scaleEffect(underHeader ? 1 + max(0, proxy.frame(in: .global).minY) / max(1, proxy.size.height) : 1, anchor: .bottom)
                }
            }
            if !rest.isEmpty || extraIndex != nil {
                let cut = min(max(0, extraIndex ?? rest.count), rest.count)
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(CGFloat(layout.tileWidth)), spacing: gap, alignment: .top), count: layout.columns),
                          alignment: .leading, spacing: gap) {
                    ForEach(Array(rest.prefix(cut).enumerated()), id: \.element.id) { index, item in
                        tile(item, place(layout, isTop: underHeader && !lead && index < layout.columns))
                            .onAppear { reached(item, place: place(layout, isTop: false), columns: layout.columns) }
                    }
                    if extraIndex != nil { extra(place(layout, isTop: underHeader && !lead && cut < layout.columns)) }
                    ForEach(rest.dropFirst(cut)) { item in
                        tile(item, place(layout, isTop: false)).onAppear { reached(item, place: place(layout, isTop: false), columns: layout.columns) }
                    }
                }
            }
        }
        .modifier(pinching(layout.columns))
        .accessibilityElement(children: .contain).accessibilityIdentifier(identifier)
    }
    private func place(_ layout: CoverWallLayout, isTop: Bool) -> CoverWallPlace {
        CoverWallPlace(width: CGFloat(layout.tileWidth), height: CGFloat(layout.tileHeight), isTop: isTop)
    }
}

/// Pinch to change how many covers stand in a row.
private struct CoverPinch: ViewModifier {
    let columns: Int
    let width: CGFloat
    let collection: SeriesCollection
    @Binding var pinch: CGFloat
    let set: (Int) -> Void
    /// The count a pinch of this size leads to.
    let next: (Double) -> Int?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    func body(content: Content) -> some View {
        content.scaleEffect(pinch, anchor: .top)
            .simultaneousGesture(
                MagnifyGesture(minimumScaleDelta: 0.04)
                    .onChanged { value in pinch = min(max(value.magnification, 0.94), 1.06) }
                    .onEnded { value in
                        let next = self.next(Double(value.magnification))
                        withAnimation(.snappy(duration: reduceMotion ? 0.12 : 0.32)) {
                            pinch = 1
                            if let next { set(next) }
                        }
                    }
            )
            .animation(.snappy(duration: reduceMotion ? 0.12 : 0.32), value: columns)
            .sensoryFeedback(.selection, trigger: columns)
            .onAppear { SeriesGridWidths.shared.set(width, for: collection) }
            .onChange(of: width) { _, value in SeriesGridWidths.shared.set(value, for: collection) }
    }
}

extension CoverWall where Extra == EmptyView {
    init(_ items: [Item], collection: SeriesCollection, width: CGFloat, leads: Bool = true, underHeader: Bool = true, identifier: String,
         ahead: CoversToCome<Item>? = nil, @ViewBuilder tile: @escaping (Item, CoverWallPlace) -> Tile) {
        self.init(items, collection: collection, width: width, leads: leads, underHeader: underHeader, identifier: identifier, extraIndex: nil,
                  ahead: ahead, tile: tile, extra: { _ in EmptyView() })
    }
}

/// The wall's shape while the first titles are on their way.
struct CoverWallPlaceholder: View {
    private struct Blank: Identifiable { let id: Int }
    let collection: SeriesCollection
    let viewport: SpotlightViewport
    var leads = true
    var body: some View {
        CoverWall((0..<18).map { Blank(id: $0) }, collection: collection, width: viewport.width, leads: leads, identifier: "library-loading") { _, place in
            RoundedRectangle(cornerRadius: place.radius, style: .continuous).fill(Color.primary.opacity(place.isLead ? 0.10 : 0.07)).frame(width: place.width, height: place.height)
        }.allowsHitTesting(false).accessibilityElement(children: .ignore).accessibilityLabel("Loading your library")
    }
}

/// A tile on the wall that isn't a title: something to do, in its own color.
struct CoverWallNotice: View {
    let title: String
    let action: String
    let symbol: String
    let tint: Color
    let place: CoverWallPlace
    @ScaledMetric(relativeTo: .body) private var textScale: CGFloat = 1
    var body: some View {
        let scale = min(1.3, max(0.88, textScale))
        VStack(alignment: .leading, spacing: 6) {
            Image(systemName: symbol).font(.system(size: 20, weight: .semibold)).padding(.top, place.isTop ? 104 : 0)
            Spacer(minLength: 0)
            Text(title).font(.system(size: min(PhoneDesign.isOn ? 19 : 22, max(13, place.width * 0.135)) * scale, weight: .bold).width(.condensed).leading(.tight)).lineLimit(5).minimumScaleFactor(0.7)
            Text(action).font(.system(size: min(16, max(11.5, 10 + place.width * 0.026)) * scale, weight: .bold)).lineLimit(1).minimumScaleFactor(0.8)
        }.foregroundStyle(Color(red: 0.03, green: 0.14, blue: 0.11)).multilineTextAlignment(.leading)
            .padding(min(13, place.width * 0.08)).frame(width: place.width, height: place.height, alignment: .leading)
            .background(tint).contentShape(Rectangle())
    }
}
