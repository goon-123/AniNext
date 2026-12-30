import SwiftUI
import UIKit
import AnimeCore

extension Bundle {
    /// "AniNext 1.2.3 (45)", as reports begin.
    var appAndBuild: String {
        "AniNext \(infoDictionary?["CFBundleShortVersionString"] as? String ?? "") (\(infoDictionary?["CFBundleVersion"] as? String ?? ""))"
    }
}

/// What came of asking a source for its titles, to paste into a message: the
/// steps and addresses, never what a page or an account holds.
@MainActor struct SourceLoadReport {
    let source: MangaSourceReference
    let list: String
    let since: Date?
    let error: String?
    let trail: MangaRequestTrail?

    /// Where the hidden page of this source stands, if it uses one.
    static func progress(of source: MangaSourceReference, in extensions: MangaExtensionStore) -> SourcePageProgress? {
        key(source, extensions).flatMap { SourcePageProgress.lines[$0] }
    }
    static func forget(_ source: MangaSourceReference, in extensions: any MangaCatalogLoading) {
        if let store = extensions as? MangaExtensionStore, let key = key(source, store) { SourcePageProgress.lines[key] = nil }
    }
    private static func key(_ source: MangaSourceReference, _ extensions: MangaExtensionStore) -> String? {
        extensions.installed(source.extensionID)?.descriptor.sha256.map { MangaRuntime.sessionKey(apkSHA256: $0, sourceID: source.sourceID) }
    }

    func text(_ extensions: MangaExtensionStore) -> String {
        let version = extensions.installed(source.extensionID)?.descriptor.versionName ?? "?"
        var lines = ["\(Bundle.main.appAndBuild), iOS \(UIDevice.current.systemVersion)", "\(source.name) \(version), \(list)"]
        if let since { lines.append("Waiting for \(Int(Date().timeIntervalSince(since))) s") }
        if let error { lines.append("Ended with: " + error) }
        if let page = Self.progress(of: source, in: extensions) { lines += [page.line, page.details] }
        let steps = trail?.lines(from: 0, last: 40) ?? []
        lines.append(steps.isEmpty ? "No website has answered." : "Steps:")
        lines += steps
        lines += (trail?.unanswered ?? []).map { "No answer yet: " + $0 }
        return lines.joined(separator: "\n")
    }
}

/// Copies the report, and says that it did.
struct SourceReportButton: View {
    let report: SourceLoadReport
    @EnvironmentObject private var extensions: MangaExtensionStore
    @State private var copied = false
    var body: some View {
        Button { UIPasteboard.general.string = report.text(extensions); copied = true } label: {
            Label(copied ? "Copied" : "Copy report", systemImage: copied ? "checkmark" : "doc.on.doc")
        }.accessibilityIdentifier("manga-catalog-report")
            .sensoryFeedback(.success, trigger: copied) { _, now in now }
            .task(id: copied) {
                guard copied else { return }
                try? await Task.sleep(for: .seconds(2))
                copied = false
            }
    }
}
