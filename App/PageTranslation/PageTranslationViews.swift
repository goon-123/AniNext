import SwiftUI
import AnimeCore

/// The reader's button: a tap translates or shows the original, holding it opens the options.
struct PageTranslationButton: View {
    @ObservedObject var translation: PageTranslation
    let source: MangaSourceReference
    @Binding var options: Bool
    var body: some View {
        Button {
            if translation.isOn { translation.stop() }
            else if PageTranslationSettings.shared.choice.explained { translation.start(source: source) }
            else { options = true }
        } label: {
            Image(systemName: translation.isOn ? "character.bubble.fill" : "character.bubble")
                .font(.system(size: 17, weight: .semibold)).frame(width: 46, height: 46)
                .foregroundStyle(translation.isOn ? MangaStyle.accent : .white)
                .readerControlSurface(in: Circle())
        }.buttonStyle(.plain).contentShape(.contextMenuPreview, Circle())
            .contextMenu { Button("Translation options", systemImage: "slider.horizontal.3") { options = true } }
            .accessibilityLabel(translation.isOn ? "Show original pages" : "Translate pages")
            .accessibilityValue(translation.isOn ? "On" : "Off").accessibilityIdentifier("webtoon-translate")
    }
}

/// Says that the page on screen is being translated, or why it isn't.
struct PageTranslationPill: View {
    @ObservedObject var translation: PageTranslation
    @Binding var options: Bool
    var body: some View {
        Group {
            switch translation.status {
            case .idle, .working:
                VStack(spacing: 8) {
                    if translation.status == .working {
                        HStack(spacing: 8) { ProgressView().controlSize(.small); Text("Translating…").font(.caption.bold()) }
                            .padding(.horizontal, 14).padding(.vertical, 9).readerControlSurface(in: Capsule())
                            .accessibilityElement(children: .combine).accessibilityIdentifier("webtoon-translating")
                    }
                    if let notice = translation.notice {
                        Text(notice).font(.caption).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                            .padding(.horizontal, 14).padding(.vertical, 9).frame(maxWidth: 420)
                            .readerControlSurface(in: RoundedRectangle(cornerRadius: 16)).padding(.horizontal, 16)
                            .accessibilityIdentifier("webtoon-translate-notice")
                    }
                }.allowsHitTesting(false)
            case .failed(let reason):
                VStack(alignment: .leading, spacing: 8) {
                    Text(reason).font(.caption).fixedSize(horizontal: false, vertical: true).accessibilityIdentifier("webtoon-translate-error")
                    HStack(spacing: 18) {
                        Button("Retry") { translation.retry() }.accessibilityIdentifier("webtoon-translate-retry")
                        if DevicePageTranslator.isAvailable, PageTranslationSettings.shared.choice.engine != .device {
                            Button("Use this device") { translation.useDevice() }.accessibilityIdentifier("webtoon-translate-on-device")
                        }
                        Button("Options") { options = true }.accessibilityIdentifier("webtoon-translate-options")
                        Button("Stop") { translation.stop() }.accessibilityIdentifier("webtoon-translate-stop")
                    }.font(.caption.bold()).frame(minHeight: 30)
                }.padding(.horizontal, 16).padding(.vertical, 10).frame(maxWidth: 420, alignment: .leading)
                    .readerControlSurface(in: RoundedRectangle(cornerRadius: 18)).padding(.horizontal, 16)
            }
        }.foregroundStyle(.white)
    }
}

/// What the reader needs around its pages: the options, Apple's translator and room in memory.
struct PageTranslationReader: ViewModifier {
    let translation: PageTranslation
    let source: MangaSourceReference
    @Binding var options: Bool
    func body(content: Content) -> some View {
        content.lendsDeviceTranslator()
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification)) { _ in translation.lowMemory() }
            .sheet(isPresented: $options, onDismiss: { translation.settingsClosed() }) {
                PageTranslationSheet(translation: translation, source: source).presentationDragIndicator(.visible)
            }
    }
}

/// The reader's sheet.
struct PageTranslationSheet: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var translation: PageTranslation
    let source: MangaSourceReference
    var body: some View {
        AppNavigationStack {
            PageTranslationForm(source: source)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
                .safeAreaInset(edge: .bottom) {
                    if !translation.isOn {
                        Button {
                            PageTranslationSettings.shared.choice.explained = true
                            translation.start(source: source); dismiss()
                        } label: { Text("Translate").fontWeight(.semibold).frame(maxWidth: .infinity, minHeight: 34) }
                            .buttonStyle(.borderedProminent).foregroundStyle(.black)
                            .padding(.horizontal, 20).padding(.vertical, 10).background(.bar)
                            .accessibilityIdentifier("translate-start")
                    }
                }
        }.environment(\.colorScheme, .dark).tint(MangaStyle.accent)
    }
}

/// The languages and who translates, in the reader's sheet and in Settings.
struct PageTranslationForm: View {
    /// The source being read; nil in Settings.
    var source: MangaSourceReference?
    @ObservedObject private var settings = PageTranslationSettings.shared
    @State private var keys: Set<PageTranslationEngine> = []
    @State private var opened: PageTranslationEngine?
    @State private var saved = 0

    private var automatic: String {
        guard let language = source.flatMap({ PageTranslationLanguage.source($0.language) }) else { return L("Automatic") }
        return L("Automatic: \(PageTranslationLanguage.title(language))")
    }
    var body: some View {
        Form {
            Section {
                Picker("Translate into", selection: $settings.choice.target) {
                    ForEach(PageTranslationLanguage.targets, id: \.self) { Text(PageTranslationLanguage.title($0)).tag($0) }
                }.accessibilityIdentifier("translate-into")
                Picker("Pages are in", selection: $settings.choice.source) {
                    Text(automatic).tag(String?.none)
                    ForEach(PageTranslationLanguage.sources, id: \.self) { Text(PageTranslationLanguage.title($0)).tag(String?.some($0)) }
                }.accessibilityIdentifier("translate-from")
            } footer: {
                if settings.choice.source == nil { Text("Automatic goes by the source's language, or by the letters on the page.") }
            }
            Section {
                ForEach(Array(PageTranslationEngine.free.enumerated()), id: \.element) { item in row(item.element, place: item.offset + 1) }
            } header: { Text("Free, best first") } footer: {
                Text("The words are read from the page on this device. Only the words are sent to the translator you choose, never the picture. A downloaded model, Apple Intelligence and On this device send nothing.")
            }
            Section {
                ForEach(PageTranslationEngine.paid) { row($0) }
            } header: { Text("Paid by use, with your own key") }
            Section {
                Toggle("Switch by itself", isOn: $settings.choice.switches).accessibilityIdentifier("translate-switch")
            } footer: {
                Text("When a translator is busy or reaches its limit, the next free one takes over, in the order above. A paid one is only used if you choose it. If you choose one that sends nothing, nothing is ever sent.")
            }
            Section {
                Label("New: report pages that look wrong", systemImage: "flask").alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
                LabeledContent("Saved translations", value: ByteCountFormatter.string(fromByteCount: Int64(saved), countStyle: .file))
                Button("Clear saved translations", role: .destructive) {
                    Task { await PageTranslationSettings.archive.clear(); saved = await PageTranslationSettings.archive.size() }
                }.disabled(saved == 0).accessibilityIdentifier("translate-clear")
            } footer: { Text("A page you read again isn't sent again.") }
        }.pageTranslationSpacing().navigationTitle("Translate pages").navigationBarTitleDisplayMode(.inline)
            .navigationDestination(item: $opened) { if $0 == .local { PageLocalModelPage() } else { PageTranslationKeyPage(engine: $0) } }
            .task { saved = await PageTranslationSettings.archive.size() }
            .onAppear(perform: checkKeys).onChange(of: opened) { _, _ in checkKeys() }
    }
    private func checkKeys() {
        keys = Set(PageTranslationEngine.allCases.filter { $0.needsKey && (try? PageTranslationKeychain.read($0)) != nil })
    }
    private func detail(_ engine: PageTranslationEngine) -> String {
        switch engine {
        case .google: return L("No account needed")
        case .local: return settings.localModel?.name ?? L("Private and without limits. Download it once")
        case .intelligence: return IntelligencePageTranslator.obstacle ?? L("Works offline, nothing to download")
        case .gemini where !keys.contains(engine): return L("Reads most naturally. Needs a free key from Google")
        case .device: return DevicePageTranslator.isAvailable ? L("Works offline once a language is downloaded") : L("Needs iOS 18 or later")
        case .claude, .chatGPT, .gemini: 
            if !keys.contains(engine) { return L("With your own key") }
            return settings.choice.model(engine).isEmpty ? L("Choose a model") : settings.choice.model(engine)
        }
    }
    /// Whether its own page comes first. A key outlives the app in the Keychain, the chosen model doesn't.
    private func needsPage(_ engine: PageTranslationEngine) -> Bool {
        if engine.needsKey { return !keys.contains(engine) || settings.choice.model(engine).isEmpty }
        return engine == .local && (settings.localModel == nil || LocalPageTranslator.obstacle != nil)
    }
    private func usable(_ engine: PageTranslationEngine) -> Bool {
        switch engine {
        case .device: DevicePageTranslator.isAvailable
        case .intelligence: IntelligencePageTranslator.obstacle == nil
        default: true
        }
    }
    private func row(_ engine: PageTranslationEngine, place: Int? = nil) -> some View {
        HStack(spacing: 12) {
            Button {
                if needsPage(engine) { opened = engine } else { settings.choice.engine = engine }
            } label: {
                HStack(spacing: 12) {
                    if let place { Text(place, format: .number).font(.callout.monospacedDigit()).foregroundStyle(Color.secondary).accessibilityHidden(true) }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(engine.title).foregroundStyle(Color.primary)
                        Text(detail(engine)).font(.caption).foregroundStyle(Color.secondary).multilineTextAlignment(.leading)
                        if let rest = settings.rest(engine) {
                            Text("\(rest.reason.brief) Tried again at \(rest.until.formatted(date: .omitted, time: .shortened)).").font(.caption).foregroundStyle(.orange)
                        }
                    }
                    Spacer(minLength: 0)
                    if settings.choice.engine == engine { Image(systemName: "checkmark").fontWeight(.semibold).foregroundStyle(MangaStyle.accent) }
                }.contentShape(Rectangle())
            }.accessibilityAddTraits(settings.choice.engine == engine ? .isSelected : []).accessibilityIdentifier("translate-with-" + engine.rawValue)
            if engine == .local, settings.localModel != nil {
                Button { opened = engine } label: { Image(systemName: "arrow.down.circle").frame(minWidth: 44, minHeight: 34) }
                    .accessibilityLabel("Downloaded models").accessibilityIdentifier("translate-models")
            }
            if engine.needsKey, keys.contains(engine) {
                Button { opened = engine } label: { Image(systemName: "key").frame(minWidth: 44, minHeight: 34) }
                    .accessibilityLabel("\(engine.title) key").accessibilityIdentifier("translate-key-" + engine.rawValue)
            }
        }.buttonStyle(.borderless).disabled(!usable(engine))
    }
}

extension View {
    /// The same gaps between all groups, also where one has no title or text under it.
    func pageTranslationSpacing() -> some View { listSectionSpacing(22).contentMargins(.top, 12, for: .scrollContent) }
}

/// Adds, checks and removes one service's key, and picks its model.
private struct PageTranslationKeyPage: View {
    let engine: PageTranslationEngine
    @ObservedObject private var settings = PageTranslationSettings.shared
    @State private var typed = ""
    /// The last letters of the saved key.
    @State private var ending: String?
    @State private var models: [String] = []
    @State private var checking = false
    @State private var error: String?
    @FocusState private var focused: Bool

    var body: some View {
        Form {
            if let ending {
                Section {
                    LabeledContent("Key", value: "…" + ending).privacySensitive()
                    if models.isEmpty { LabeledContent("Model", value: settings.choice.model(engine)) }
                    else {
                        Picker("Model", selection: Binding(get: { settings.choice.model(engine) }, set: { settings.choice.models[engine.rawValue] = $0 })) {
                            ForEach(models, id: \.self) { model in
                                Text(verbatim: model == settings.choice.recommended?[engine.rawValue] ? model + " · " + L("Recommended") : model).tag(model)
                            }
                        }.accessibilityIdentifier("translate-model")
                    }
                    if let page = engine.billingPage {
                        Link(destination: page) { Label("Add credit to your \(engine.title) account", systemImage: "arrow.up.right.square") }
                    }
                    if checking { HStack(spacing: 8) { ProgressView().controlSize(.small); Text("Checking…") } }
                    Button("Remove key", role: .destructive, action: remove).accessibilityIdentifier("translate-key-remove")
                } footer: {
                    if engine == .gemini { Text("Without billing on your Google account this is free, up to a number of pages a day. The small “lite” models allow the most. Google may use what is sent for free to improve its products.") }
                    else { Text("Small models are quick and cost little. Larger ones write better and cost more. Your \(engine.title) account pays for it.") }
                }
            } else {
                Section {
                    if let page = engine.keyPage {
                        Link(destination: page) { Label("Create a \(engine.title) key", systemImage: "arrow.up.right.square") }
                    }
                    SecureField("Paste your key", text: $typed)
                        .textInputAutocapitalization(.never).autocorrectionDisabled().privacySensitive()
                        .focused($focused).submitLabel(.go).onSubmit(add).accessibilityIdentifier("translate-key-field")
                    Button(action: add) {
                        HStack(spacing: 8) {
                            if checking { ProgressView().controlSize(.small) }
                            Text(checking ? "Checking…" : "Check and save")
                        }
                    }.disabled(checking || trimmed.isEmpty).accessibilityIdentifier("translate-key-save")
                } footer: {
                    VStack(alignment: .leading, spacing: 6) {
                        if engine == .claude { Text("A key is paid for by use. A Claude Pro or Max plan doesn't include one.") }
                        if engine == .gemini { Text("The key is free and needs no payment card. Google may use what is sent for free to improve its products.") }
                        if engine == .chatGPT { Text("A key is paid for by use. A ChatGPT Plus or Pro plan doesn't include one.") }
                        Label("Your key stays in this device’s Keychain. It isn't in backups, sync or exports.", systemImage: "lock.fill")
                    }
                }
            }
            if let error { Section { Text(error).foregroundStyle(.orange).accessibilityIdentifier("translate-key-error") } }
        }.navigationTitle(engine.title).navigationBarTitleDisplayMode(.inline)
            .task { await open() }.onDisappear { typed = "" }
    }
    private var trimmed: String { typed.trimmingCharacters(in: .whitespacesAndNewlines) }
    private func open() async {
        guard let key = try? PageTranslationKeychain.read(engine) else { return }
        ending = String(key.suffix(4))
        if let found = try? await PageTranslationModels.list(engine, key: key) { show(found) }
    }
    private func show(_ found: [String]) {
        let chosen = settings.choice.model(engine)
        models = found.contains(chosen) || chosen.isEmpty ? found : [chosen] + found
        let best = PageTranslationModels.recommended(found, engine: engine)
        if chosen.isEmpty { settings.choice.models[engine.rawValue] = best }
        if settings.choice.recommended?[engine.rawValue] != best { settings.choice.recommended = (settings.choice.recommended ?? [:]).merging([engine.rawValue: best ?? ""]) { $1 }.filter { !$0.value.isEmpty } }
    }
    /// Asking for the list of models costs nothing and shows whether the key works.
    private func add() {
        guard !checking, !trimmed.isEmpty else { return }
        let key = trimmed
        focused = false; checking = true; error = nil
        Task {
            do {
                let found = try await PageTranslationModels.list(engine, key: key)
                try PageTranslationKeychain.save(key, engine)
                typed = ""; ending = String(key.suffix(4)); show(found)
                settings.choice.engine = engine
                // The list says nothing about credit. One word does, for next to nothing.
                _ = try await AIPageTranslator(engine: engine, model: settings.choice.model(engine), key: key)
                    .translate(.init(texts: ["안녕하세요"], source: "ko", target: "en"))
            } catch { self.error = error.localizedDescription }
            checking = false
        }
    }
    private func remove() {
        PageTranslationKeychain.remove(engine)
        settings.choice.models[engine.rawValue] = nil
        if settings.choice.engine == engine { settings.choice.engine = .google }
        ending = nil; models = []; error = nil
    }
}

/// Whose work this uses, in Settings › About.
struct PageTranslationCredits: View {
    var body: some View {
        Section("Page translation") {
            Link(destination: URL(string: "https://github.com/yorinapp/yorin")!) { Text(verbatim: "Yorin") }
            Text("Finding speech balloons and lettering the translation use code adapted from Yorin, under the Apache License 2.0.").font(.caption).foregroundStyle(.secondary)
            NavigationLink("Page translation licenses") {
                ScrollView {
                    Text((Bundle.main.url(forResource: "PageTranslationLicenses", withExtension: "txt").flatMap { try? String(contentsOf: $0, encoding: .utf8) }) ?? L("License notices are unavailable in this build."))
                        .font(.caption.monospaced()).textSelection(.enabled).padding()
                }.navigationTitle("Page translation licenses").navigationBarTitleDisplayMode(.inline)
            }
        }
    }
}
