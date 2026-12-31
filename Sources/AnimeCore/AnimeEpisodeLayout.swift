import Foundation

/// How an anime's episodes are laid out on its page.
public enum AnimeEpisodeLayout: String, CaseIterable, Identifiable, Sendable {
    /// A picture and a title each, about seven on a screen.
    case rows
    /// One button per episode with the chosen one on top, for long series.
    case numbers
    /// One card each with its summary, as before 0.62.123.
    case cards
    public var id: String { rawValue }
    public var title: String {
        switch self { case .rows: return L("Slim rows"); case .numbers: return L("Numbers"); case .cards: return L("Cards") }
    }
    /// The looks that count for every anime. Numbers is picked for one anime at a time.
    public static let styles: [AnimeEpisodeLayout] = [.rows, .cards]
    /// With more episodes than this, the page itself offers Numbers.
    public static let longSeries = 50
}

/// Slim rows or cards for every anime, and Numbers for the ones picked.
public struct EpisodeLayoutPreferences: Equatable, Sendable {
    /// Each device keeps its own.
    public static let styleKey = "episodes.style.v1"
    public static let numbersKey = "episodes.numbers.v1"
    private var picks: AnimePicks
    public private(set) var style: String
    /// iPad's pages keep the cards until something else is chosen.
    private let wide: Bool
    public init(style: String, numbers: String, wide: Bool) {
        self.style = style; self.wide = wide; picks = AnimePicks(saved: numbers)
    }
    public static func style(saved: String, wide: Bool) -> AnimeEpisodeLayout {
        AnimeEpisodeLayout.styles.first { $0.rawValue == saved } ?? (wide ? .cards : .rows)
    }
    public var everywhere: AnimeEpisodeLayout { Self.style(saved: style, wide: wide) }
    public func layout(for id: Int) -> AnimeEpisodeLayout { picks.ids.contains(id) ? .numbers : everywhere }
    public mutating func choose(_ layout: AnimeEpisodeLayout, for id: Int) {
        picks.set(layout == .numbers, for: id)
        if layout != .numbers { style = layout.rawValue }
    }
    /// Between Numbers and the usual list, for one anime.
    public mutating func setNumbers(_ on: Bool, for id: Int) { picks.set(on, for: id) }
    public var numbers: String { picks.saved }
}

/// The parts Numbers is split into, and the episode it starts on.
public enum EpisodeNumberRanges {
    public static func step(for last: Int) -> Int { last > 600 ? 100 : 50 }
    public static func ranges(through last: Int) -> [ClosedRange<Int>] {
        guard last > 0 else { return [] }
        let step = step(for: last)
        return stride(from: 1, through: last, by: step).map { $0...min(last, $0 + step - 1) }
    }
    public static func range(holding number: Int, through last: Int) -> ClosedRange<Int>? {
        ranges(through: last).first { $0.contains(number) }
    }
    /// The next one to watch, or the last one when all are watched.
    public static func start(watched: Int, through last: Int) -> Int { min(max(1, watched + 1), max(1, last)) }
}
