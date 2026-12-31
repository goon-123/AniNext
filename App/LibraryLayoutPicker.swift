import SwiftUI
import AnimeCore

/// A reading status in its colour, with its symbol.
struct ReadingStatusLabel: View {
    let state: String
    var body: some View {
        let tone = TrackingStatusTone(reading: state)
        HStack(spacing: 3) {
            Image(systemName: tone.symbol(reading: true)).accessibilityHidden(true)
            Text(MangaBakaReadingStatus(rawValue: state)?.label ?? tr(state.capitalized))
        }.font(.caption).foregroundStyle(tone.color)
    }
}
