import SwiftUI

/// Short, consistent motion; native navigation and reader gestures retain ownership.
enum AppMotion {
    static func catalogSwitch(_ reduced: Bool) -> Animation { .easeInOut(duration: reduced ? 0.10 : 0.20) }
    static func page(_ reduced: Bool) -> Animation { .easeInOut(duration: reduced ? 0.12 : 0.28) }
    static func content(_ reduced: Bool) -> Animation { .easeOut(duration: reduced ? 0.12 : 0.30) }
    static func replacement(_ reduced: Bool) -> AnyTransition {
        .opacity
    }
}

struct HomeRowPlaceholder: View {
    @Environment(\.panelFill) private var fill
    var height: CGFloat = 132
    var body: some View {
        HStack(spacing: 14) {
            RoundedRectangle(cornerRadius: 10).fill(Theme.border).frame(width: 78)
            VStack(alignment: .leading, spacing: 12) {
                Capsule().fill(Theme.border).frame(height: 14)
                Capsule().fill(Theme.border).frame(maxWidth: 160).frame(height: 10)
                Capsule().fill(Theme.border).frame(maxWidth: 110).frame(height: 10)
            }.padding(.trailing, 18)
        }.padding(14).frame(height: height).background(fill ?? Theme.surface, in: RoundedRectangle(cornerRadius: Theme.radius))
            .accessibilityElement(children: .ignore).accessibilityLabel("Loading saved content")
    }
}
