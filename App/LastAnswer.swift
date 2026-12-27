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
