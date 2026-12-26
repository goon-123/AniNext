import SwiftUI

/// A section enters once, not every time its artwork finishes or a refresh updates it.
struct CatalogEntrance: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var delay = 0.0
    @State private var revealed = false

    func body(content: Content) -> some View {
        content.opacity(revealed ? 1 : 0)
            .task {
                guard !revealed else { return }
                // Give the initial hidden position a rendered frame before entering.
                await Task.yield()
                guard !Task.isCancelled else { return }
                withAnimation(AppMotion.content(reduceMotion).delay(reduceMotion ? 0 : min(delay, 0.12))) {
                    revealed = true
                }
            }
    }
}
