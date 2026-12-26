import SwiftUI
import AnimeCore

extension AiringCatchUpState {
    var color: Color {
        switch self {
        // The status palette: caught up reads as Completed, behind as Watching.
        case .caughtUp: return StatusPalette.green
        case .behind: return StatusPalette.yellow
        case .waiting, .unknown: return .secondary
        }
    }
    var symbol: String {
        switch self {
        case .caughtUp: return "checkmark.circle.fill"
        case .behind: return "clock.badge.exclamationmark"
        case .waiting: return "clock"
        case .unknown: return "questionmark.circle"
        }
    }
}
