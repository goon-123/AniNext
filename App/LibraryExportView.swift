import SwiftUI
import AnimeCore

/// What would be in the file, and the file once it is made.
@MainActor
final class LibraryExportModel: ObservableObject {
    @Published private(set) var plan: LibraryExportPlan?
    @Published private(set) var writing = false
    @Published var error: String?

    func update(_ target: LibraryExportTarget, options: LibraryExportOptions, reading: MangaReadingStore, categories: SavedCategoryStore) async {
        await reading.load()
        let state = reading.state, saved = categories.value
        let plan = await Task.detached(priority: .userInitiated) {
            LibraryExportPlan(state: state, categories: saved, target: target, options: options)
        }.value
        guard !Task.isCancelled else { return }
        self.plan = plan
    }

    /// The file, in a folder that only keeps the last one.
    func write() async -> URL? {
        guard let plan, !writing else { return nil }
        writing = true; error = nil
        defer { writing = false }
        do {
            return try await Task.detached(priority: .userInitiated) {
                let folder = FileManager.default.temporaryDirectory.appendingPathComponent("LibraryExport", isDirectory: true)
                try? FileManager.default.removeItem(at: folder)
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                let now = Date(), url = folder.appendingPathComponent(plan.target.fileName(at: now))
                try plan.data(now: now).write(to: url, options: .atomic)
                return url
            }.value
        } catch {
            self.error = "The file couldn't be made. " + error.localizedDescription
            return nil
        }
    }
}

struct LibraryExportView: View {
    /// Shows Done when presented on its own, not when pushed from Settings.
    var presented = true
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var reading: MangaReadingStore
    @EnvironmentObject private var categories: SavedCategoryStore
    @EnvironmentObject private var anime: AppStore
    @StateObject private var model = LibraryExportModel()
    @State private var target = LibraryExportTarget.mihon
    @State private var options = LibraryExportOptions()
    @State private var ready = false

    private struct Change: Equatable { let target: LibraryExportTarget; let options: LibraryExportOptions; let ready: Bool }

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    Text("Take your library to another app. Everything in AniNext stays as it is.").font(.subheadline).foregroundStyle(.secondary)
                    targets
                    if let plan = model.plan, plan.target == target {
                        contents(plan)
                        after(plan)
                    } else {
                        ProgressView().frame(maxWidth: .infinity).padding(24)
                    }
                }.padding(20).frame(maxWidth: 560).frame(maxWidth: .infinity)
            }
        }
        .safeAreaInset(edge: .bottom) { bottomBar }
        .navigationTitle(SettingsPage.exportLibrary.title).navigationBarTitleDisplayMode(.inline)
        .toolbar { if presented { ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } } } }
        .task(id: Change(target: target, options: options, ready: ready)) {
            // Series the person hides stay out of a file they may hand on, until they say otherwise.
            guard ready else { options.mature = anime.mangaBakaContent.allowsMatureSources; ready = true; return }
            await model.update(target, options: options, reading: reading, categories: categories)
        }
        .accessibilityIdentifier("library-export")
    }

    // MARK: Where to

    private var targets: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Export for").font(.headline).accessibilityAddTraits(.isHeader)
            VStack(spacing: 0) {
                ForEach(LibraryExportTarget.allCases) { value in
                    if value != .mihon { Divider().padding(.leading, 60) }
                    Button { withAnimation(.snappy) { target = value } } label: {
                        LibraryImportRow(title: value.title, detail: value.detail, symbol: value.symbol,
                                         trailing: value == target ? "checkmark.circle.fill" : "circle", highlighted: value == target)
                    }.buttonStyle(.plain).accessibilityAddTraits(value == target ? .isSelected : [])
                        .accessibilityIdentifier("library-export-" + value.rawValue)
                }
            }.libraryImportCard()
        }
    }

    // MARK: What goes in

    private func contents(_ plan: LibraryExportPlan) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("What goes in it").font(.headline).accessibilityAddTraits(.isHeader)
            VStack(spacing: 0) {
                HStack {
                    Text("\(plan.saved) saved series").font(.subheadline.weight(.semibold)).accessibilityIdentifier("library-export-count")
                    Spacer()
                    if !target.isList { Text("\(plan.readChapters) chapters read").font(.caption).foregroundStyle(.secondary) }
                }.padding(14)
                if plan.linkedSeries > 0, !target.isList, !target.keepsLinks {
                    Divider()
                    linked(plan)
                }
                if target != .text {
                    Divider().padding(.leading, 60)
                    LibraryImportToggle(title: "Categories", symbol: "folder", tint: .orange, detail: "Series keep the categories they have here.",
                                        isOn: $options.categories)
                }
                Divider().padding(.leading, 60)
                LibraryImportToggle(title: "Reading history", symbol: "clock.arrow.circlepath", tint: .blue,
                                    detail: "Also series you read but didn't save.", isOn: $options.history)
                if plan.mature > 0 {
                    Divider().padding(.leading, 60)
                    LibraryImportToggle(title: "Mature series", symbol: "eye.slash", tint: .pink,
                                        detail: "\(plan.mature) series are from mature sources.", isOn: $options.mature)
                }
            }.libraryImportCard()
            if target.keepsLinks, plan.linkedSeries > 0 {
                note("\(plan.linkedSeries) linked series stay one entry with all their sources: Paperback has linked sources too.")
            }
        }
    }

    private func linked(_ plan: LibraryExportPlan) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "link").font(.body.weight(.semibold)).foregroundStyle(.purple)
                    .frame(width: 32, height: 32).background(Color.purple.opacity(0.12), in: RoundedRectangle(cornerRadius: 9))
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(plan.linkedSeries) linked series").font(.subheadline.weight(.semibold))
                    Text(options.linked == .combined
                         ? "The other app can't link sources, so each goes in once, under the source it opens with. What you read on its other sources is counted in."
                         : "Each source is its own entry in the other app, so a title shows up more than once. If you bring the file back, AniNext offers to link them again.")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            Picker("Linked series", selection: $options.linked) {
                Text("One entry").tag(LibraryExportOptions.Linked.combined)
                Text("Every source").tag(LibraryExportOptions.Linked.separate)
            }.pickerStyle(.segmented).accessibilityIdentifier("library-export-linked")
        }.padding(.horizontal, 14).padding(.vertical, 11)
    }

    // MARK: What to know

    @ViewBuilder private func after(_ plan: LibraryExportPlan) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            if plan.unmatched > 0 {
                note("\(plan.unmatched) entries use sources \(target.title) doesn't have. They arrive with their progress, and you move them to one of its own sources there. MangaDex series open right away.")
            }
            if !plan.leftOut.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("\(plan.leftOut.count) left out").font(.subheadline.weight(.semibold))
                    Text("Their source isn't one \(target.title) can use: \(plan.leftOut.prefix(5).map(\.title).joined(separator: ", "))\(plan.leftOut.count > 5 ? " and more" : ""). A text or JSON list has every title.")
                        .font(.caption).foregroundStyle(.secondary)
                }.padding(14).frame(maxWidth: .infinity, alignment: .leading).libraryImportCard()
                    .accessibilityElement(children: .combine).accessibilityIdentifier("library-export-left-out")
            }
            VStack(alignment: .leading, spacing: 6) {
                Text(target.isList ? "About this file" : "In the other app").font(.subheadline.weight(.semibold))
                Text(target.steps).font(.caption).foregroundStyle(.secondary)
                if let warning = target.warning {
                    Label(warning, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.orange)
                }
            }.padding(14).frame(maxWidth: .infinity, alignment: .leading).libraryImportCard()
            note(target.isList ? "The file has your titles and how far you read. Your accounts are never in it."
                 : "The file has your library only: no accounts, no settings and no tracker links. Connect trackers again in the other app.")
        }
    }
    private func note(_ text: String) -> some View { Text(text).font(.caption).foregroundStyle(.secondary) }

    // MARK: The file

    private var bottomBar: some View {
        VStack(spacing: 8) {
            if let error = model.error { Text(error).font(.caption).foregroundStyle(.orange).accessibilityIdentifier("library-export-error") }
            HStack(spacing: 12) {
                Button { Task { if let url = await model.write() { MangaCheckReportSharing.export(url) } } } label: {
                    Label("Save to Files", systemImage: "folder").font(.headline).frame(maxWidth: .infinity).frame(minHeight: 46)
                }.buttonStyle(.borderedProminent).accessibilityIdentifier("library-export-save")
                Button { Task { if let url = await model.write() { MangaCheckReportSharing.share(url) } } } label: {
                    Label("Share", systemImage: "square.and.arrow.up").font(.headline).frame(maxWidth: .infinity).frame(minHeight: 46)
                }.buttonStyle(.bordered).accessibilityIdentifier("library-export-share")
            }.disabled(model.writing || model.plan?.isEmpty != false || model.plan?.target != target)
            if model.plan?.isEmpty == true { Text("There are no series to export.").font(.caption).foregroundStyle(.secondary) }
        }
        .padding(.horizontal, 20).padding(.top, 12).padding(.bottom, 8)
        .frame(maxWidth: 560).frame(maxWidth: .infinity)
        .background(.bar)
    }
}

private extension LibraryExportTarget {
    var title: String {
        switch self {
        case .mihon: return "Mihon and Tachimanga"
        case .aidoku: return "Aidoku"
        case .paperback: return "Paperback"
        case .text: return "Text list"
        case .json: return "JSON list"
        }
    }
    var detail: String {
        switch self {
        case .mihon: return "Also Mihon's forks. A .tachibk backup"
        case .aidoku: return "An .aib backup"
        case .paperback: return "A .pas4 backup"
        case .text: return "Titles and the last chapter you read"
        case .json: return "The same with sources and categories"
        }
    }
    var symbol: String {
        switch self {
        case .mihon: return "books.vertical"
        case .aidoku: return "text.book.closed"
        case .paperback: return "book.pages"
        case .text: return "list.bullet"
        case .json: return "curlybraces"
        }
    }
    var steps: String {
        switch self {
        case .mihon: return "Tachimanga: Settings, Backup & Restore, Import Tachiyomi Backup. Mihon: Settings, Data and storage, Restore backup. Your series are added to what's there. Install the same extensions to read them."
        case .aidoku: return "Open the file with Aidoku, then restore it under Settings, Backups."
        case .paperback: return "Open the file with Paperback, then restore it under Settings, Backups."
        case .text: return "One title on each line, with the last chapter you read after it. AniNext can read it back."
        case .json: return "For other tools and lists. AniNext can read it back."
        }
    }
    var warning: String? {
        switch self {
        case .aidoku: return "Restoring a backup replaces the whole library in Aidoku. Make a backup there first if you have series in it. Bookmarked chapters don't come along."
        case .paperback: return "Not tried in Paperback itself yet. Make a backup there first. Bookmarked chapters don't come along."
        case .mihon, .text, .json: return nil
        }
    }
}
