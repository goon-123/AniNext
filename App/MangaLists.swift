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
                Text(store.listDetail(list)).font(.caption).foregroundStyle(.secondary).lineLimit(2)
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
}

private extension MangaExtensionStore {
    func listDetail(_ list: MangaRepository) -> String {
        [catalogs[list.id].map { L($0.extensions.count, "1 extension", "\($0.extensions.count.formatted()) extensions") },
         checked[list.id].map { L("checked \($0.formatted(.relative(presentation: .named)))") },
         list.isKeiyoushi ? nil : list.label].compactMap { $0 }.joined(separator: " · ")
    }
}

/// The lists on a page of their own: choose whose sources are shown, add one or remove one.
struct MangaListsPage: View {
    @EnvironmentObject private var store: MangaExtensionStore
    @Environment(\.dismiss) private var dismiss
    @Binding var list: String
    init(list: Binding<String>) { _list = list }
    @State private var adding = false
    @State private var removing: MangaRepository?
    /// A new list is shown at once, so there is nothing left to do here.
    @State private var finished = false
    private var chosen: String { store.repositories.count > 1 && store.repositories.contains { $0.id == list } ? list : "" }
    var body: some View {
        let lists = store.repositories
        List {
            Section {
                if lists.count > 1 { choice("", title: L("All lists"), detail: nil) }
                ForEach(lists) { item in
                    HStack(spacing: 6) {
                        choice(lists.count > 1 ? item.id : "", title: store.name(item), detail: store.listDetail(item), id: item.label)
                        Button { removing = item } label: {
                            Image(systemName: "trash").foregroundStyle(.red).frame(width: 44, height: 44).contentShape(Rectangle())
                        }.buttonStyle(.borderless).disabled(store.busy).accessibilityLabel("Remove \(store.name(item))").accessibilityIdentifier("manga-list-remove-" + item.label)
                    }
                    .contextMenu {
                        if let page = item.pageURL { Link(destination: page) { Label("Open its page", systemImage: "safari") } }
                        Button { UIPasteboard.general.url = item.indexURL } label: { Label("Copy link", systemImage: "doc.on.doc") }
                    }
                }
            } footer: { if lists.count > 1 { Text("Tap a list to see only its sources.") } }
                .listRowBackground(Theme.surface)
            Section {
                Button { adding = true } label: { Label("Add a list", systemImage: "plus") }.disabled(store.busy).accessibilityIdentifier("manga-add-list")
                if !store.state.repositoryAdded {
                    Button { Task { do { try await store.add(.keiyoushi) } catch is CancellationError {} catch { store.error = error.localizedDescription } } } label: {
                        Label("Add Keiyoushi", systemImage: "plus.circle")
                    }.disabled(store.busy).accessibilityIdentifier("manga-add-repository")
                }
                if !lists.isEmpty {
                    Button { Task { await store.refresh() } } label: {
                        HStack { Label("Check for updates", systemImage: "arrow.clockwise"); Spacer(); if store.refreshing { ProgressView() } }
                    }.disabled(store.busy).accessibilityIdentifier("manga-refresh")
                }
            }.listRowBackground(Theme.surface)
            if let error = store.error {
                Section { Label(error, systemImage: "exclamationmark.triangle").font(.subheadline).foregroundStyle(.orange) }.listRowBackground(Theme.surface)
            }
        }
        .scrollContentBackground(.hidden).background(Theme.background).tint(Theme.accent)
        .navigationTitle("Lists").navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() }.accessibilityIdentifier("manga-lists-done") } }
        .sheet(isPresented: $adding, onDismiss: { if finished { dismiss() } }) {
            AppNavigationStack { MangaListAddition { list = $0.id; finished = true } }
        }
        .confirmationDialog("Remove \(removing.map { store.name($0) } ?? "")?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
                            titleVisibility: .visible, presenting: removing) { chosen in
            Button("Remove list", role: .destructive) { Task { await store.remove(chosen); if list == chosen.id { list = "" } } }
        } message: { _ in Text("Its installed extensions stay on this device. Add the list again to install more or get updates.") }
    }
    private func choice(_ value: String, title: String, detail: String?, id: String = "all") -> some View {
        Button { list = value; dismiss() } label: {
            HStack(spacing: 12) {
                Image(systemName: chosen == value ? "checkmark.circle.fill" : "circle").font(.title3).foregroundStyle(chosen == value ? Theme.accent : Color.secondary).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).foregroundStyle(Color.primary).lineLimit(1)
                    if let detail { Text(detail).font(.footnote).foregroundStyle(Color.secondary).lineLimit(2).multilineTextAlignment(.leading) }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.frame(minHeight: 44).contentShape(Rectangle())
        }.buttonStyle(.borderless).accessibilityElement(children: .combine).accessibilityAddTraits(chosen == value ? [.isButton, .isSelected] : .isButton)
            .accessibilityIdentifier("manga-list-" + id)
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
