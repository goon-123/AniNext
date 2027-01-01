import CryptoKit
import SwiftUI
import AnimeCore

/// Translates the pages of an open chapter, one after the other: the one on screen first,
/// then the next ones. The reader shows its own page until a translated one of the same
/// size is ready, and keeps it when something fails. Nothing here runs before the person
/// taps Translate.
@MainActor
final class PageTranslation: ObservableObject {
    /// A page the reader wants translated.
    struct Request {
        let key: MangaImageKey
        let width: Int
        let onScreen: Bool
        let load: @Sendable () async throws -> Data
    }
    enum Status: Equatable {
        case idle
        /// The page on screen is being translated.
        case working
        case failed(String)
    }
    @Published private(set) var isOn = false
    @Published private(set) var status = Status.idle
    /// Says for a moment that someone else is translating, and why.
    @Published private(set) var notice: String?
    private var noticed = Set<String>()

    /// The canvas on screen. A page is ready, or with nil every page changed.
    private var reader: (id: ObjectIdentifier, changed: (MangaImageKey?) -> Void)?
    func attach(_ owner: AnyObject, changed: @escaping (MangaImageKey?) -> Void) { reader = (ObjectIdentifier(owner), changed) }
    func detach(_ owner: AnyObject) {
        guard reader?.id == ObjectIdentifier(owner) else { return }
        reader = nil; wanted = []
    }

    private struct Picture { let bitmap: MangaBitmap; let width: Int }
    private var pictures: [MangaImageKey: Picture] = [:]
    /// Most recently used last.
    private var order: [MangaImageKey] = []
    private static let memory = 96_000_000
    /// Pages without words.
    private var wordless = Set<MangaImageKey>()
    /// Pages that didn't load, how often, and when to look again. The reader shows
    /// and retries those itself, so this waits longer each time.
    private var missing: [MangaImageKey: (tries: Int, next: Date)] = [:]
    private var wanted: [Request] = []
    private var worker: (id: UUID, key: MangaImageKey, task: Task<Void, Never>)?
    private var used: PageTranslationSettings.Choice?
    /// The language found on earlier pages of this source.
    private var foundLanguage: String?
    /// What was said on the page before.
    private var context: [String] = []

    /// The source's language, such as "ja".
    private var declared = ""

    /// What pages are made with. Tests bring their own.
    struct Tools: Sendable {
        let turns: PageTranslationTurns
        let archive: PageTranslationArchive
        let read: @Sendable (CGImage, String?) throws -> [PageTextLine]
        init(turns: PageTranslationTurns, archive: PageTranslationArchive,
             read: @escaping @Sendable (CGImage, String?) throws -> [PageTextLine] = { try PageTextReader.lines(on: $0, language: $1) }) {
            self.turns = turns; self.archive = archive; self.read = read
        }
    }
    private let tools: @MainActor () throws -> Tools
    init(tools: @escaping @MainActor () throws -> Tools = { try PageTranslationSettings.shared.tools() }) { self.tools = tools }

    func start(source: MangaSourceReference) {
        if declared != source.language { foundLanguage = nil }
        declared = source.language
        let choice = PageTranslationSettings.shared.choice
        if used != choice { forget(); used = choice }
        PageTranslationSettings.rests.clear(); noticed.removeAll()
        status = .idle; isOn = true
        reader?.changed(nil)
        work()
    }
    /// Shows the original pages again. The translated ones stay ready for a while.
    func stop() {
        guard isOn else { return }
        isOn = false; status = .idle; notice = nil; wanted = []
        worker?.task.cancel(); worker = nil
        reader?.changed(nil)
    }
    func retry() { PageTranslationSettings.rests.clear(); missing.removeAll(); status = .idle; reader?.changed(nil); work() }
    /// The chosen translator doesn't answer: Apple's needs no one.
    func useDevice() {
        PageTranslationSettings.shared.choice.engine = .device
        settingsClosed()
    }
    /// The settings were open: another language or translator starts over.
    func settingsClosed() {
        guard isOn, used != PageTranslationSettings.shared.choice else { if case .failed = status, isOn { retry() }; return }
        used = PageTranslationSettings.shared.choice
        PageTranslationSettings.rests.clear(); noticed.removeAll()
        forget(); status = .idle; notice = nil
        reader?.changed(nil)
        work()
    }
    private func forget() {
        worker?.task.cancel(); worker = nil
        pictures.removeAll(); order.removeAll(); wordless.removeAll(); missing.removeAll()
        foundLanguage = nil; context = []
    }
    /// The memory is needed elsewhere; the pages are made again from what's saved.
    func lowMemory() {
        let kept = Set(wanted.filter(\.onScreen).map(\.key))
        pictures = pictures.filter { kept.contains($0.key) }; order.removeAll { !kept.contains($0) }
    }

    /// The translated page in place of `original`, when it's ready and exactly as large.
    func picture(_ key: MangaImageKey, instead original: MangaBitmap) -> MangaBitmap? {
        guard isOn, let bitmap = pictures[key]?.bitmap, bitmap.width == original.width, bitmap.height == original.height else { return nil }
        touch(key)
        return bitmap
    }
    private func touch(_ key: MangaImageKey) { order.removeAll { $0 == key }; order.append(key) }

    /// The pages on screen and the next ones, most wanted first.
    func want(_ requests: [Request]) {
        guard isOn else { return }
        wanted = requests
        // The page being read doesn't wait for one that was scrolled away.
        if let worker, !requests.contains(where: { $0.key == worker.key }) { worker.task.cancel(); self.worker = nil }
        work()
        showProgress()
    }
    private func needsWork(_ request: Request) -> Bool {
        if wordless.contains(request.key) { return false }
        if let wait = missing[request.key], wait.next > Date() { return false }
        return pictures[request.key]?.width != request.width
    }
    /// The canvas asks for pages while SwiftUI updates it, when nothing may be announced.
    private func showProgress() {
        guard !progressScheduled else { return }
        progressScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.progressScheduled = false
            if case .failed = self.status { return }
            let next: Status = self.isOn && self.worker != nil && self.wanted.contains { $0.onScreen && self.needsWork($0) } ? .working : .idle
            if self.status != next { self.status = next }
        }
    }
    private var progressScheduled = false
    private func fail(_ reason: String) { DispatchQueue.main.async { [weak self] in if let self, self.isOn { self.status = .failed(reason) } } }

    private func work() {
        if case .failed = status { return }
        guard isOn, worker == nil, let next = wanted.first(where: needsWork) else { showProgress(); return }
        let id = UUID(), choice = used ?? .init()
        let language = choice.source ?? PageTranslationLanguage.source(declared) ?? foundLanguage
        if language == choice.target {
            let name = PageTranslationLanguage.title(choice.target)
            wanted = []
            fail(L("These pages should already be in \(name). If they aren't, choose their language under Options."))
            return
        }
        let context = context
        worker = (id, next.key, Task(priority: next.onScreen ? .userInitiated : .utility) { [weak self] in
            let result: Result<Outcome, Error>
            do {
                guard let tools = try self?.tools() else { return }
                let data: Data
                do {
                    data = try await MangaImagePipeline.shared.pageData(for: next.key) {
                        try await MangaRuntime.$quietSourceLoad.withValue(true) { try await next.load() }
                    }
                } catch {
                    try Task.checkCancellation()
                    throw NotLoaded()
                }
                result = .success(try await Self.make(data, width: next.width, language: language, target: choice.target, context: context, tools: tools))
            } catch { result = .failure(error) }
            self?.finished(next, id: id, result)
        })
        showProgress()
    }
    private struct NotLoaded: Error {}
    private func finished(_ request: Request, id: UUID, _ result: Result<Outcome, Error>) {
        guard worker?.id == id else { return }
        worker = nil
        switch result {
        case .success(let outcome):
            missing[request.key] = nil
            if foundLanguage == nil { foundLanguage = outcome.language }
            if let notice = outcome.notice { tell(notice) }
            if !outcome.words.isEmpty { context = Array(outcome.words.suffix(6)) }
            if let bitmap = outcome.bitmap {
                pictures[request.key] = Picture(bitmap: bitmap, width: request.width); touch(request.key)
                makeRoom()
                reader?.changed(request.key)
            } else { wordless.insert(request.key) }
        case .failure(is NotLoaded), .failure(is CancellationError):
            let tries = (missing[request.key]?.tries ?? 0) + 1, wait = 10 * pow(2, Double(min(tries, 6) - 1))
            missing[request.key] = (tries, Date().addingTimeInterval(wait))
            Task { [weak self] in try? await Task.sleep(for: .seconds(wait + 0.5)); self?.work() }
        case .failure(let error): status = .failed(error.localizedDescription)
        }
        work()
    }
    /// Once each, so it isn't in the way.
    private func tell(_ text: String) {
        guard isOn, noticed.insert(text).inserted else { return }
        notice = text
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(7))
            if self?.notice == text { self?.notice = nil }
        }
    }
    private func makeRoom() {
        let kept = Set(wanted.map(\.key))
        var total = pictures.values.reduce(0) { $0 + $1.bitmap.cost }
        for key in order where total > Self.memory && !kept.contains(key) { total -= pictures.removeValue(forKey: key)?.bitmap.cost ?? 0 }
        order.removeAll { pictures[$0] == nil }
    }

    // MARK: One page

    struct Outcome: Sendable {
        /// Nil when there is nothing to translate.
        let bitmap: MangaBitmap?
        let language: String?
        let words: [String]
        /// Who stood in for the chosen translator, and why.
        var notice: String?
    }
    /// Speckle that Vision is not sure about. Japanese set in columns is often read right at 0.3.
    private static let confidence = 0.3

    /// Reads, translates and draws one page, off the main thread.
    nonisolated static func make(_ data: Data, width: Int, language: String?, target: String, context: [String], tools: Tools) async throws -> Outcome {
        guard let page = try MangaImagePipeline.wholePage(data, width: width) else { return Outcome(bitmap: nil, language: language, words: []) }
        let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        func lines(_ language: String?) async throws -> [PageTextLine] {
            let key = "words-1-\(digest)-\(page.width)-\(language ?? "any")"
            if let saved = await tools.archive.value([PageTextLine].self, for: key) { return saved }
            let found = try tools.read(page, language)
            try Task.checkCancellation()
            await tools.archive.store(found, for: key)
            return found
        }
        var language = language, found = try await lines(language)
        if language == nil, let told = PageTextLayout.language(of: found) {
            // Read again by someone who knows the language: the first look mixes them up.
            language = told; found = try await lines(told)
        }
        let blocks = PageLettering.blocks(found, on: page, language: language, confidence: confidence)
        guard !blocks.isEmpty else { return Outcome(bitmap: nil, language: language, words: []) }
        try Task.checkCancellation()
        let words = blocks.map(\.block.text)
        let wordsDigest = SHA256.hash(data: Data(words.joined(separator: "\u{1F}").utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
        let turn = try await tools.turns.translate(.init(texts: words, context: context, source: language, target: target), key: { name in
            "answer-1-\(digest)-\(wordsDigest)-\(target)-" + name.map { $0.isLetter || $0.isNumber ? String($0) : "_" }.joined()
        }, archive: tools.archive)
        let answer = turn.texts
        let notice = turn.standIn.map { [turn.reason?.brief ?? "", L("\($0) is translating instead.")].joined(separator: " ") }
        try Task.checkCancellation()
        // What came back unchanged (a name, a sound) stays as it was drawn.
        let items = zip(blocks, answer).compactMap { block, text in
            text.caseInsensitiveCompare(block.block.text) == .orderedSame ? nil : PageLettering.item(block, text: text, lines: found, page: page)
        }
        guard !items.isEmpty, let drawn = PageLettering.render(page, items: items, style: PageLetterStyle()) else {
            return Outcome(bitmap: nil, language: language, words: words, notice: notice)
        }
        try Task.checkCancellation()
        return Outcome(bitmap: try MangaImagePipeline.translatedPage(drawn), language: language, words: words, notice: notice)
    }
}

// Adapted from Yorin (https://github.com/yorinapp/yorin), Apache License 2.0: which lines
// belong together, seen on the page itself. Changed for AniNext. See App/PageTranslationLicenses.txt.
extension PageLettering {
    struct Found {
        let block: PageTextBlock
        /// The toned box a caption sits in, 0…1.
        let caption: CGRect?
    }
    /// The page's balloons and captions worth translating, in reading order. Lines that
    /// stand close but in two balloons are told apart by the balloons' outlines.
    static func blocks(_ lines: [PageTextLine], on page: CGImage, language: String?, confidence: Double) -> [Found] {
        let w = CGFloat(page.width), h = CGFloat(page.height)
        let mode = PageTextLayout.readingOrder(source: language, width: Double(w), height: Double(h))
        let text = PageTextPage(width: Double(w), height: Double(h), lines: lines)
        let near = PageTextLayout.balloons(text, mode: mode, minConfidence: confidence)
        guard !PageTextLayout.translatable(near, source: language).isEmpty else { return [] }
        let regions = lineRegions(lines, page: page, minConfidence: confidence)
        // Toned boxes are found too rarely to keep lines apart by them.
        let closed = regions.filter { !$0.value.caption }
        let split = splitByBalloon(near, lines: lines, page: page, mode: mode, minConfidence: confidence, regions: closed)
        let merged = PageTextLayout.mergeBlocks(split, page: text, regions: closed.mapValues {
            PageTextBox(x: $0.rect.minX / w, y: $0.rect.minY / h, w: $0.rect.width / w, h: $0.rect.height / h)
        }, mode: mode)
        return PageTextLayout.translatable(merged, source: language).map { block in
            let boxes = block.lines.compactMap { regions[$0] }.filter(\.caption).map(\.rect)
            let caption = boxes.first.map { boxes.reduce($0) { $0.union($1) } }
            return Found(block: block, caption: caption.map { CGRect(x: $0.minX / w, y: $0.minY / h, width: $0.width / w, height: $0.height / h) })
        }
    }
    static func item(_ found: Found, text: String, lines: [PageTextLine], page: CGImage) -> Item {
        let block = found.block
        func box(_ line: PageTextLine) -> CGRect { CGRect(x: line.x, y: line.y, width: line.w, height: line.h) }
        let own = block.lines.filter(lines.indices.contains).map { lines[$0] }
        let letters = own.flatMap(\.text.unicodeScalars).filter { CharacterSet.letters.contains($0) }
        let capitals = letters.filter { CharacterSet.uppercaseLetters.contains($0) }.count
        let thickness = lines.map { min($0.w * Double(page.width), $0.h * Double(page.height)) }.sorted()
        return Item(rect: CGRect(x: block.x, y: block.y, width: block.w, height: block.h), text: text, lines: own.map(box),
                    upper: letters.count >= 3 && Double(capitals) / Double(letters.count) > 0.8,
                    usualThickness: thickness.isEmpty ? 0 : CGFloat(thickness[thickness.count / 2]), skipEffects: true, caption: found.caption,
                    others: lines.enumerated().filter { !block.lines.contains($0.offset) }.map { box($0.element) })
    }
}
