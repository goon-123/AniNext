import CryptoKit
import SwiftUI
import AnimeCore

/// Downloads, checks and deletes the models that run on this device. They aren't in backups.
@MainActor
final class PageLocalModelStore: NSObject, ObservableObject {
    static let shared = PageLocalModelStore()
    enum State: Equatable {
        case none, checking, ready
        case downloading(Int64)
        case stopped(String)
    }
    @Published private(set) var states: [String: State] = [:]
    private var tasks: [String: URLSessionDownloadTask] = [:]
    /// Cut off by leaving the app or losing the connection, not by the person.
    private var interrupted = Set<String>()
    private lazy var session: URLSession = {
        let configuration = URLSessionConfiguration.default
        configuration.urlCache = nil; configuration.timeoutIntervalForRequest = 60; configuration.timeoutIntervalForResource = 6 * 3600
        let session = URLSession(configuration: configuration, delegate: self, delegateQueue: .main)
        AppNetworkSessions.shared.register(session)
        return session
    }()
    nonisolated private static let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("PageModels", isDirectory: true)
    nonisolated static func file(_ model: PageLocalModel) -> URL { folder.appendingPathComponent(model.id + ".gguf") }
    nonisolated private static func part(_ id: String) -> URL { folder.appendingPathComponent(id + ".part") }
    nonisolated private static func rest(_ id: String) -> URL { folder.appendingPathComponent(id + ".resume") }
    /// Only a checked file has this name.
    nonisolated static func isReady(_ model: PageLocalModel) -> Bool {
        (try? file(model).resourceValues(forKeys: [.fileSizeKey]))?.fileSize.map(Int64.init) == model.bytes
    }

    override private init() {
        super.init()
        refresh()
        NotificationCenter.default.addObserver(self, selector: #selector(back), name: UIApplication.didBecomeActiveNotification, object: nil)
    }
    func refresh() {
        for model in PageLocalModel.all where tasks[model.id] == nil && states[model.id] != .checking {
            if Self.isReady(model) { states[model.id] = .ready }
            else if case .stopped = states[model.id] {} else { states[model.id] = State.none }
        }
    }
    func state(_ model: PageLocalModel) -> State { states[model.id] ?? .none }
    @objc private func back() { for id in interrupted { if let model = PageLocalModel.find(id) { download(model) } } }

    func download(_ model: PageLocalModel) {
        guard tasks[model.id] == nil, state(model) != .ready, state(model) != .checking else { return }
        interrupted.remove(model.id)
        do {
            try FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
            var folder = Self.folder, values = URLResourceValues(); values.isExcludedFromBackup = true
            try folder.setResourceValues(values)
        } catch { states[model.id] = .stopped(error.localizedDescription); return }
        let free = (try? Self.folder.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?.volumeAvailableCapacityForImportantUsage ?? .max
        guard free > model.bytes + 500_000_000 else { states[model.id] = .stopped(L("There isn't enough free storage for this model.")); return }
        let task: URLSessionDownloadTask
        if let rest = try? Data(contentsOf: Self.rest(model.id)) {
            try? FileManager.default.removeItem(at: Self.rest(model.id))
            task = session.downloadTask(withResumeData: rest)
        } else {
            var request = URLRequest(url: model.url)
            // The same choice as for episodes and chapters.
            request.allowsCellularAccess = OfflineDownloadStore.shared.allowsCellular
            task = session.downloadTask(with: request)
        }
        task.taskDescription = model.id
        tasks[model.id] = task; states[model.id] = .downloading(task.countOfBytesReceived)
        task.resume()
    }
    func cancel(_ model: PageLocalModel) {
        tasks.removeValue(forKey: model.id)?.cancel()
        try? FileManager.default.removeItem(at: Self.rest(model.id))
        states[model.id] = State.none
    }
    func delete(_ model: PageLocalModel) {
        #if canImport(llama)
        PageLocalModelEngine.shared.putAway()
        #endif
        for file in [Self.file(model), Self.part(model.id), Self.rest(model.id)] { try? FileManager.default.removeItem(at: file) }
        states[model.id] = State.none
    }

    private func arrived(_ id: String, _ problem: String?) {
        tasks[id] = nil
        guard let model = PageLocalModel.find(id) else { return }
        if let problem { states[id] = .stopped(problem); return }
        states[id] = .checking
        Task {
            let good = await Task.detached(priority: .userInitiated) { Self.accept(model) }.value
            states[id] = good ? .ready : .stopped(L("The file arrived damaged. Download it again."))
        }
    }
    /// Only the exact file that was meant is ever opened.
    nonisolated private static func accept(_ model: PageLocalModel) -> Bool {
        let part = part(model.id)
        defer { try? FileManager.default.removeItem(at: part) }
        guard (try? FileManager.default.attributesOfItem(atPath: part.path)[.size] as? Int64) == model.bytes, let handle = try? FileHandle(forReadingFrom: part) else { return false }
        defer { try? handle.close() }
        var hash = SHA256()
        while let data = autoreleasepool(invoking: { try? handle.read(upToCount: 4_000_000) }), !data.isEmpty { hash.update(data: data) }
        guard hash.finalize().map({ String(format: "%02x", $0) }).joined() == model.sha256 else { return false }
        try? FileManager.default.removeItem(at: file(model))
        return (try? FileManager.default.moveItem(at: part, to: file(model))) != nil
    }
}

extension PageLocalModelStore: URLSessionDownloadDelegate {
    nonisolated func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        MainActor.assumeIsolated {
            guard let id = downloadTask.taskDescription, tasks[id] === downloadTask, case .downloading(let shown) = states[id] else { return }
            if totalBytesWritten - shown > 8_000_000 { states[id] = .downloading(totalBytesWritten) }
        }
    }
    nonisolated func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        MainActor.assumeIsolated {
            guard let id = downloadTask.taskDescription, tasks[id] === downloadTask else { return }
            let status = (downloadTask.response as? HTTPURLResponse)?.statusCode ?? 0
            guard status == 200 || status == 206 else { arrived(id, L("The download was refused (\(String(status))). Try again later.")); return }
            // The file is gone once this returns.
            try? FileManager.default.removeItem(at: Self.part(id))
            do { try FileManager.default.moveItem(at: location, to: Self.part(id)); arrived(id, nil) }
            catch { arrived(id, error.localizedDescription) }
        }
    }
    nonisolated func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let error else { return }
        MainActor.assumeIsolated {
            guard let id = task.taskDescription, tasks[id] === task else { return }
            if let rest = (error as NSError).userInfo[NSURLSessionDownloadTaskResumeData] as? Data {
                try? rest.write(to: Self.rest(id), options: .atomic); interrupted.insert(id)
            }
            arrived(id, error.localizedDescription)
        }
    }
}

/// The models, in Translate pages.
struct PageLocalModelPage: View {
    @ObservedObject private var store = PageLocalModelStore.shared
    @ObservedObject private var settings = PageTranslationSettings.shared
    private let memory = ProcessInfo.processInfo.physicalMemory
    private var recommended: PageLocalModel? { PageLocalModel.all.first { $0.runs(on: memory) } }
    var body: some View {
        Form {
            Section {
                Text("A model you download once translates on this device. Nothing is sent anywhere, there are no limits, and no service decides what may be translated.").font(.callout)
                if let obstacle = LocalPageTranslator.obstacle { Text(obstacle).font(.callout).foregroundStyle(.orange).accessibilityIdentifier("local-model-obstacle") }
            }
            ForEach(PageLocalModel.all) { model in
                Section {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(verbatim: model == recommended ? model.name + " · " + L("Recommended") : model.name).fontWeight(.semibold)
                        Text(verbatim: ByteCountFormatter.string(fromByteCount: model.bytes, countStyle: .file) + " · " + model.license).font(.caption).foregroundStyle(Color.secondary)
                    }
                    if model.runs(on: memory) { controls(model) }
                    else { Text("Needs a device with more memory").font(.caption).foregroundStyle(Color.secondary) }
                } footer: {
                    if model == PageLocalModel.all.last { Text("Downloads use Wi-Fi, unless mobile data is on under Downloads. Keep AniNext open meanwhile; if it stops, it goes on when you come back. A page takes longer than with a service, and the device gets warm.") }
                }
            }
        }.pageTranslationSpacing().navigationTitle("Downloaded models").navigationBarTitleDisplayMode(.inline).onAppear { store.refresh() }
    }
    @ViewBuilder private func controls(_ model: PageLocalModel) -> some View {
        switch store.state(model) {
        case .none: button(model, L("Download"))
        case .stopped(let reason):
            Text(reason).font(.caption).foregroundStyle(.orange)
            button(model, L("Try again"))
        case .downloading(let done):
            VStack(alignment: .leading, spacing: 6) {
                ProgressView(value: min(1, Double(done) / Double(model.bytes)))
                Text(verbatim: ByteCountFormatter.string(fromByteCount: done, countStyle: .file) + " / " + ByteCountFormatter.string(fromByteCount: model.bytes, countStyle: .file)).font(.caption.monospacedDigit()).foregroundStyle(Color.secondary)
            }
            Button("Cancel", role: .cancel) { store.cancel(model) }
        case .checking: HStack(spacing: 8) { ProgressView().controlSize(.small); Text("Checking…") }
        case .ready:
            let chosen = settings.choice.engine == .local && settings.choice.localModel == model.id
            Button { settings.choice.localModel = model.id; settings.choice.engine = .local } label: {
                HStack { Text(chosen ? "In use" : "Use this model"); Spacer(); if chosen { Image(systemName: "checkmark").fontWeight(.semibold) } }
            }.disabled(LocalPageTranslator.obstacle != nil).accessibilityIdentifier("local-model-use-" + model.id)
            Button("Delete", role: .destructive) {
                store.delete(model)
                if settings.choice.localModel == model.id { settings.choice.localModel = nil; if settings.choice.engine == .local { settings.choice.engine = .google } }
            }
        }
    }
    private func button(_ model: PageLocalModel, _ title: String) -> some View {
        Button(title) { store.download(model) }.disabled(LocalPageTranslator.obstacle != nil).accessibilityIdentifier("local-model-download-" + model.id)
    }
}
