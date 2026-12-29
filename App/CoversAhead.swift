import SwiftUI
import AnimeCore

/// What a title's cover is loaded from.
enum ListCover {
    case address(URL?)
    case source(MangaTitleReference)
}

/// How a grid finds the covers further down.
struct CoversToCome<Element> {
    /// For titles of a source.
    var extensions: MangaExtensionStore? = nil
    /// The covers ask for a picture as large as they are wide, not as tall.
    var byWidth = false
    let cover: (Element) -> ListCover?
}

/// Makes the covers a few rows further ready while a list scrolls, so they come
/// in with their picture. One that arrives after its row is drawn a second time,
/// in the middle of the scroll. Held by a list as an object: nothing here redraws it.
@MainActor final class CoversAhead {
    private var last = 0
    private var asked: Range<Int>?
    private var waiting: [@MainActor () async -> Void] = []
    private var working = 0

    /// A title came on screen. The next `count` in the direction of the scroll
    /// get ready, in the size they will be shown in.
    func reached<Items: RandomAccessCollection>(_ id: Items.Element.ID, in items: Items, count: Int, size: CGSize, scale: CGFloat,
                                                _ covers: CoversToCome<Items.Element>) where Items.Element: Identifiable {
        guard let place = place(of: id, in: items) else { return }
        let down = place >= last
        last = place
        let next = down ? min(items.count, place + 1)..<min(items.count, place + 1 + count) : max(0, place - count)..<place
        // The other covers of a row ask for almost the same ones.
        if let asked, abs(asked.lowerBound - next.lowerBound) < 3, abs(asked.upperBound - next.upperBound) < 3 { return }
        asked = next
        let order = down ? Array(next) : next.reversed()
        // Those that were waiting have been passed, or are in here again.
        waiting = order.compactMap { offset in
            covers.cover(items[items.index(items.startIndex, offsetBy: offset)]).flatMap { work(for: $0, size: size, scale: scale, byWidth: covers.byWidth, extensions: covers.extensions) }
        }
        while working < 3, !waiting.isEmpty { start() }
    }
    func stop() { waiting = []; asked = nil }

    private func start() {
        working += 1
        Task(priority: .utility) {
            while !waiting.isEmpty { await waiting.removeFirst()() }
            working -= 1
        }
    }
    private func work(for cover: ListCover, size: CGSize, scale: CGFloat, byWidth: Bool, extensions: MangaExtensionStore?) -> (@MainActor () async -> Void)? {
        let scale = scale.isFinite && scale > 0 ? scale : 2
        switch cover {
        case .address(let url):
            guard let url else { return nil }
            let pixels = ArtworkSizing.pixelLimit(points: Double(byWidth ? size.width : max(size.width, size.height)), scale: Double(scale))
            guard ArtworkPipeline.shared.remembered(url, pixels: pixels) == nil else { return nil }
            return { _ = try? await ArtworkPipeline.shared.image(at: url, pixels: pixels) }
        case .source(let title):
            let pixels = Int(min(4000, max(1, size.width * scale)))
            guard let extensions, let key = MangaCover.key(for: title, extensions: extensions), MangaImagePipeline.covers.remembered(key, width: pixels) == nil else { return nil }
            return { await MangaCover.prepare(title, key: key, width: pixels, extensions: extensions) }
        }
    }
    /// Titles come on screen one after another, so it is next to the last one.
    private func place<Items: RandomAccessCollection>(of id: Items.Element.ID, in items: Items) -> Int? where Items.Element: Identifiable {
        let count = items.count
        guard count > 0 else { return nil }
        let start = min(last, count - 1)
        func matches(_ offset: Int) -> Bool { (0..<count).contains(offset) && items[items.index(items.startIndex, offsetBy: offset)].id == id }
        for distance in 0..<count {
            if matches(start + distance) { return start + distance }
            if matches(start - distance) { return start - distance }
        }
        return nil
    }
}
