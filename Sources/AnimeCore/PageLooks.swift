import Foundation

// Pages that come in more than one design. Each keeps the one it had before as
// a choice. Never synced, like `DeviceView`: they suit one screen, not a person.

/// How a source's own page is laid out.
public enum SourcePageLook: String, CaseIterable, Sendable {
    /// The source's icon, name and buttons on its own color.
    case header
    /// One tidy bar, a search field and three covers across.
    case clean
    /// The latest updates in a row over the popular titles.
    case newAndPopular
    /// The page up to build 249.
    case classic
    public static let storageKey = "manga.source.look.v1"
    public init(saved: String?) { self = saved.flatMap(Self.init(rawValue:)) ?? .header }
    public var title: String {
        switch self {
        case .header: return L("Source header")
        case .clean: return L("Clean")
        case .newAndPopular: return L("New and popular")
        case .classic: return L("Earlier page")
        }
    }
}

/// The season tiles beside the kinds of shows on iPhone's Anime page.
public enum SeasonTilesLook: String, CaseIterable, Sendable {
    /// A color and a sign for each season.
    case colors
    /// Dark tiles with a cover, like the kinds.
    case covers
    /// This season large, the other three small.
    case currentFirst
    /// Only the kinds of shows, as up to build 249.
    case hidden
    public static let storageKey = "explore.anime.seasons.look.v1"
    /// Whether the tiles were left on the seasons.
    public static let shownKey = "explore.anime.seasons.shown.v1"
    public init(saved: String?) { self = saved.flatMap(Self.init(rawValue:)) ?? .colors }
    public var title: String {
        switch self {
        case .colors: return L("Season colors")
        case .covers: return L("With covers")
        case .currentFirst: return L("This season first")
        case .hidden: return L("No season tiles")
        }
    }
}

/// How a manga or novel stands on Home's picture, on screens too narrow for
/// text and cover side by side. Anime always fills the screen.
public enum HomePictureLook: String, CaseIterable, Sendable {
    /// The cover at its own size over the text.
    case cover
    /// A smaller cover beside the text.
    case beside
    /// The cover stretched over the whole screen, as up to build 249.
    case full
    public static let storageKey = "home.picture.look.v1"
    public init(saved: String?) { self = saved.flatMap(Self.init(rawValue:)) ?? .cover }
    public var title: String {
        switch self {
        case .cover: return L("Sharp cover")
        case .beside: return L("Cover beside the text")
        case .full: return L("Full screen")
        }
    }
}

/// One of the four season tiles: the year each season was on last, or comes next.
public struct SeasonTile: Hashable, Identifiable, Sendable {
    public enum Place: Sendable { case past, now, next }
    public let selection: SeasonSelection
    public let place: Place
    public var id: String { selection.season.rawValue.lowercased() }
    public var detail: String {
        let year = String(selection.year)
        switch place {
        case .past: return year
        case .now: return year + L(" · on now")
        case .next: return year + L(" · soon")
        }
    }
    /// The season that is on, the one after it and the two before, from winter to fall.
    public static func around(_ current: SeasonSelection) -> [SeasonTile] {
        (-2...1).map { SeasonTile(selection: current.advanced(by: $0), place: $0 < 0 ? .past : ($0 == 0 ? .now : .next)) }
            .sorted { (AnimeSeason.allCases.firstIndex(of: $0.selection.season) ?? 0) < (AnimeSeason.allCases.firstIndex(of: $1.selection.season) ?? 0) }
    }
}

/// Where My Library says that a show is airing and dubbed.
public enum LibraryMarksLook: String, CaseIterable, Sendable {
    /// A green dot and DUB on the cover.
    case cover
    /// Words under the title, with nothing on the picture.
    case words
    public static let storageKey = "library.marks.look.v1"
    public init(saved: String?) { self = saved.flatMap(Self.init(rawValue:)) ?? .cover }
    public var title: String { self == .cover ? L("On the cover") : L("Under the title") }
}

/// My Library's Grid layout: what stands on its covers, and how many go in a
/// row. One choice for every part of the library, and only for this layout.
public struct LibraryGridLook: Equatable, Sendable {
    /// How many chapters or episodes are left, in the corner.
    public var count = true
    public var titles = true
    /// Airing and Dub, and Local's sources and links.
    public var marks = true
    public init(count: Bool = true, titles: Bool = true, marks: Bool = true) { self.count = count; self.titles = titles; self.marks = marks }

    public static let countKey = "library.grid.look.count.v1", titlesKey = "library.grid.look.titles.v1", marksKey = "library.grid.look.marks.v1"
    public static func columnsKey(regular: Bool) -> String { "library.grid.look.columns." + (regular ? "regular" : "compact") }
    public static let keys = [countKey, titlesKey, marksKey, columnsKey(regular: false), columnsKey(regular: true)]

    public static let margin = 14.0, gap = 10.0
    /// Cover height over width.
    public static let aspect = 1.4
    /// Two on a phone and four on an iPad held upright.
    public static func automatic(width: Double, accessible: Bool = false) -> Int {
        guard width.isFinite, width > 0 else { return 2 }
        let fits = Int((width / (accessible ? 290 : 205)).rounded())
        return min(7, max(accessible ? 1 : 2, fits))
    }
    public static func choices(width: Double) -> ClosedRange<Int> { width.isFinite && width >= 700 ? 3...7 : 2...4 }
    /// The count to draw. 0 is automatic.
    public static func columns(width: Double, preferred: Int, accessible: Bool = false) -> Int {
        guard preferred > 0 else { return automatic(width: width, accessible: accessible) }
        let choices = choices(width: width)
        return min(choices.upperBound, max(choices.lowerBound, preferred))
    }
    public static func coverWidth(width: Double, columns: Int) -> Double {
        let count = Double(max(1, columns))
        return max(1, ((width - margin * 2 - gap * (count - 1)) / count).rounded(.down))
    }
    /// One step per pinch: spreading fingers shows fewer, larger covers.
    public static func pinched(from columns: Int, magnification: Double, width: Double) -> Int? {
        let next = magnification > 1.15 ? columns - 1 : magnification < 0.87 ? columns + 1 : columns
        return next != columns && choices(width: width).contains(next) ? next : nil
    }
}
