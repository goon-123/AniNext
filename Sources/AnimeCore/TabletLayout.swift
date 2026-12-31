import Foundation

/// Which device's pages the app shows. Each device starts with its own and can
/// use the other one's. Never synced: an iPhone and an iPad would undo each other.
public enum DeviceView: String, CaseIterable, Sendable {
    case phone, tablet
    public static let storageKey = "display.view.v1"
    public init(saved: String?, isTablet: Bool) { self = saved.flatMap(Self.init(rawValue:)) ?? (isTablet ? .tablet : .phone) }
}

/// How My Library is laid out, whichever view the rest of the app uses.
public enum LibraryLook: String, CaseIterable, Sendable {
    /// The one that belongs to the view.
    case matching
    /// A shelf for each list, as on iPhone.
    case shelves
    /// Covers from edge to edge, as on iPad.
    case wall
    /// Big rounded covers with the title on the picture and what is left in the corner.
    case grid
    public static let storageKey = "library.look.v1"
    public init(saved: String?) { self = saved.flatMap(Self.init(rawValue:)) ?? .matching }
    /// The layout to draw: the chosen one, or the one that belongs to the view.
    public func resolved(in view: DeviceView) -> LibraryLook { self != .matching ? self : view == .phone ? .shelves : .wall }
    public func usesShelves(in view: DeviceView) -> Bool { resolved(in: view) == .shelves }
    public var title: String {
        switch self { case .matching: return L("Same as the view"); case .shelves: return L("Shelves"); case .wall: return L("Wall of covers"); case .grid: return L("Grid") }
    }
}

/// Explore's Manga & Novels page comes in two styles, on every device.
public enum ReadingPageLook: String, CaseIterable, Sendable {
    /// Formats on top, then stacks, sources, picks and MangaBaka's lists.
    case tiles
    /// One large picture on top.
    case spotlight
    /// Up to build 264 (v1) each device started with a page of its own.
    public static let storageKey = "explore.reading.look.v2"
    public init(saved: String?) { self = saved.flatMap(Self.init(rawValue:)) ?? .tiles }
    public var title: String { self == .tiles ? L("Tiles") : L("Spotlight") }
}

/// Where an iPad's navigation stands, and whether pages stand side by side.
public enum TabletLayout: String, CaseIterable, Sendable {
    /// Tabs at the top.
    case fullWidth
    /// Tabs at the top, with a list beside what was opened from it.
    case sideBySide
    /// Navigation on the left side.
    case sidebar
    public static let preferenceKey = "display.ipad.layout.v2"
    /// Up to build 247, when the left side was what everyone started with.
    static let earlierKey = "display.ipad.layout"

    public init(preference: String?) { self = preference.flatMap(Self.init(rawValue:)) ?? .fullWidth }

    /// The saved layout. Side-by-side pages carry over from earlier builds; the
    /// left side has to be chosen, because the app used to choose it itself.
    public static func current(_ defaults: UserDefaults) -> TabletLayout {
        if defaults.string(forKey: preferenceKey) == nil, defaults.string(forKey: earlierKey) == Self.sideBySide.rawValue {
            defaults.set(Self.sideBySide.rawValue, forKey: preferenceKey)
        }
        return TabletLayout(preference: defaults.string(forKey: preferenceKey))
    }

    /// Favor the catalog over an oversized detail pane. The native split view
    /// still adapts/collapses for compact windows without changing this choice.
    public static func browseWidth(windowWidth: Double) -> Double {
        guard windowWidth.isFinite, windowWidth > 0 else { return 560 }
        return min(820, max(480, windowWidth * 0.60))
    }
}
