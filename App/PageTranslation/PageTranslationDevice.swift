// The way Apple's translator is handed from a view to the page being translated is adapted
// from Yorin (https://github.com/yorinapp/yorin), Apache License 2.0.
// See App/PageTranslationLicenses.txt.

import SwiftUI
import Translation
import AnimeCore

/// Apple's translator, which works without a connection once a language is downloaded.
/// iOS only gives it to a view, so the reader carries one that lends it out.
struct DevicePageTranslator: PageTranslator {
    let name = "device"
    var title: String { PageTranslationEngine.device.title }
    /// Whether iOS may ask to download a language. Not while someone only reads on.
    var asks = true
    static var isAvailable: Bool { if #available(iOS 18.0, *) { true } else { false } }
    func translate(_ job: PageTranslationJob) async throws -> [String] {
        guard #available(iOS 18.0, *) else { throw PageTranslationError.unavailable(L("Translating on this device needs iOS 18 or later.")) }
        guard let source = job.source else { throw PageTranslationError.unavailable(L("Choose the language of these pages first.")) }
        let from = Locale.Language(identifier: source), to = Locale.Language(identifier: job.target)
        let status = await LanguageAvailability().status(from: from, to: to)
        if status == .unsupported {
            throw PageTranslationError.unavailable(L("Apple can't translate between these two languages. Choose another translator."))
        }
        if !asks, status != .installed { throw PageTranslationError.unavailable(L("The languages were not downloaded.")) }
        return try await DeviceTranslationLender.shared.translate(job.texts, from: from, to: to)
    }
}

/// One page at a time asks here; the view below answers with the translator iOS gave it.
@available(iOS 18.0, *)
@MainActor
final class DeviceTranslationLender: ObservableObject {
    static let shared = DeviceTranslationLender()
    @Published fileprivate var configuration: TranslationSession.Configuration?
    fileprivate var views = 0 { didSet { if views == 0 { finish(.failure(CancellationError())); configuration = nil } } }
    private var texts: [String] = []
    private var waiting: (id: UUID, answer: CheckedContinuation<[String], Error>)?

    func translate(_ texts: [String], from: Locale.Language, to: Locale.Language) async throws -> [String] {
        finish(.failure(CancellationError()))
        guard views > 0 else { throw PageTranslationError.unavailable(L("Open a chapter to translate on this device.")) }
        let id = UUID()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                self.texts = texts
                waiting = (id, continuation)
                var wanted = configuration ?? .init(source: from, target: to)
                if wanted.source != from || wanted.target != to { wanted = .init(source: from, target: to) }
                else if configuration != nil { wanted.invalidate() }
                configuration = wanted
            }
        } onCancel: {
            Task { @MainActor in if self.waiting?.id == id { self.finish(.failure(CancellationError())) } }
        }
    }
    fileprivate func begin() -> (UUID, [String])? { waiting.map { ($0.id, texts) } }
    fileprivate func finish(_ id: UUID, _ result: Result<[String], Error>) { if waiting?.id == id { finish(result) } }
    private func finish(_ result: Result<[String], Error>) {
        let answer = waiting?.answer
        waiting = nil
        answer?.resume(with: result)
    }
}

@available(iOS 18.0, *)
private struct DeviceTranslationHost: ViewModifier {
    @ObservedObject private var lender = DeviceTranslationLender.shared
    func body(content: Content) -> some View {
        content.translationTask(lender.configuration) { session in
            guard let (id, texts) = await lender.begin() else { return }
            do {
                // Asks to download a language the first time.
                try await session.prepareTranslation()
                let requests = texts.enumerated().map { TranslationSession.Request(sourceText: $0.element, clientIdentifier: String($0.offset)) }
                var found = texts
                for answer in try await session.translations(from: requests) {
                    if let index = answer.clientIdentifier.flatMap(Int.init), found.indices.contains(index) { found[index] = answer.targetText }
                }
                await lender.finish(id, .success(found))
            } catch {
                await lender.finish(id, .failure(error is CancellationError ? PageTranslationError.unavailable(L("The languages were not downloaded.")) : PageTranslationError.unavailable(error.localizedDescription)))
            }
        }
        .onAppear { lender.views += 1 }.onDisappear { lender.views -= 1 }
    }
}

extension View {
    /// Lends Apple's translator while this view is on screen.
    @ViewBuilder func lendsDeviceTranslator() -> some View {
        if #available(iOS 18.0, *) { modifier(DeviceTranslationHost()) } else { self }
    }
}
