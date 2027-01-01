import SwiftUI
import UIKit
import ImageIO
import AnimeCore

struct MangaBitmap: @unchecked Sendable {
    /// A cover, or frame 0 of an animated picture. A reader page is shown in
    /// parts, and this is only the first.
    let image: CGImage
    /// A reader page's parts from top to bottom, ready for the screen. A cover has none.
    let tiles: [UIImage]
    /// The whole picture's size.
    let width: Int
    let height: Int
    /// Set for GIF, animated WebP, APNG and HEIC sequences; `image` is frame 0.
    var animation: MangaAnimation? = nil
    /// A long page goes on screen in parts this high, one at a time.
    static let tileHeight = 1024
    var ratio: Double { Double(height) / Double(width) }
    /// Has a translation drawn over the page's own words.
    var translated = false
    var cost: Int { width * height * 4 + (animation?.memoryCost ?? 0) }
}

struct MangaImageKey: Hashable, Sendable {
    let source: String
    let version: String
    let page: SourceMangaImage
}

/// Reader images never enter the anime artwork/account caches. Decode work is
/// off-main, with separate bounded byte/bitmap caches and cancellation coalescing.
actor MangaImagePipeline {
    static let shared = MangaImagePipeline()
    static let covers = MangaImagePipeline(coverArtwork: true)
    private let lifetime: TimeInterval
    struct Variant: Hashable, Sendable {
        let key: MangaImageKey
        let width: Int
    }
    private static let widths = [256, 384, 512, 640, 800, 1200, 1600]
    /// Covers only: decoded covers a view reads on its first frame, so a saved
    /// series that scrolls back shows its cover at once. Reader pages are large
    /// and stay in the bounded cache below.
    nonisolated let memory: DecodedImageMemory<Variant, MangaBitmap>?
    private var bytes: BoundedCache<MangaImageKey, Data>
    private var images: BoundedCache<Variant, MangaBitmap>
    private let downloads = RequestCoalescer<MangaImageKey, Data>()
    private let decodes = RequestCoalescer<Variant, MangaBitmap>()
    private var generation: UInt64 = 0
    private var recentlyDisplayed: [Variant] = []
    init(coverArtwork: Bool = false) {
        lifetime = coverArtwork ? 1800 : 300
        bytes = .init(maximumCount: coverArtwork ? 256 : 64, maximumCost: coverArtwork ? 24_000_000 : 96_000_000)
        images = .init(maximumCount: coverArtwork ? 160 : 32, maximumCost: coverArtwork ? 32_000_000 : 96_000_000)
        memory = coverArtwork ? DecodedImageMemory(countLimit: 500, maximumCost: 200_000_000, share: 24) : nil
    }

    private nonisolated func variant(for key: MangaImageKey, width: Int) -> Variant {
        Variant(key: key, width: Self.widths.first { $0 >= width } ?? 1600)
    }
    /// A cover already decoded at this width, without waiting.
    nonisolated func remembered(_ key: MangaImageKey, width: Int) -> MangaBitmap? {
        memory?.value(for: variant(for: key, width: width))
    }
    /// The cover at this width, or else at the nearest width already decoded,
    /// to show while the right size loads.
    nonisolated func rememberedAnySize(_ key: MangaImageKey, width: Int) -> MangaBitmap? {
        guard let memory else { return nil }
        let wanted = variant(for: key, width: width)
        if let exact = memory.value(for: wanted) { return exact }
        let others = Self.widths.filter { $0 != wanted.width }
            .sorted { abs($0 - wanted.width) == abs($1 - wanted.width) ? $0 > $1 : abs($0 - wanted.width) < abs($1 - wanted.width) }
        for other in others { if let value = memory.value(for: Variant(key: key, width: other)) { return value } }
        return nil
    }

    func image(key: MangaImageKey, width: Int, refresh: Bool = false, prefetch: Bool = false,
               loader: @escaping @Sendable () async throws -> Data) async throws -> MangaBitmap {
        let variant = variant(for: key, width: width)
        if refresh {
            generation &+= 1; bytes.remove(key); images.remove { $0.key == key }
            for width in Self.widths { memory?.remove(Variant(key: key, width: width)) }
        } else if let value = memory?.value(for: variant) ?? images.value(for: variant) { return value }
        let started = generation
        let data = try await sourceBytes(for: key, prefetch: prefetch, loader: loader)
        let bitmap = try await decodes.value(for: variant) { try await self.decode(data, variant: variant) }
        try Task.checkCancellation()
        if generation == started {
            if let cached = memory?.value(for: variant) ?? images.value(for: variant) { return cached }
            if let memory { memory.insert(bitmap, for: variant, cost: bitmap.cost) }
            else {
                images.insert(bitmap, for: variant, cost: bitmap.cost, expiresAt: Date().addingTimeInterval(lifetime),
                              retaining: prefetch ? Set(recentlyDisplayed) : [])
            }
        }
        return bitmap
    }

    /// Keep nearby pages decoded and more distant pages ready in the download
    /// cache. Both use the same download as a foreground reader request.
    func prefetchBytes(for key: MangaImageKey, loader: @escaping @Sendable () async throws -> Data) async throws {
        _ = try await sourceBytes(for: key, prefetch: true, loader: loader)
    }

    func didDisplay(_ key: MangaImageKey, width: Int) {
        let variant = variant(for: key, width: width)
        recentlyDisplayed.removeAll { $0.key == key }
        recentlyDisplayed.insert(variant, at: 0)
        if recentlyDisplayed.count > 3 { recentlyDisplayed.removeLast() }
        _ = images.value(for: variant)
        _ = bytes.value(for: key)
    }

    private func sourceBytes(for key: MangaImageKey, prefetch: Bool, loader: @escaping @Sendable () async throws -> Data) async throws -> Data {
        if let cached = bytes.value(for: key) { return cached }
        let started = generation
        let data = try await downloads.value(for: key, operation: loader)
        try Task.checkCancellation()
        guard !data.isEmpty, data.count <= 16_000_000 else { throw ArtworkError.tooLarge }
        if generation == started {
            if let cached = bytes.value(for: key) { return cached }
            bytes.insert(data, for: key, cost: data.count, expiresAt: Date().addingTimeInterval(lifetime),
                         retaining: prefetch ? Set(recentlyDisplayed.map(\.key)) : [])
        }
        return data
    }
    /// Covers decode in parallel on the shared thread pool. Reader pages decode
    /// one at a time on this actor, which bounds the memory a long strip needs.
    private func decode(_ data: Data, variant: Variant) async throws -> MangaBitmap {
        if memory != nil { return try await Self.decodedCover(data, width: variant.width) }
        return try Self.decoded(data, width: variant.width)
    }
    private static func decodedCover(_ data: Data, width: Int) async throws -> MangaBitmap {
        try decoded(data, width: width, cover: true)
    }
    private static func decoded(_ data: Data, width variantWidth: Int, cover: Bool = false) throws -> MangaBitmap {
        let (image, animation) = try opened(data, width: variantWidth, cover: cover)
        if cover { return MangaBitmap(image: image, tiles: [], width: image.width, height: image.height, animation: animation) }
        return try cut(image, animation: animation)
    }
    private static func opened(_ data: Data, width variantWidth: Int, cover: Bool) throws -> (CGImage, MangaAnimation?) {
        try Task.checkCancellation()
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithData(data as CFData, options),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, options) as? [CFString: Any],
              let width = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.doubleValue,
              let height = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.doubleValue,
              width > 0, height > 0, width * height <= 100_000_000 else { throw ArtworkError.invalidData }
        // A tall strip must retain its aspect ratio. Bound bitmap area, rather
        // than shrinking its longest edge to a cover-sized thumbnail.
        let scale = min(1, Double(variantWidth) / width, sqrt(8_000_000 / (width * height)))
        let maxPixelSize = max(1, Int(ceil(max(width, height) * scale)))
        let thumbnail: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize
        ]
        guard var image = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbnail as CFDictionary) else { throw ArtworkError.invalidData }
        // WebP pages especially come in another byte order. Converted while they
        // scroll in, a long one holds up several frames. The parts of a page are
        // converted one by one below.
        if cover || CGImageSourceGetCount(source) > 1 { image = ScreenBitmap.ready(image) }
        // Later frames decode on demand at the same size as frame 0.
        return (image, MangaAnimation(source: source, maxPixelSize: maxPixelSize, first: image))
    }
    /// Prepare long-strip slices while decoding. Scrolling should only
    /// attach the already decoded tiles that are near the viewport.
    private static func cut(_ image: CGImage, animation: MangaAnimation?) throws -> MangaBitmap {
        try Task.checkCancellation()
        var tiles: [UIImage] = []
        for y in stride(from: 0, to: image.height, by: MangaBitmap.tileHeight) {
            try Task.checkCancellation()
            let height = min(MangaBitmap.tileHeight, image.height - y)
            guard let tile = image.cropping(to: CGRect(x: 0, y: CGFloat(y), width: CGFloat(image.width), height: CGFloat(height))) else {
                throw ArtworkError.invalidData
            }
            guard animation == nil else { tiles.append(UIImage(cgImage: tile)); continue }
            // Cut from the whole page, a part would be copied by the main thread
            // in the frame it goes on screen. Its own copy, already in the form
            // the screen takes over, is made here instead.
            let part = UIImage(cgImage: ScreenBitmap.ready(tile))
            tiles.append(part.preparingForDisplay() ?? part)
        }
        return MangaBitmap(image: animation == nil ? tiles.first?.cgImage ?? image : image, tiles: tiles,
                           width: image.width, height: image.height, animation: animation)
    }
    /// A reader page in one piece, exactly as large as the reader shows it, to
    /// translate it. Nil for one that moves. Decoded where it's called, so pages
    /// that are being read don't wait for it.
    static func wholePage(_ data: Data, width: Int) throws -> CGImage? {
        let (image, animation) = try opened(data, width: widths.first { $0 >= width } ?? 1600, cover: false)
        return animation == nil ? image : nil
    }
    /// A page with its translation drawn in, in the reader's form.
    static func translatedPage(_ image: CGImage) throws -> MangaBitmap {
        var page = try cut(image, animation: nil)
        page.translated = true
        return page
    }
    /// A page's download, joined with the reader's own and kept like it.
    func pageData(for key: MangaImageKey, loader: @escaping @Sendable () async throws -> Data) async throws -> Data {
        try await sourceBytes(for: key, prefetch: true, loader: loader)
    }
    /// Downloaded bytes still in memory, so a cover just shown can be kept on the device.
    func cachedBytes(for key: MangaImageKey) -> Data? { bytes.value(for: key) }
    func clearMemory() {
        generation &+= 1; bytes.removeAll(); images.removeAll(); recentlyDisplayed.removeAll(); memory?.removeAll()
    }
}

/// The cover a view shows. SwiftUI doesn't watch it, so a cover that scrolls in
/// with its picture ready, or scrolls away, isn't drawn again.
@MainActor private final class HeldMangaCover {
    var key: MangaImageKey?
    var width = 0
    var bitmap: MangaBitmap?
    /// The last drawing had no picture to show.
    var drewEmpty = false
    func hold(_ bitmap: MangaBitmap, key: MangaImageKey, width: Int) { self.bitmap = bitmap; self.key = key; self.width = width }
}

private struct VerifiesForCoversKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    /// On a source's own page: covers its website stops start the website's check.
    var verifiesForCovers: Bool {
        get { self[VerifiesForCoversKey.self] }
        set { self[VerifiesForCoversKey.self] = newValue }
    }
}

@MainActor
struct MangaCover: View {
    @EnvironmentObject private var extensions: MangaExtensionStore
    let title: MangaTitleReference
    var width: CGFloat = 180
    @Environment(\.displayScale) private var scale
    @Environment(\.keepsArtwork) private var keepsArtwork
    @Environment(\.verifiesForCovers) private var verifies
    @State private var held = HeldMangaCover()
    /// Changes when a cover arrives that wasn't in memory, to draw it.
    @State private var arrivals = 0
    /// A screen outside a window (a touch-and-hold preview) can report no scale.
    private var pixelScale: CGFloat { scale.isFinite && scale > 0 ? scale : 2 }
    private var pixelWidth: Int {
        let pixels = width * pixelScale
        return pixels.isFinite && pixels > 0 ? Int(min(pixels, 4000)) : 0
    }
    /// The loaded cover, or one already decoded in memory, so a cover that
    /// scrolls back into view, or shows at another size, appears on its first frame.
    private func bitmap(for key: MangaImageKey) -> MangaBitmap? {
        if held.key == key, let bitmap = held.bitmap { return bitmap }
        return MangaImagePipeline.covers.rememberedAnySize(key, width: pixelWidth)
    }
    private var image: SourceMangaImage { SourceMangaImage(index: 0, imageURL: title.coverAddress) }
    private var key: MangaImageKey { MangaImageKey(source: title.source.id, version: extensions.coverVersion(title.source), page: image) }
    /// A cover that couldn't load is asked for again once the website is
    /// verified or the source's settings change; one that shows stays.
    private struct Wanted: Hashable { let key: MangaImageKey; let revision: String }
    var body: some View {
        let _ = arrivals
        let key = self.key, bitmap = bitmap(for: key)
        let _ = (held.drewEmpty = bitmap == nil)
        Color.clear.overlay {
            Group {
                if let bitmap, let animation = bitmap.animation {
                    MovingMangaCover(still: bitmap.image, animation: animation, scale: pixelScale)
                } else if let bitmap { Image(decorative: bitmap.image, scale: pixelScale).resizable().scaledToFill() }
                else {
                    LinearGradient(colors: [Color(red: 0.19, green: 0.23, blue: 0.37), .black], startPoint: .topLeading, endPoint: .bottomTrailing)
                        .overlay { Image(systemName: "book.closed").font(.system(size: max(18, width * 0.18))).foregroundStyle(.white.opacity(0.35)) }
                }
            }
        }.clipped().accessibilityHidden(true)
            .task(id: Wanted(key: key, revision: extensions.searchRevision(title.source))) {
                let requested = key, wanted = pixelWidth
                guard held.key != requested || held.width != wanted else { return }
                let request = requested.page, source = title.source, store = extensions, keep = keepsArtwork
                let cover = SourceCoverStore(source: source.id, title: title.manga.url, address: request.imageURL)
                #if DEBUG
                await MangaReaderPreview.finishBetween { await MangaCover.prepare(title, key: requested, width: wanted, extensions: store) }
                #endif
                if let remembered = MangaImagePipeline.covers.remembered(requested, width: wanted) {
                    held.hold(remembered, key: requested, width: wanted)
                    // It got ready after this cover was drawn and before this
                    // ran: without drawing it again it would stay empty.
                    if held.drewEmpty { arrivals += 1 }
                    if keep { await cover.keep(MangaImagePipeline.covers.cachedBytes(for: requested)) }
                    return
                }
                guard !request.imageURL.isEmpty else { return }
                var tries = 0
                while !Task.isCancelled {
                    do {
                        let value = try await MangaImagePipeline.covers.image(key: requested, width: wanted) {
                            try await cover.load(keep: keep, browsing: .browsing) { try await store.coverData(source, image: request) }
                        }
                        guard !Task.isCancelled, requested == key else { return }
                        held.hold(value, key: requested, width: wanted); arrivals += 1
                        if keep { await cover.keep(MangaImagePipeline.covers.cachedBytes(for: requested)) }
                        return
                    } catch {
                        guard !Task.isCancelled else { return }
                        if verifies, MangaExtensionError.needsWebsiteVerification(error) { MangaAutoVerifier.shared.start([source], extensions: store) }
                        // It used to stay empty until it was scrolled away and back.
                        guard let wait = SourceRetry.cover(after: tries, error) else { return }
                        tries += 1
                        try? await Task.sleep(for: .seconds(wait))
                    }
                }
            }
    }
}

/// A cover that moves, unless moving pictures are turned off in Settings.
private struct MovingMangaCover: View {
    let still: CGImage
    let animation: MangaAnimation
    let scale: CGFloat
    @AppStorage(MangaAnimation.enabledKey) private var moves = true
    var body: some View {
        if moves { MangaAnimatedImage(still: still, animation: animation) }
        else { Image(decorative: still, scale: scale).resizable().scaledToFill() }
    }
}

extension MangaCover {
    /// Nil when the title has no cover.
    @MainActor static func key(for title: MangaTitleReference, extensions: MangaExtensionStore) -> MangaImageKey? {
        let address = title.coverAddress
        guard !address.isEmpty else { return nil }
        return MangaImageKey(source: title.source.id, version: extensions.coverVersion(title.source), page: SourceMangaImage(index: 0, imageURL: address))
    }
    /// Decodes a cover before it is shown, when it is on the device or its
    /// website sends it directly. The others wait for their turn.
    @MainActor static func prepare(_ title: MangaTitleReference, key: MangaImageKey, width: Int, extensions: MangaExtensionStore) async {
        let source = title.source, image = key.page
        let cover = SourceCoverStore(source: source.id, title: title.manga.url, address: image.imageURL)
        if !extensions.loadsCoversDirectly(source, address: image.imageURL) {
            guard await cover.isOnDevice(browsing: .browsing) else { return }
        }
        _ = try? await MangaImagePipeline.covers.image(key: key, width: width) {
            try await cover.load(keep: false, browsing: .browsing) { try await extensions.coverData(source, image: image) }
        }
    }
    /// A title's cover at a small size, from memory, the device or its source,
    /// joining a download the page already started.
    @MainActor static func bitmap(for title: MangaTitleReference, extensions: MangaExtensionStore, width: Int = 256) async -> MangaBitmap? {
        let image = SourceMangaImage(index: 0, imageURL: title.coverAddress), source = title.source
        guard !image.imageURL.isEmpty else { return nil }
        let key = MangaImageKey(source: source.id, version: extensions.coverVersion(source), page: image)
        if let known = MangaImagePipeline.covers.rememberedAnySize(key, width: width) { return known }
        let cover = SourceCoverStore(source: source.id, title: title.manga.url, address: image.imageURL)
        return try? await MangaImagePipeline.covers.image(key: key, width: width) {
            try await cover.load(keep: false, browsing: .browsing) { try await extensions.coverData(source, image: image) }
        }
    }
    /// Covers of titles further down their list, fetched before they are
    /// scrolled to. A few at a time, after the ones on screen, and only where
    /// the website sends them directly.
    @MainActor static func loadAhead(_ titles: [MangaTitleReference], extensions: MangaExtensionStore) async {
        var work: [@Sendable () async -> Void] = []
        for title in titles {
            let source = title.source, image = SourceMangaImage(index: 0, imageURL: title.coverAddress)
            guard !image.imageURL.isEmpty, extensions.loadsCoversDirectly(source, address: image.imageURL) else { continue }
            let key = MangaImageKey(source: source.id, version: extensions.coverVersion(source), page: image)
            guard MangaImagePipeline.covers.rememberedAnySize(key, width: 256) == nil else { continue }
            let cover = SourceCoverStore(source: source.id, title: title.manga.url, address: image.imageURL)
            work.append {
                _ = try? await MangaImagePipeline.covers.prefetchBytes(for: key) {
                    try await cover.load(keep: false, browsing: .browsing) { try await extensions.coverData(source, image: image) }
                }
            }
        }
        let jobs = work
        await withTaskGroup(of: Void.self) { group in
            var next = 0
            while next < min(3, jobs.count) { group.addTask(operation: jobs[next]); next += 1 }
            while await group.next() != nil {
                guard !Task.isCancelled, next < jobs.count else { continue }
                group.addTask(operation: jobs[next]); next += 1
            }
        }
    }
}

extension MangaTitleReference {
    /// The cover's full address, resolved against the source's site. Empty when there is none.
    var coverAddress: String {
        let raw = manga.thumbnailURL
        guard !raw.isEmpty else { return "" }
        return URL(string: raw, relativeTo: URL(string: source.homeURL))?.absoluteURL.absoluteString ?? ""
    }
}

/// A saved source title's cover on the device, kept under the title so it
/// survives a change of address. The record names the address the kept bytes
/// came from: a new address loads the new cover, and the kept one still shows
/// while the source cannot be reached.
struct SourceCoverStore: Sendable {
    let source: String
    let title: String
    let address: String
    private var titleKey: String { CoverArchive.key(source: source, title: title) }
    /// Covers kept before titles had their own key.
    private var addressKey: String { CoverArchive.key(source: source, imageURL: address) }

    /// Days a cover seen in a source's lists is shown before it is downloaded again.
    private static let browsingAge: TimeInterval = 7 * 86_400

    /// `browsing` keeps the covers of titles that aren't saved, so a source's
    /// pages open with them the next time.
    func load(keep: Bool, archive: CoverArchive = .shared, browsing: CoverArchive? = nil, download: @Sendable () async throws -> Data) async throws -> Data {
        if await archive.record(for: titleKey)?.origin == address, let saved = await archive.data(for: titleKey) { return saved }
        if let saved = await archive.data(for: addressKey) {
            if keep {
                await archive.store(saved, for: titleKey, record: CoverRecord(origin: address))
                await archive.remove(addressKey)
            }
            return saved
        }
        let seen = await browsing?.data(for: addressKey)
        if let seen, let checked = await browsing?.record(for: addressKey)?.checkedAt, Date().timeIntervalSince(checked) < Self.browsingAge {
            if keep {
                await archive.store(seen, for: titleKey, record: CoverRecord(origin: address, checkedAt: checked))
                await browsing?.remove(addressKey)
            }
            return seen
        }
        do {
            let data = try await download()
            if !keep, ArtworkPipeline.opens(data) { await browsing?.store(data, for: addressKey, record: CoverRecord(origin: address, checkedAt: Date())) }
            if keep { await archive.store(data, for: titleKey, record: CoverRecord(origin: address, checkedAt: Date())) }
            return data
        } catch {
            // Offline, or the source cannot be reached: the cover kept for this title still shows.
            if !(error is CancellationError), let saved = await archive.data(for: titleKey) { return saved }
            if !(error is CancellationError), let seen { return seen }
            throw error
        }
    }
    /// Keep bytes just shown, unless this address is already kept.
    func keep(_ data: Data?, archive: CoverArchive = .shared) async {
        guard let data, await archive.record(for: titleKey)?.origin != address else { return }
        // The kept cover shown in place of an unreachable new address is not that address's cover.
        if await archive.data(for: titleKey) == data { return }
        await archive.store(data, for: titleKey, record: CoverRecord(origin: address, checkedAt: Date()))
    }
    /// True when the current address is kept on the device.
    func isKept(archive: CoverArchive = .shared) async -> Bool {
        await archive.record(for: titleKey)?.origin == address
    }
    /// True when showing this cover needs no website.
    func isOnDevice(archive: CoverArchive = .shared, browsing: CoverArchive) async -> Bool {
        if await isKept(archive: archive) { return true }
        if await archive.contains(addressKey) { return true }
        return await browsing.contains(addressKey)
    }
    /// Where the cover kept for this title came from, or nil when none is kept.
    /// Changes when a new cover replaces it, without reading the picture.
    func keptOrigin(archive: CoverArchive = .shared) async -> String? {
        if let record = await archive.record(for: titleKey) { return record.origin ?? "kept" }
        return await archive.contains(addressKey) ? "address|" + address : nil
    }
    /// The cover kept for this title, from the device only.
    func keptData(archive: CoverArchive = .shared) async -> Data? {
        if let data = await archive.data(for: titleKey) { return data }
        return await archive.data(for: addressKey)
    }
}
