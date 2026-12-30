import SwiftUI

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
