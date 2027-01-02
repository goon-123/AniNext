import SwiftUI

/// The licenses of Cloudstream's engine and everything in it, one page for each.
struct CloudstreamLicensesView: View {
    private struct Notice: Identifiable { let id: Int; let title: String; let paragraphs: [String] }
    @State private var notices: [Notice]?
    var body: some View {
        List {
            if let notices {
                if notices.isEmpty { Text("License notices are unavailable in this build.") }
                ForEach(notices) { notice in NavigationLink(notice.title) { page(notice) } }
            } else { ProgressView() }
        }.navigationTitle("Cloudstream licenses").navigationBarTitleDisplayMode(.inline)
            .task { if notices == nil { notices = await Task.detached { Self.read() }.value } }
    }
    private func page(_ notice: Notice) -> some View {
        ScrollView {
            // Some run over hundreds of pages, so only what is on the screen is laid out.
            LazyVStack(alignment: .leading, spacing: 12) {
                ForEach(notice.paragraphs.indices, id: \.self) { Text(verbatim: notice.paragraphs[$0]).font(.caption.monospaced()).textSelection(.enabled) }
            }.padding()
        }.navigationTitle(notice.title).navigationBarTitleDisplayMode(.inline)
    }
    private nonisolated static func read() -> [Notice] {
        guard let file = Bundle.main.url(forResource: "CloudstreamLicenses", withExtension: "txt"), let text = try? String(contentsOf: file, encoding: .utf8) else { return [] }
        return text.components(separatedBy: "\n" + String(repeating: "=", count: 80) + "\n").enumerated().map { index, block in
            let parts = block.components(separatedBy: "\n\n")
            return Notice(id: index, title: parts.first ?? "", paragraphs: Array(parts.dropFirst()))
        }
    }
}
