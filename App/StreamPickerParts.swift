import SwiftUI
import AnimeCore

// The pieces of Find streams: what to watch on top, the one to play first, and
// the rest in short rows by quality. The torrent search uses the same rows.

// MARK: Top

/// The two buttons beside the title. They stay in reach while the page scrolls,
/// and the title moves up between them once its own line has scrolled away.
struct StreamPickerBar<Options: View>: ViewModifier {
    let title: String
    let place: HeaderPlace
    let close: () -> Void
    @ViewBuilder let options: () -> Options
    private var heading: some View {
        HeaderPlaceReader(place: place) { passed in
            Text(title).font(.headline).lineLimit(1).opacity(passed ? 1 : 0)
        }.accessibilityHidden(true)
    }
    private var menu: some View {
        Menu(content: options) { StreamBarIcon(symbol: "ellipsis") }
            .accessibilityLabel("Stream options").accessibilityIdentifier("stream-picker-options")
    }
    private var done: some View {
        Button(action: close) { StreamBarIcon(symbol: "xmark") }.accessibilityLabel("Done")
    }
    @ViewBuilder func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content.toolbar {
                ToolbarItem(placement: .principal) { heading }
                ToolbarItem(placement: .topBarTrailing) { menu }
                ToolbarSpacer(.fixed, placement: .topBarTrailing)
                ToolbarItem(placement: .topBarTrailing) { done }
            }
        } else {
            content.toolbar {
                ToolbarItem(placement: .principal) { heading }
                ToolbarItem(placement: .topBarTrailing) { menu }
                ToolbarItem(placement: .topBarTrailing) { done }
            }
        }
    }
}

/// iOS 26 puts its own glass under a bar button; before that it needs a round ground.
private struct StreamBarIcon: View {
    let symbol: String
    var body: some View {
        if #available(iOS 26.0, *) { Image(systemName: symbol) }
        else { SpotlightRound(symbol: symbol, size: 36) }
    }
}

/// The page below the bar, which the title's own line scrolls out of.
enum StreamPageSpace {
    static let name = "stream-page"
    /// Where that line is gone. iOS 26's bar is taller and clear: the line starts
    /// beside it and stays in sight until it's above the bar's own title.
    static var gone: CGFloat { if #available(iOS 26.0, *) { -42 } else { 0 } }
}

/// The cover, the title and how far the list is.
struct StreamPickerHeader: View {
    let anime: Anime
    let detail: String
    /// The same in full words, for VoiceOver.
    let spoken: String
    let detailID: String
    let place: HeaderPlace
    var body: some View {
        HStack(spacing: 13) {
            AnimeCover(anime: anime, width: 50, cornerRadius: 10, identifierPrefix: "playback", badgeStyle: .none).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(anime.displayTitle).font(.title3.weight(.bold)).lineLimit(2).minimumScaleFactor(0.85)
                    .accessibilityAddTraits(.isHeader).accessibilityIdentifier("stream-picker-title")
                Text(detail).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                    .accessibilityLabel(spoken).accessibilityIdentifier(detailID)
                Color.clear.frame(height: 1).onGeometryChange(for: Bool.self) { $0.frame(in: .named(StreamPageSpace.name)).minY < StreamPageSpace.gone } action: { [place] in place.set($0) }
                    .accessibilityHidden(true)
            }.frame(maxWidth: .infinity, alignment: .leading)
            // The bar's two buttons stand here.
        }.padding(.trailing, 104)
    }
}

/// One step back, the episode, one step on. The episode opens the list of all of them.
struct StreamEpisodeBar: View {
    let episode: Int
    let limit: Int
    @Binding var choosing: Bool
    let select: (Int) -> Void
    var body: some View {
        HStack(spacing: 0) {
            step("chevron.left", L("Previous episode"), episode - 1)
            Button { choosing.toggle() } label: {
                HStack(spacing: 7) {
                    Text("Episode \(episode)").font(.headline).lineLimit(1).monospacedDigit()
                    Image(systemName: "chevron.down").font(.caption2.weight(.bold)).foregroundStyle(.secondary)
                        .rotationEffect(.degrees(choosing ? 180 : 0)).accessibilityHidden(true)
                }.frame(maxWidth: .infinity, minHeight: 48).contentShape(Rectangle())
            }.buttonStyle(SheetTap(.plain)).accessibilityLabel("Episode \(episode)").accessibilityHint("Shows all episodes")
                .accessibilityIdentifier("playback-episode")
            step("chevron.right", L("Next episode"), episode + 1)
        }.background(Theme.secondarySurface, in: Capsule())
    }
    private func step(_ symbol: String, _ name: String, _ target: Int) -> some View {
        Button { select(target) } label: {
            Image(systemName: symbol).font(.body.weight(.bold)).frame(width: 52, height: 48).contentShape(Rectangle())
        }.buttonStyle(SheetTap(.plain)).disabled(target < 1 || target > limit).accessibilityLabel(name)
    }
}

/// Every episode as a number, the watched ones quieter. A long show scrolls in
/// place and also takes a typed number.
struct StreamEpisodeGrid: View {
    let episode: Int
    let count: Int
    /// The number of episodes isn't known, so any number may be typed.
    let open: Bool
    let watched: Int
    /// The first one that hasn't aired.
    let unaired: Int?
    let width: CGFloat
    let select: (Int) -> Void
    @State private var text = ""
    @FocusState private var typing: Bool
    private static let height: CGFloat = 46, spacing: CGFloat = 6, shownRows = 4
    private var perRow: Int { max(5, Int(width / 62)) }
    private var rows: Int { (count + perRow - 1) / perRow }
    private var long: Bool { rows > Self.shownRows }
    var body: some View {
        VStack(spacing: 12) {
            if long {
                ScrollViewReader { reader in
                    ScrollView { grid }.frame(height: (Self.height + Self.spacing) * (CGFloat(Self.shownRows) + 0.5))
                        .onAppear { reader.scrollTo(episode, anchor: .center) }
                }
            } else { grid }
            if long || open {
                HStack(spacing: 10) {
                    TextField("Episode number", text: $text).keyboardType(.numberPad).focused($typing).onSubmit(go)
                        .padding(.horizontal, 14).frame(minHeight: 44).background(Theme.secondarySurface, in: Capsule())
                        .accessibilityIdentifier("playback-episode-number")
                    Button("Go", action: go).buttonStyle(SheetTap(.borderless)).font(.body.weight(.semibold)).frame(minWidth: 44, minHeight: 44)
                        .disabled(Int(text) == nil).accessibilityIdentifier("playback-episode-go")
                }
            }
        }.padding(12).background(Theme.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .toolbar {
                ToolbarItemGroup(placement: .keyboard) { if typing { Spacer(); Button("Go to episode", action: go).disabled(Int(text) == nil) } }
            }
    }
    @ViewBuilder private var grid: some View {
        if long {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: Self.spacing), count: perRow), spacing: Self.spacing) {
                ForEach(1...max(1, count), id: \.self) { cell($0) }
            }
        } else {
            VStack(spacing: Self.spacing) {
                ForEach(0..<max(1, rows), id: \.self) { row in
                    HStack(spacing: Self.spacing) {
                        ForEach(0..<perRow, id: \.self) { column in
                            let number = row * perRow + column + 1
                            if number <= max(1, count) { cell(number) } else { Color.clear.frame(maxWidth: .infinity).frame(height: Self.height) }
                        }
                    }
                }
            }
        }
    }
    private func cell(_ number: Int) -> some View {
        let selected = number == episode, quiet = number <= watched || number >= (unaired ?? .max)
        return Button { select(number) } label: {
            Text(verbatim: String(number)).font(.body.weight(.semibold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
                .foregroundStyle(selected ? Theme.onAccent : (quiet ? Color.secondary : Color.primary))
                .frame(maxWidth: .infinity, minHeight: Self.height)
                .background(selected ? Theme.accent : Color.clear, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .contentShape(Rectangle())
        }.buttonStyle(SheetTap(.plain)).id(number)
            .accessibilityLabel(L("Episode \(number)") + (number <= watched ? L(", watched") : (number >= (unaired ?? .max) ? L(", not aired yet") : "")))
            .accessibilityAddTraits(selected ? .isSelected : []).accessibilityIdentifier("playback-episode-\(number)")
    }
    private func go() { guard let number = Int(text) else { return }; typing = false; select(number) }
}

// MARK: The one to play first

struct StreamBestCard<Save: View>: View {
    let pick: StreamPick
    /// Where this episode stopped. Nil when there is nothing to go on with.
    let resume: String?
    let finished: Bool
    @Binding var restart: Bool
    let busy: Bool
    let play: () -> Void
    let information: () -> Void
    @ViewBuilder let save: () -> Save
    private var named: Bool { pick.quality.height > 0 }
    private var action: String { resume.map { restart ? L("Play from the beginning") : L("Resume at \($0)") } ?? L("Play") }
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(named ? pick.quality.label : pick.title).font(named ? .title.weight(.heavy) : .title3.weight(.bold)).lineLimit(2)
                    if named { Text(pick.title).font(.body.weight(.semibold)).lineLimit(2) }
                    Text(pick.detail).font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
                    if finished { Label("Finished on this device", systemImage: "checkmark.circle").font(.subheadline).foregroundStyle(Spotlight.finished).padding(.top, 4) }
                }.frame(maxWidth: .infinity, alignment: .leading)
                Button(action: information) {
                    Image(systemName: "info.circle").font(.title3).foregroundStyle(.secondary).frame(width: 44, height: 44).contentShape(Rectangle())
                }.buttonStyle(SheetTap(.plain)).padding(.top, -8).padding(.trailing, -8)
                    .accessibilityLabel("Source information").accessibilityIdentifier("playback-source-info-\(pick.index)")
            }
            HStack(spacing: 10) {
                Button(action: play) {
                    HStack(spacing: 9) { Image(systemName: "play.fill"); Text(action).lineLimit(1).minimumScaleFactor(0.7) }
                        .font(.headline).foregroundStyle(Theme.onAccent).padding(.horizontal, 16)
                        .frame(maxWidth: .infinity, minHeight: 54).background(Theme.accent, in: Capsule()).contentShape(Capsule())
                }.buttonStyle(SheetTap(.plain)).disabled(busy)
                    .accessibilityLabel("\(action) · \(pick.spoken)").accessibilityIdentifier("playback-source-\(pick.index)")
                save()
            }.padding(.top, 16)
            if let resume {
                StreamRestartButton(resume: resume, restart: $restart).padding(.top, 6).padding(.bottom, -8)
            }
        }.padding(.horizontal, 16).padding(.top, 18).padding(.bottom, 16)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
    }
}

/// Holds for every stream on the page, not only the one on top.
struct StreamRestartButton: View {
    let resume: String
    @Binding var restart: Bool
    var body: some View {
        Button { restart.toggle() } label: {
            Text(restart ? "Resume at \(resume) instead" : "Start from the beginning").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle())
        }.buttonStyle(SheetTap(.plain)).accessibilityIdentifier("playback-restart")
    }
}

/// Keeps one stream on the device. A check mark once it's in Downloads.
struct StreamSaveButton: View {
    @ObservedObject private var downloads = OfflineDownloadStore.shared
    let request: OfflineDownloadRequest
    var size: CGFloat = 54
    var plain = false
    let told: (String?) -> Void
    var body: some View {
        let kept = downloads.holds(request)
        Button { told(request.start()) } label: {
            Image(systemName: kept ? "checkmark" : "arrow.down.to.line").font(.body.weight(.semibold))
                .foregroundStyle(plain ? Color.secondary : Color.primary).frame(width: size, height: size)
                .background(plain ? Color.clear : Theme.secondarySurface, in: Circle()).contentShape(Circle())
        }.buttonStyle(SheetTap(.plain)).disabled(downloads.restoring)
            .accessibilityLabel("Download for offline").accessibilityValue(kept ? "In Downloads" : "").accessibilityIdentifier("download-for-offline")
    }
}

/// Stands where the best one will be, so the page doesn't jump when it's found.
struct StreamLookingCard: View {
    var body: some View {
        VStack(spacing: 14) {
            ProgressView()
            Text("Looking for streams…").font(.subheadline).foregroundStyle(.secondary)
        }.frame(maxWidth: .infinity, minHeight: 176).background(Theme.surface, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
            .accessibilityElement(children: .combine).accessibilityIdentifier("playback-loading")
    }
}

// MARK: The rest

/// How many there are, what to show of them, and a search that takes this line's place.
struct StreamListHeading: View {
    let title: String
    @Binding var audio: String
    /// Streaming, torrents or both. Nil where there is only one of them.
    var kind: Binding<StreamKindFilter>? = nil
    /// Nil without torrents.
    var sort: Binding<String>? = nil
    @Binding var query: String
    @Binding var searching: Bool
    @FocusState private var typing: Bool
    private var chosenAudio: StreamAudioFilter { StreamAudioFilter(rawValue: audio) ?? .all }
    private var chosenSort: TorrentSort { TorrentSort(rawValue: sort?.wrappedValue ?? "") ?? .seeders }
    var body: some View {
        if searching { search } else {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { heading.fixedSize(); Spacer(minLength: 4); controls }
                VStack(alignment: .leading, spacing: 10) { heading; HStack(spacing: 8) { controls } }
            }
        }
    }
    private var heading: some View {
        Text(title).font(.title3.weight(.bold)).lineLimit(1).padding(.leading, 4)
            .accessibilityAddTraits(.isHeader).accessibilityIdentifier("playback-result-count")
    }
    @ViewBuilder private var controls: some View {
        Menu {
            Picker("Audio", selection: $audio) {
                ForEach(StreamAudioFilter.allCases, id: \.self) { Text($0 == .all ? L("Any audio") : $0.label).tag($0.rawValue) }
            }
        } label: { SpotlightChip(title: chosenAudio == .all ? L("Any audio") : chosenAudio.label, opensMenu: true) }
            .accessibilityLabel("Audio").accessibilityValue(chosenAudio == .all ? L("Any audio") : chosenAudio.label).accessibilityIdentifier("playback-audio-filter")
        if kind != nil || sort != nil {
            Menu {
                if let kind {
                    Picker("Type", selection: kind) { ForEach(StreamKindFilter.allCases, id: \.self) { Text($0.label).tag($0) } }
                }
                if let sort {
                    Picker("Sort torrents by", selection: sort) { ForEach(TorrentSort.allCases) { Text($0.label).tag($0.rawValue) } }.pickerStyle(.inline)
                }
            } label: { SpotlightChip(title: kind?.wrappedValue.label ?? L("Sort"), opensMenu: true) }
                .accessibilityLabel(kind == nil ? "Sort torrents" : "Type")
                .accessibilityValue([kind?.wrappedValue.label, sort == nil ? nil : L("Torrents by \(chosenSort.label)")].compactMap { $0 }.joined(separator: ". "))
                .accessibilityIdentifier(kind == nil ? "seanime-torrent-sort" : "playback-source-kind")
        }
        Button { searching = true; typing = true } label: {
            Image(systemName: "magnifyingglass").font(.body.weight(.semibold)).frame(width: 44, height: 44)
                .background(Spotlight.panel, in: Circle()).contentShape(Circle())
        }.buttonStyle(SheetTap(.plain)).accessibilityLabel("Filter releases").accessibilityIdentifier("playback-source-search-open")
    }
    private var search: some View {
        HStack(spacing: 9) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
            TextField("Name, group or size", text: $query).autocorrectionDisabled().textInputAutocapitalization(.never)
                .focused($typing).submitLabel(.done).onSubmit { typing = false }.accessibilityIdentifier("playback-source-search")
                .onAppear { typing = true }
            Button { query = ""; searching = false } label: {
                Image(systemName: "xmark").font(.subheadline.weight(.bold)).foregroundStyle(.secondary).frame(width: 40, height: 44).contentShape(Rectangle())
            }.buttonStyle(SheetTap(.plain)).accessibilityLabel("Close the filter").accessibilityIdentifier("playback-source-search-close")
        }.padding(.leading, 14).padding(.trailing, 4).background(Theme.secondarySurface, in: Capsule())
    }
}

/// The rows, by quality, built in steps while the page scrolls.
struct StreamGroups<Row: View>: View {
    let groups: [StreamPickList.Group]
    @ViewBuilder let row: (_ pick: StreamPick, _ first: Bool, _ last: Bool) -> Row
    /// The rows that are built. More follow before the end of them comes on screen.
    /// (Not a lazy stack: one open row among short ones kept it measuring forever.)
    @State private var built = 40
    var body: some View {
        let count = groups.reduce(0) { $0 + $1.picks.count }
        VStack(alignment: .leading, spacing: 0) {
            ForEach(StreamPickList.first(built, of: groups)) { group in
                Text(group.quality.label).font(.subheadline.weight(.bold)).foregroundStyle(.secondary)
                    .padding(.horizontal, 4).padding(.top, 16).padding(.bottom, 7).accessibilityAddTraits(.isHeader)
                let first = group.picks.first?.id, last = group.picks.last?.id
                ForEach(group.picks) { pick in row(pick, pick.id == first, pick.id == last) }
            }
            if count > built {
                Color.clear.frame(height: 1).accessibilityHidden(true)
                    .onGeometryChange(for: Bool.self) { $0.frame(in: .scrollView).minY < ($0.bounds(of: .scrollView)?.height ?? 900) + 1200 } action: { near in
                        if near { built += 40 }
                    }.id(built)
            }
        }.onChange(of: groups.isEmpty) { _, empty in if empty { built = 40 } }
    }
}

/// One stream or release: what it sounds like, one line about it, and three dots.
struct StreamRow<Items: View, Details: View>: View {
    let pick: StreamPick
    let first: Bool
    let last: Bool
    /// A release shows its files under itself.
    var open = false
    let busy: Bool
    let label: String
    let identifier: String
    let moreIdentifier: String
    let action: () -> Void
    @ViewBuilder let items: () -> Items
    @ViewBuilder let details: () -> Details
    private var ground: UnevenRoundedRectangle {
        let top: CGFloat = first ? 20 : 0, bottom: CGFloat = last ? 20 : 0
        return UnevenRoundedRectangle(topLeadingRadius: top, bottomLeadingRadius: bottom, bottomTrailingRadius: bottom, topTrailingRadius: top, style: .continuous)
    }
    private var symbol: String {
        if pick.problem != nil { return "play.slash" }
        return pick.kind == .direct ? "play.fill" : "cloud"
    }
    private var listed: Bool { pick.audio.english || pick.audio.japanese || pick.audio.multiAudio }
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 0) {
                Button(action: action) {
                    HStack(spacing: 14) {
                        Image(systemName: symbol).font(.body.weight(.semibold)).frame(width: 26)
                            .foregroundStyle(pick.kind == .direct && pick.problem == nil ? Theme.accent : Color.secondary)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(pick.title).font(.callout.weight(.semibold)).foregroundStyle(.primary).lineLimit(listed ? 1 : 2)
                            Text(pick.detail).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }.padding(.vertical, 8).padding(.leading, 16).frame(minHeight: 62).contentShape(Rectangle())
                }.buttonStyle(SheetTap(.plain)).disabled(pick.problem != nil || busy)
                    .accessibilityLabel(label).accessibilityIdentifier(identifier)
                Menu(content: items) {
                    Image(systemName: "ellipsis").font(.body.weight(.semibold)).foregroundStyle(Color.secondary)
                        .frame(width: 48, height: 62).contentShape(Rectangle())
                }.accessibilityLabel("More for this one").accessibilityIdentifier(moreIdentifier)
            }.contextMenu(menuItems: items)
            if open { details().padding(.leading, 56).padding(.trailing, 14).padding(.bottom, 16) }
            if !last { Rectangle().fill(Spotlight.line).frame(height: 0.5) }
        }.background(Theme.surface, in: ground)
    }
}

/// A torrent release. It opens under itself with what TorBox has of it.
struct StreamReleaseRow: View {
    let pick: StreamPick
    let choice: SeanimeSearchModel.Choice
    let first: Bool
    let last: Bool
    @ObservedObject var search: SeanimeSearchModel
    var anime: Anime? = nil
    let episode: Int
    var restart = false
    var played: () -> Void = {}
    let information: () -> Void
    var body: some View {
        let open = search.selected == choice.id
        StreamRow(pick: pick, first: first, last: last, open: open, busy: false,
                  label: pick.spoken + " · " + (open ? L("Hide files") : L("Show TorBox files")), identifier: "seanime-torrent-result", moreIdentifier: "seanime-release-more",
                  action: { search.selected = open ? nil : choice.id }) {
            Button("Information", systemImage: "info.circle", action: information).accessibilityIdentifier("seanime-release-info")
        } details: {
            VStack(alignment: .leading, spacing: 12) {
                Text(choice.torrent.name).font(.footnote).foregroundStyle(.secondary).textSelection(.enabled)
                TorBoxPlaybackControls(providerID: choice.provider.id, torrent: choice.torrent, anime: anime, episode: episode, restart: restart, played: played)
                    .id("\(choice.id)-\(episode)")
            }
        }
    }
}

struct ReleaseInformationView: View {
    let choice: SeanimeSearchModel.Choice
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        AppNavigationStack {
            Form {
                Section(choice.provider.manifest.name) {
                    PlaybackAudioBadge(audio: choice.audio)
                    Text(choice.torrent.name).textSelection(.enabled)
                    Text((choice.torrent.formattedSize ?? L("Size unlisted")) + " · " + choice.torrent.seederSummary).font(.caption).foregroundStyle(.secondary)
                }
                Section { Text("Release titles and audio hints are supplied by this provider. Verify the episode and file before playing.").font(.caption).foregroundStyle(.secondary) }
            }.navigationTitle("Release information").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}

// MARK: Where it searched

/// One add-on or torrent extension, and what came back from it.
struct StreamPlace: Identifiable {
    enum State: Equatable { case waiting, searching, found(Int), failed(String), stopped(String) }
    let id: UUID
    let name: String
    let state: State
    /// Said beside an answer that came back with something missing.
    var note: String? = nil
    /// A torrent extension, which has settings of its own.
    var provider: SeanimeInstallation? = nil
    var failed: Bool { if case .failed = state { return true }; return false }
    /// Nothing came back, and it says why.
    var explains: Bool { failed || (note != nil && state == .found(0)) }
    var finished: Bool { switch state { case .waiting, .searching: return false; default: return true } }
    var label: String {
        switch state {
        case .waiting: return L("Waiting")
        case .searching: return L("Searching…")
        case .found(let count): return provider == nil ? L(count, "1 stream", "\(count) streams") : L(count, "1 release", "\(count) releases")
        case .failed(let message), .stopped(let message): return message
        }
    }
}

/// A single line that says how far the search is. It opens to every place, with
/// what went wrong, the torrent providers and the search itself.
struct StreamSearchStatus: View {
    let places: [StreamPlace]
    @ObservedObject var torrents: SeanimeSearchModel
    let availability: SeanimeProviderAvailability
    var notes: [String] = []
    @Binding var open: Bool
    /// Asks the streaming add-ons again. Nil where there are none.
    var retry: (() -> Void)? = nil
    var editSearch: (() -> Void)? = nil
    private var failed: Int { places.filter(\.failed).count }
    private var finished: Int { places.filter(\.finished).count }
    private var searching: Bool { finished < places.count }
    private var title: String {
        if searching { return L(places.count, "Searched \(finished) of 1 place…", "Searched \(finished) of \(places.count) places…") }
        if failed > 0 { return places.count == 1 ? L("\(places[0].name) didn't answer") : L("\(failed) of \(places.count) places didn't answer") }
        return L(places.count, "Searched 1 place", "Searched \(places.count) places")
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Button { open.toggle() } label: {
                    HStack(spacing: 9) {
                        if searching { ProgressView().controlSize(.small) }
                        else if failed > 0 { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange) }
                        Text(title).lineLimit(1)
                        Image(systemName: "chevron.down").font(.caption2.weight(.bold)).rotationEffect(.degrees(open ? 180 : 0)).accessibilityHidden(true)
                    }.font(.subheadline.weight(.medium)).foregroundStyle(.secondary).frame(minHeight: 44).contentShape(Rectangle())
                }.buttonStyle(SheetTap(.plain)).accessibilityLabel(title).accessibilityValue(open ? "Open" : "Closed").accessibilityIdentifier("stream-search-status")
                Spacer(minLength: 4)
                if torrents.loading {
                    Button("Cancel") { torrents.stop() }.buttonStyle(SheetTap(.borderless)).font(.subheadline).frame(minHeight: 44)
                        .accessibilityLabel("Cancel search")
                }
            }.padding(.horizontal, 4)
            if open { details }
        }
    }
    private var details: some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(places) { place in
                HStack(alignment: .top, spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(place.name).font(.subheadline.weight(.semibold))
                        Text(place.label).font(.footnote).foregroundStyle(place.failed ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary))
                            .accessibilityIdentifier(place.failed ? (place.provider == nil ? "playback-source-error" : "seanime-search-error") : "stream-place-status")
                        if let note = place.note {
                            Text(note).font(.footnote).foregroundStyle(.secondary).accessibilityIdentifier(place.provider == nil ? "stream-place-note" : "seanime-search-error")
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                    if place.state == .searching { ProgressView().controlSize(.small) }
                    if let provider = place.provider, place.failed || provider.needsConfiguration {
                        NavigationLink { SeanimeConfigurationView(installation: provider) } label: {
                            Image(systemName: "slider.horizontal.3").frame(width: 44, height: 44)
                        }.accessibilityLabel("Configure \(provider.manifest.name)")
                    }
                }
            }
            ForEach(notes, id: \.self) { Text($0).font(.footnote).foregroundStyle(.secondary) }
            if !availability.restricted.isEmpty {
                Text("\(availability.restricted.count) provider(s) hidden by the adult-content setting").font(.footnote).foregroundStyle(.secondary)
                NavigationLink("Review provider settings") { SeanimeSettingsView() }.font(.subheadline)
            }
            if torrents.providers.count > 1 {
                HStack {
                    Text("Torrents from").font(.subheadline)
                    Spacer()
                    Picker("Providers", selection: Binding(get: { torrents.providerID }, set: { torrents.selectProvider($0) })) {
                        Text("All enabled providers").tag(Optional<UUID>.none)
                        ForEach(torrents.providers) { Text($0.manifest.name).tag(Optional($0.id)) }
                    }.labelsHidden().accessibilityIdentifier("seanime-provider-picker")
                }
            }
            if let retry, places.contains(where: { $0.failed && $0.provider == nil }) {
                Button("Try again", action: retry).buttonStyle(SheetTap(.borderless)).font(.subheadline.weight(.semibold))
            }
            if places.contains(where: { $0.failed && $0.provider != nil }) {
                Button("Retry torrent search") { torrents.search() }.buttonStyle(SheetTap(.borderless)).font(.subheadline.weight(.semibold))
            }
            if let editSearch, !torrents.providers.isEmpty {
                Button("Edit torrent search", action: editSearch).buttonStyle(SheetTap(.borderless)).font(.subheadline.weight(.semibold))
                    .accessibilityIdentifier("seanime-edit-search")
            }
        }.padding(16).frame(maxWidth: .infinity, alignment: .leading).background(Theme.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }
}

extension StreamPlace {
    @MainActor static func addons(_ addons: [AddonInstallation], snapshot: AddonStreamSnapshot?, loading: Bool, episode: Int) -> [StreamPlace] {
        addons.map { addon in
            var state = State.waiting, note: String?
            switch snapshot?.answer(of: addon.id) {
            case .success(let count)?: state = .found(count)
            case .failure(let error)?:
                state = .failed(error.localizedDescription)
                if snapshot?.issues.first(where: { $0.id == addon.id })?.usingSavedSources == true {
                    note = L("Showing what it sent before for episode \(episode).")
                }
            case nil: state = loading ? .searching : .stopped(L("Not searched"))
            }
            return StreamPlace(id: addon.id, name: addon.addon.manifest.name, state: state, note: note)
        }
    }
    @MainActor static func torrents(_ search: SeanimeSearchModel) -> [StreamPlace] {
        search.providers.filter { search.providerID == nil || search.providerID == $0.id }.map { provider in
            let state: State
            switch search.states[provider.id] {
            case .queued?: state = .waiting
            case .searching?: state = .searching
            case .complete(let count)?: state = .found(count)
            case .failed(let message)?: state = .failed(message)
            case .paused?: state = .stopped(L("Paused · resumes on return"))
            case .cancelled?: state = .stopped(L("Cancelled"))
            case nil: state = .stopped(provider.needsConfiguration ? L("Setup needed") : L("Ready to search"))
            }
            return StreamPlace(id: provider.id, name: provider.manifest.name, state: state, note: search.warnings[provider.id], provider: provider)
        }
    }
}

/// The words the torrent extensions search for.
struct StreamTorrentSearchField: View {
    @ObservedObject var search: SeanimeSearchModel
    var done: () -> Void = {}
    @FocusState private var typing: Bool
    var body: some View {
        HStack(spacing: 9) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
            TextField("Anime or release title", text: $search.query).focused($typing).submitLabel(.search).onSubmit(run)
                .textInputAutocapitalization(.never).autocorrectionDisabled().accessibilityIdentifier("seanime-query")
            Button(action: run) { Image(systemName: "arrow.right.circle.fill").font(.title2).frame(width: 40, height: 44).contentShape(Rectangle()) }
                .buttonStyle(SheetTap(.borderless))
                .disabled(search.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || search.loading)
                .accessibilityLabel("Search torrent releases").accessibilityIdentifier("seanime-run-search")
        }.padding(.leading, 14).padding(.trailing, 4).background(Theme.secondarySurface, in: Capsule())
    }
    private func run() { typing = false; search.search(); done() }
}

/// No torrent extension to ask, and what to do about it.
struct StreamTorrentSetup: View {
    @EnvironmentObject private var seanime: SeanimeStore
    @ObservedObject var search: SeanimeSearchModel
    let availability: SeanimeProviderAvailability
    let reload: () -> Void
    var body: some View {
        StreamPickerCard {
            if !search.configured || !availability.searchable.isEmpty {
                ProgressView("Preparing torrent providers…")
                Button("Reload providers", action: reload).buttonStyle(SheetTap(.borderless))
            } else if !availability.restricted.isEmpty {
                Label("Enabled providers are hidden", systemImage: "eye.slash").font(.subheadline.weight(.semibold))
                Text("\(availability.restricted.count) enabled provider(s) are marked Adult. Review that provider's content setting in Configure, or enable Show adult anime in Settings.")
                    .font(.caption).foregroundStyle(.secondary)
                ForEach(availability.restricted) { provider in
                    NavigationLink(L("Configure \(provider.manifest.name)")) { SeanimeConfigurationView(installation: provider) }
                }
            } else {
                Label(availability.installed.isEmpty ? "No torrent providers installed" : "All torrent providers are disabled", systemImage: "cloud").font(.subheadline.weight(.semibold))
            }
            if let message = seanime.error { Text(message).font(.caption).foregroundStyle(.orange) }
            NavigationLink("Manage Seanime extensions") { SeanimeSettingsView() }
        }
    }
}

// MARK: Working it out

/// The picks on the page, worked out again only when what they come from
/// changes: reading a release's name for its quality and audio takes a while,
/// and the page is drawn far more often than anything arrives.
@MainActor final class StreamPickBook {
    struct Key: Equatable {
        let direct: Int
        let onTV: Bool
        let torrents: Int
        let filters: StreamPickList.Filters
        let remembered: RememberedStream?
        let offersBest: Bool
    }
    private struct Sent: Equatable { let revision: Int; let onTV: Bool }
    private let direct = LastAnswer<Sent, [StreamPick]>()
    private let torrents = LastAnswer<Int, [StreamPick]>()
    private let list = LastAnswer<Key, StreamPickList>()
    /// The one on top, which stays there while more arrive.
    var best: String?
    func direct(_ revision: Int, _ sources: [AddonStreamSource], onTV: Bool) -> [StreamPick] {
        direct.value(for: Sent(revision: revision, onTV: onTV)) { sources.enumerated().map { StreamPick(source: $0.element, index: $0.offset, onTV: onTV) } }
    }
    func torrents(_ search: SeanimeSearchModel) -> [StreamPick] {
        torrents.value(for: search.revision) {
            search.results.enumerated().map { StreamPick(torrent: $0.element.torrent, provider: $0.element.provider.manifest.name, id: $0.element.id, index: $0.offset) }
        }
    }
    func list(_ key: Key, _ picks: [StreamPick]) -> StreamPickList {
        list.value(for: key) {
            let list = StreamPickList(picks, filters: key.filters, remembered: key.remembered, keeping: best, offersBest: key.offersBest)
            // What a filter leaves on top isn't the best of the whole page.
            if key.filters.search.isEmpty, key.filters.audio == .all, let id = list.best?.id { best = id }
            return list
        }
    }
}
