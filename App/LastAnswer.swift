import Foundation

/// The last thing worked out, kept until what it was worked out from changes.
/// A page is redrawn far more often than its lists change, also while it stands
/// behind another tab. Held by a view as an object, so filling it redraws nothing.
@MainActor final class LastAnswer<Key: Equatable, Value> {
    private var kept: (key: Key, value: Value)?
    func value(for key: Key, _ make: () -> Value) -> Value {
        if let kept, kept.key == key { return kept.value }
        let value = make()
        kept = (key, value)
        return value
    }
}

/// Everything the releases on Home depend on: the library, both schedules and the minute.
struct HomeReleasesKey: Equatable {
    let now: Date
    let library: Int
    let signedIn: Bool
    let adult: Bool
    let dubs: Int
    let schedule: Date?
    @MainActor init(now: Date, store: AppStore, dubs: ExploreDubStore, schedule: WeeklyScheduleStore.Snapshot) {
        self.now = now; library = store.entriesVersion; signedIn = store.isSignedIn; adult = store.includeAdult
        self.dubs = dubs.revision; self.schedule = schedule.loadedAt
    }
}

/// Settings kept as text, read once for each text. A page asks for them many
/// times while it is drawn, for every widget on it.
@MainActor enum SavedLayouts {
    private static var homes: [String: HomePreferences] = [:]
    private static var feedLists: [String: DiscoveryFeeds] = [:]
    static func home(_ saved: String) -> HomePreferences { read(saved, &homes) { HomePreferences(saved: $0) } }
    static func feeds(_ saved: String) -> DiscoveryFeeds { read(saved, &feedLists) { DiscoveryFeeds(saved: $0) } }
    private static func read<Value>(_ saved: String, _ known: inout [String: Value], _ make: (String) -> Value) -> Value {
        if let value = known[saved] { return value }
        // Home's and Explore's, and a few older ones while they are edited.
        if known.count >= 12 { known = [:] }
        let value = make(saved)
        known[saved] = value
        return value
    }
}

/// Rows of a page that all stay laid out, so scrolling never has to build one.
/// The first ones come with the page; the rest follow one at a time right after,
/// below the edge of the screen.
struct SteadyRows<Item: Identifiable, Top: View, Row: View, Foot: View>: View {
    let items: [Item]
    let spacing: CGFloat
    @ViewBuilder let top: () -> Top
    @ViewBuilder let row: (Item) -> Row
    @ViewBuilder let foot: () -> Foot
    @State private var built = 2
    var body: some View {
        VStack(alignment: .leading, spacing: spacing) {
            top()
            ForEach(items.prefix(built)) { row($0) }
            if built >= items.count { foot() }
        }.task(id: items.count) {
            while built < items.count {
                do { try await Task.sleep(for: .milliseconds(70)) } catch { return }
                built += 1
            }
        }
    }
}
