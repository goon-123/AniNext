import Foundation

/// Every page in Settings that a search result can open.
public enum SettingsPage: String, CaseIterable, Hashable, Sendable {
    // The rows on Settings' first page.
    case accounts, appearance
    case videoSources, player, readingExtensions, reader
    case homeExplore, library, content
    case sync, storage
    case language, setupGuide, about
    // Pages inside them.
    case aniList, mangaBaka, switchAccount
    case gridDensity, seriesAppearance, tabletLayout, pageDesigns
    case stremio, torrentExtensions, torBox, safari, cloudstream, tv
    case homeSections, explore, navigation
    case importLibrary, exportLibrary, downloads

    public static let categories: [SettingsPage] = allCases.filter { $0.category == nil }

    public var title: String {
        switch self {
        case .accounts: return L("Accounts")
        case .appearance: return L("Look")
        case .videoSources: return L("Video sources")
        case .player: return L("Video player")
        case .readingExtensions: return L("Manga sources")
        case .reader: return L("Reader")
        case .homeExplore: return L("Home and Explore")
        case .library: return L("My Library")
        case .content: return L("Ratings and discussions")
        case .sync: return L("Sync and backup")
        case .storage: return L("Downloads and storage")
        case .language: return L("Language")
        case .setupGuide: return L("Setup guide")
        case .about: return L("About")
        case .aniList: return "AniList"
        case .mangaBaka: return "MangaBaka"
        case .switchAccount: return L("Switch account")
        case .gridDensity: return L("Grid density")
        case .seriesAppearance: return L("Series appearance")
        case .tabletLayout: return L("iPhone & iPad view")
        case .pageDesigns: return L("Page designs")
        case .stremio: return L("Stremio & AIOStreams")
        case .torrentExtensions: return L("Torrent extensions")
        case .torBox: return "TorBox"
        case .safari: return L("Safari → VidHub")
        case .cloudstream: return L("Cloudstream (trial)")
        case .tv: return L("Play on TV")
        case .homeSections: return L("Home sections")
        case .explore: return L("Explore settings")
        case .navigation: return L("Navigation")
        case .importLibrary: return L("Import library")
        case .exportLibrary: return L("Export library")
        case .downloads: return L("How downloads work")
        }
    }
    /// The row on the first page that a page belongs to; nil for such a row itself.
    public var category: SettingsPage? {
        switch self {
        case .accounts, .appearance, .videoSources, .player, .readingExtensions, .reader, .homeExplore, .library, .content, .sync, .storage, .language, .setupGuide, .about: return nil
        case .aniList, .mangaBaka, .switchAccount: return .accounts
        case .gridDensity, .seriesAppearance, .tabletLayout, .pageDesigns: return .appearance
        case .stremio, .torrentExtensions, .torBox, .safari, .cloudstream: return .videoSources
        case .tv: return .player
        case .homeSections, .explore, .navigation: return .homeExplore
        case .importLibrary, .exportLibrary: return .sync
        case .downloads: return .storage
        }
    }
}

/// One row that Settings can point at and highlight.
public enum SettingsAnchor: String, Hashable, Sendable {
    case theme, appIcon, cardTitles
    case readerDisplay, readerAnimation, readerNextChapter, readerTranslation, readerHold, readerAutoScroll, readerAwake
    case libraryStart, saveCategories, airingCatchUp, autoComplete
    case adultAnime, mangaRatings, unrated, discussions
    case homeColumns, homeHeader
    case imageCache, savedVideos
    case updates, discord
    case resetApp
}

/// A setting that search can find: its name, what it does, and other words for it.
public struct SettingsItem: Identifiable, Hashable, Sendable {
    public let title: String
    public let detail: String
    public let keywords: String
    /// The page it opens.
    public let page: SettingsPage
    /// The row to scroll to and highlight there.
    public let anchor: SettingsAnchor?
    /// Shown only on iPad.
    public let tabletOnly: Bool
    public var id: String { page.rawValue + (anchor.map { "." + $0.rawValue } ?? "") + "/" + title }
    /// Where it lives, such as "Home and Explore › Navigation".
    public var path: String {
        var names = [page.category?.title].compactMap { $0 }
        if anchor != nil || page.category == nil { names.append(page.title) }
        return names.joined(separator: " › ")
    }
    init(_ title: String, _ detail: String, _ keywords: String, _ page: SettingsPage, _ anchor: SettingsAnchor? = nil, tabletOnly: Bool = false) {
        self.title = title; self.detail = detail; self.keywords = keywords; self.page = page; self.anchor = anchor; self.tabletOnly = tabletOnly
    }
}

/// Finds settings by name, description and the other words people use for them.
public enum SettingsIndex {
    public static let items: [SettingsItem] = [
        // Look
        .init(L("Series title placement"), L("Titles below covers or on them, in Explore, sources, search and feeds"), both("card cards cover covers grid overlay classic poster name text position below under on top library explore stacks feeds"), .appearance, .cardTitles),
        .init(L("Theme"), L("Light, dark or matching your device"), both("appearance dark mode light mode system night colour color scheme"), .appearance, .theme),
        .init(L("Accent color"), L("The color of buttons and highlights"), both("colour tint theme custom highlight"), .appearance, .theme),
        .init(L("Background & cards"), L("The app's background style"), both("canvas black oled amoled surface theme color colour"), .appearance, .theme),
        .init(L("App icon"), L("The icon on your home screen"), both("logo home screen change alternate picture book books page symbol"), .appearance, .appIcon),
        .init(L("Grid density"), L("Titles per row and cover size"), both("columns grid per row card cover size poster width layout compact density library explore pinch"), .gridDensity),
        .init(L("Navigation"), L("Choose and reorder the tabs in the dock"), both("dock tab tabs bar bottom hide reorder order"), .navigation),
        .init(L("iPhone or iPad view"), L("Use either device's pages on this one"), both("switch phone tablet layout design style mode"), .tabletLayout),
        .init(L("Manga & Novels page"), L("Tiles, or a large picture on top"), both("iphone ipad style design switch explore manga novels page picture formats tiles spotlight"), .pageDesigns),
        .init(L("My Library layout"), L("Shelves or a wall of covers"), both("iphone ipad style design switch phone tablet"), .library),
        .init(L("Airing and Dub in My Library"), L("On the cover, or as words under the title"), both("style design switch green dot dub airing badge marks rating library cover"), .library),
        .init(L("Source page"), L("Source header, clean, new and popular, or the earlier page"), both("style design switch manga source browse toolbar search layout"), .pageDesigns),
        .init(L("Season tiles"), L("Winter, spring, summer and fall on Explore"), both("style design switch seasons anime kinds colors covers explore tiles"), .pageDesigns),
        .init(L("Manga on Home's picture"), L("A sharp cover, a cover beside the text, or full screen"), both("style design switch blurry spotlight cover novel home picture"), .pageDesigns),
        .init(L("iPad navigation"), L("At the top or on the left, and side-by-side pages"), both("tablet sidebar left top split view columns tabs layout"), .tabletLayout, tabletOnly: true),
        .init(L("MangaBaka series page"), L("Tidy, or the earlier page"), both("style design switch manga novel series details more info similar read sources layout"), .seriesAppearance),
        .init(L("Anime series appearance"), L("How anime pages look"), both("details hero poster banner spotlight artwork layout page episodes list slim rows cards numbers"), .seriesAppearance),
        // Reader
        .init(L("Page background"), L("Black, charcoal or paper"), both("reader colour color white dark theme webtoon manga"), .reader, .readerDisplay),
        .init(L("Side padding"), L("Space at the sides of pages"), both("reader margin width gap border webtoon"), .reader, .readerDisplay),
        .init(L("Play animated images"), L("Animated pages and covers"), both("gif webp apng motion reader"), .reader, .readerAnimation),
        .init(L("Load next chapter automatically"), L("Keep reading without stopping"), both("continuous infinite chapters endless reader"), .reader, .readerNextChapter),
        .init(L("Translate pages"), L("Read pages in another language, with Google, Apple, Claude, ChatGPT or Gemini"), both("translation translator language english ai openai anthropic key ocr reader raw japanese korean chinese"), .reader, .readerTranslation),
        .init(L("Hold to scroll"), L("Hold a finger on the page to scroll, slide to change speed"), both("gesture press slide speed fastest maximum limit haptic vibration reader direction"), .reader, .readerHold),
        .init(L("Auto-scroll speed"), L("How fast pages scroll by themselves"), both("automatic hands free reader autoscroll"), .reader, .readerAutoScroll),
        .init(L("Keep screen awake"), L("Stops the screen from locking while reading"), both("sleep dim lock display always on reader"), .reader, .readerAwake),
        // My Library and tracking
        .init(L("Open library on"), L("The list each library starts with"), both("default status start watching reading library first"), .library, .libraryStart),
        .init(L("Ask for categories when saving"), L("Choose categories each time you save a series"), both("category folder collection save bookmark default"), .library, .saveCategories),
        .init(L("Airing catch-up comparison"), L("Compare progress with original or dub episodes"), both("caught up behind dub sub anime tracking progress green yellow"), .accounts, .airingCatchUp),
        .init(L("Complete at the final episode"), L("Moves a finished anime to Completed"), both("automatic completion watched tracking anilist finish"), .accounts, .autoComplete),
        .init(L("Reading progress sync"), L("Send chapters read here to MangaBaka"), both("tracking tracker automatic manga chapter list linked"), .mangaBaka),
        // Home, Explore and ratings
        .init(L("Home sections"), L("Choose and reorder what Home shows"), both("widgets dashboard rows start page customize feeds edit size style shortcuts quick access"), .homeSections),
        .init(L("Home columns"), L("Widgets side by side on wide screens, or one column"), both("single column two columns ipad grid landscape home layout"), .homeSections, .homeColumns, tabletOnly: true),
        .init(L("Color from the picture"), L("Home and Explore take the color of the picture on top"), both("home explore header artwork background gradient colour dynamic banner tint page"), .homeSections, .homeHeader),
        .init(L("Explore settings"), L("Explore's rows and filters"), both("discover browse shelves spotlight featured poster rows layout dub filter season"), .explore),
        .init(L("Adult anime (18+)"), L("Show or hide adult anime"), both("nsfw explicit mature hentai filter content"), .content, .adultAnime),
        .init(L("Manga & novel ratings"), L("Which content ratings are shown"), both("nsfw explicit mature erotica pornographic suggestive safe adult filter content"), .content, .mangaRatings),
        .init(L("Show unrated titles"), L("Titles without a content rating"), both("unknown rating filter content"), .content, .unrated),
        .init(L("Discussions"), L("Where discussions come from"), both("comments reddit forum threads"), .content, .discussions),
        // Watch and read
        .init(L("Manga sources"), L("Install and update places to read"), both("reading extensions manga manhwa webtoon source sources extension keiyoushi tachiyomi mihon"), .readingExtensions),
        .init(L("Stremio & AIOStreams"), L("Streaming add-ons"), both("addon add-on manifest streaming streams"), .stremio),
        .init(L("Torrent extensions"), L("Seanime providers"), both("seanime torrent nyaa provider"), .torrentExtensions),
        .init("TorBox", L("Cloud account and files"), both("debrid cloud api key webdav"), .torBox),
        .init(L("Video player"), L("The player videos open in"), both("vidhub outplayer infuse external playback resume watched threshold"), .player),
        .init(L("Play on TV"), L("Send streams to an Android TV"), both("android google tv cast chromecast television screen living room"), .tv),
        .init(L("Safari → VidHub"), L("Play videos from websites"), both("safari extension browser website video"), .safari),
        .init(L("Cloudstream (trial)"), L("Try how Cloudstream extensions run here"), both("cloud stream cs3 extensions videos anime engine test"), .cloudstream),
        // Your data
        .init(L("Downloads"), L("Offline videos, mobile data and the Downloads tab"), both("offline storage save wifi cellular dock episodes"), .storage, .savedVideos),
        .init(L("How downloads work"), L("File types, background transfers and what stays on this device"), both("offline downloads help mp4 mkv"), .downloads),
        .init(L("Clear image cache"), L("Frees space used by covers and pages you've viewed"), both("storage memory space covers pages cache performance slow"), .storage, .imageCache),
        .init(L("Sync and backup"), L("Backups on this device and sync between devices"), both("icloud github gist export import restore device transfer save copy file daily automatic"), .sync),
        .init(L("Import library"), L("From Mihon, Tachimanga, Aidoku, Paperback, a list or a tracker"), both("tachibk tmb aib pas4 mihon tachimanga tachiyomi aidoku paperback anilist myanimelist mal text json list backup restore migrate"), .importLibrary),
        .init(L("Export library"), L("A file for Mihon, Tachimanga, Aidoku, Paperback or a list"), both("tachibk aib pas4 mihon tachimanga tachiyomi aidoku paperback text json list backup save share move"), .exportLibrary),
        // Accounts, setup and about
        .init(L("Switch account"), L("Your connected libraries"), both("profile login user anilist mangabaka"), .switchAccount),
        .init("AniList", L("Your anime account"), both("login sign in out connect anime tracking tracker account"), .aniList),
        .init("MangaBaka", L("Your manga and novel account"), both("login sign in out connect manga novel tracking tracker account"), .mangaBaka),
        .init(L("Language"), L("The language AniNext is shown in"), both("translation translate locale english spanish español idioma langue sprache language"), .language),
        .init(L("Setup guide"), L("Connect services step by step"), both("onboarding tutorial help start introduction"), .setupGuide),
        .init(L("Updates"), L("Hear of new versions of AniNext and download them"), both("update upgrade version new latest release download ipa github notify notification check"), .about, .updates),
        .init("Discord", L("Talk with other people who use AniNext"), both("community chat server invite join help support feedback contact"), .about, .discord),
        .init(L("Reset app"), L("Erase everything on this device and start over"), both("delete data logout sign out factory clear erase"), .about, .resetApp),
        .init(L("About and data sources"), L("Version, licenses and credits"), both("license credits attribution privacy version build"), .about)
    ]

    /// Other words in the app's language, and the English ones people know too.
    private static func both(_ words: Phrase) -> String {
        let here = L(words)
        return here == words.english ? here : here + " " + words.english
    }

    /// Settings matching every word of `query`, names before descriptions and other words.
    public static func search(_ query: String, tablet: Bool = false) -> [SettingsItem] {
        let words = fold(query).split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
        guard !words.isEmpty else { return [] }
        let phrase = words.joined(separator: " ")
        var found: [(item: SettingsItem, score: Int, order: Int)] = []
        for (order, item) in items.enumerated() where tablet || !item.tabletOnly {
            let title = tokens(item.title), detail = tokens(item.detail), other = tokens(item.keywords + " " + item.path)
            var score = title.joined(separator: " ").hasPrefix(phrase) ? 6 : 0
            var matched = true
            for word in words {
                if title.contains(word) { score += 10 }
                else if title.contains(where: { $0.hasPrefix(word) }) { score += 8 }
                else if other.contains(word) { score += 5 }
                else if other.contains(where: { $0.hasPrefix(word) }) { score += 4 }
                else if detail.contains(where: { $0.hasPrefix(word) }) { score += 3 }
                else { matched = false; break }
            }
            if matched { found.append((item, score, order)) }
        }
        return found.sorted { $0.score != $1.score ? $0.score > $1.score : $0.order < $1.order }.map(\.item)
    }

    private static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
    }
    private static func tokens(_ text: String) -> [String] {
        fold(text).split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
    }
}
