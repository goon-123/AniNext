import SwiftUI
import AnimeCore

/// The lists extensions come from: what each offers, and adding or removing one.
struct MangaListsCard: View {
    @EnvironmentObject private var store: MangaExtensionStore
    @State private var adding = false
    @State private var removing: MangaRepository?
    /// The list whose extensions the page shows; a new one is shown at once.
    @Binding var list: String
    init(list: Binding<String>) { _list = list }
    var body: some View {
        let lists = store.repositories
        VStack(alignment: .leading, spacing: 12) {
            if lists.isEmpty {
                Text("Sources come from extension lists. Add Keiyoushi, the largest one, to browse, install and update them. No server is needed.")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            ForEach(lists) { row($0) }
            if !store.state.repositoryAdded {
                Button { Task { do { try await store.add(.keiyoushi) } catch is CancellationError {} catch { store.error = error.localizedDescription } } } label: {
                    Label("Add Keiyoushi", systemImage: "plus.circle").frame(maxWidth: .infinity, minHeight: 32)
                }.buttonStyle(.borderedProminent).foregroundStyle(Theme.onAccent).disabled(store.busy).accessibilityIdentifier("manga-add-repository")
            }
            HStack(spacing: 10) {
                Button { adding = true } label: {
                    Label(lists.isEmpty ? "Add by link" : "Add a list", systemImage: "link.badge.plus").lineLimit(1).frame(maxWidth: .infinity, minHeight: 32)
                }.disabled(store.busy).accessibilityIdentifier("manga-add-list")
                if !lists.isEmpty {
                    Button { Task { await store.refresh() } } label: {
                        HStack(spacing: 8) {
                            if store.refreshing { ProgressView() } else { Image(systemName: "arrow.clockwise") }
                            Text("Check for updates").lineLimit(1).minimumScaleFactor(0.8)
                        }.frame(maxWidth: .infinity, minHeight: 32)
                    }.disabled(store.busy).accessibilityIdentifier("manga-refresh")
                }
            }.buttonStyle(.bordered).font(.subheadline.weight(.semibold))
        }
        .sheet(isPresented: $adding) { AppNavigationStack { MangaListAddition { list = $0.id } } }
        .confirmationDialog("Remove \(removing.map { store.name($0) } ?? "")?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
                            titleVisibility: .visible, presenting: removing) { chosen in
            Button("Remove list", role: .destructive) { Task { await store.remove(chosen) } }
        } message: { _ in Text("Its installed extensions stay on this device. Add the list again to install more or get updates.") }
    }
    private func row(_ list: MangaRepository) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "shippingbox.fill").foregroundStyle(Theme.accent)
                .frame(width: 40, height: 40).background(Theme.accent.opacity(0.14), in: RoundedRectangle(cornerRadius: 11)).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(store.name(list)).font(.headline).lineLimit(1)
                Text(detail(list)).font(.caption).foregroundStyle(.secondary).lineLimit(2)
            }.frame(maxWidth: .infinity, alignment: .leading)
            Menu {
                if let page = list.pageURL { Link(destination: page) { Label("Open its page", systemImage: "safari") } }
                Button { UIPasteboard.general.url = list.indexURL } label: { Label("Copy link", systemImage: "doc.on.doc") }
                Button(role: .destructive) { removing = list } label: { Label("Remove list", systemImage: "trash") }.disabled(store.busy)
            } label: { Image(systemName: "ellipsis").frame(width: 44, height: 44).contentShape(Rectangle()) }
                .buttonStyle(.borderless)
                .accessibilityLabel("Options for \(store.name(list))")
        }.accessibilityElement(children: .contain).accessibilityIdentifier("manga-list-" + list.label)
    }
    private func detail(_ list: MangaRepository) -> String {
        [store.catalogs[list.id].map { L($0.extensions.count, "1 extension", "\($0.extensions.count.formatted()) extensions") },
         store.checked[list.id].map { L("checked \($0.formatted(.relative(presentation: .named)))") },
         list.isKeiyoushi ? nil : list.label].compactMap { $0 }.joined(separator: " · ")
    }
}

/// Which list to add from; nothing with only one.
struct MangaListPicker: View {
    @EnvironmentObject private var store: MangaExtensionStore
    @Binding var list: String
    init(list: Binding<String>) { _list = list }
    var body: some View {
        if store.repositories.count > 1 {
            Picker("List", selection: Binding(get: { store.repositories.contains { $0.id == list } ? list : "" }, set: { list = $0 })) {
                Text("All lists").tag("")
                ForEach(store.repositories) { Text(store.name($0)).tag($0.id) }
            }.pickerStyle(.menu).accessibilityIdentifier("manga-list-picker")
        }
    }
}

/// One field for a list's link.
private struct MangaListAddition: View {
    @EnvironmentObject private var store: MangaExtensionStore
    @Environment(\.dismiss) private var dismiss
    let added: (MangaRepository) -> Void
    init(added: @escaping (MangaRepository) -> Void) { self.added = added }
    @State private var link = ""
    @State private var failure: String?
    @State private var working = false
    @FocusState private var typing: Bool
    private var words: String { link.trimmingCharacters(in: .whitespacesAndNewlines) }
    var body: some View {
        Form {
            Section {
                TextField("https://…/index.pb", text: $link).textInputAutocapitalization(.never).autocorrectionDisabled()
                    .keyboardType(.URL).submitLabel(.done).focused($typing).onSubmit(add).accessibilityIdentifier("manga-repository-link")
                PasteButton(payloadType: String.self) { values in
                    guard let value = values.first else { return }
                    Task { @MainActor in link = value; failure = nil }
                }.labelStyle(.titleAndIcon)
            } header: { Text("Link of the list") } footer: {
                Text("Its GitHub page works too, and so does an install link for Mihon.")
            }.listRowBackground(Theme.surface)
            if let failure {
                Section { Label(failure, systemImage: "exclamationmark.triangle").font(.subheadline).foregroundStyle(.orange).accessibilityIdentifier("manga-list-failure") }
                    .listRowBackground(Theme.surface)
            }
            Section {
                Button(action: add) {
                    HStack(spacing: 10) {
                        if working { ProgressView() }
                        Text(working ? "Reading the list…" : "Add list").font(.body.weight(.semibold))
                    }.frame(maxWidth: .infinity, minHeight: 32)
                }.disabled(words.isEmpty || working || store.busy).accessibilityIdentifier("manga-list-add")
            } footer: {
                Text("Other lists are made by other people, and AniNext hasn't tested their sources. Their extensions run on this device, so only add lists you trust.")
            }.listRowBackground(Theme.surface)
        }
        .scrollContentBackground(.hidden).background(Theme.background)
        .navigationTitle("Add a list").navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() }.accessibilityIdentifier("manga-list-cancel") } }
        .interactiveDismissDisabled(working)
        .onAppear { typing = true }
    }
    private func add() {
        guard !words.isEmpty, !working, !store.busy else { return }
        failure = nil; typing = false
        do {
            let list = try MangaRepository(words)
            guard !store.repositories.contains(list) else { failure = L("\(store.name(list)) is already added."); return }
            working = true
            Task {
                defer { working = false }
                do { try await store.add(list); added(list); dismiss() }
                catch is CancellationError {} catch { failure = error.localizedDescription }
            }
        } catch { failure = error.localizedDescription }
    }
}
