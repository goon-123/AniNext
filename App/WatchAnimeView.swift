import SwiftUI
import AnimeCore

/// Find streams: the episode, the stream to play first, and the rest by quality.
struct WatchAnimeView: View {
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var playback: PlaybackStore
    @EnvironmentObject private var seanime: SeanimeStore
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var torrents = SeanimeSearchModel()
    @Environment(\.dismiss) private var dismiss
    let anime: Anime
    var requestedEpisode: Int? = nil
    @State private var episode = 1
    @State private var choosingEpisode = false
    @State private var sourceResults: AddonStreamSnapshot?
    /// Counts up with every change of the results.
    @State private var revision = 0
    @State private var loading = false
    @State private var searched = false
    @State private var error: String?
    @State private var trackingError: String?
    @State private var filter = ""
    @State private var filtering = false
    @State private var kind = StreamKindFilter.all
    @State private var playableOnly = true
    @AppStorage("playback.audioFilter") private var audioFilterValue = StreamAudioFilter.all.rawValue
    @AppStorage("playback.torrentSort") private var sortValue = TorrentSort.seeders.rawValue
    @State private var options = false
    @State private var help = false
    @State private var restart = false
    @State private var searchTask: Task<Void, Never>?
    @State private var lookupID = UUID()
    @State private var initialized = false
    @State private var episodeChangedByUser = false
    @State private var sourceInformation: AddonStreamSource?
    @State private var releaseInformation: SeanimeSearchModel.Choice?
    @State private var torBoxFiles = false
    @State private var editingTorrentSearch = false
    /// Nil until someone opens or closes it: it opens by itself when nothing was found.
    @State private var statusOpen: Bool?
    @State private var downloadNotice: String?
    /// What was played last, as it was when this episode opened.
    @State private var remembered: RememberedStream?
    @State private var book = StreamPickBook()
    @State private var place = HeaderPlace()
    private var isMovie: Bool { anime.format == "MOVIE" }
    private var limit: Int { isMovie ? 1 : min(100_000, max(1, anime.episodes.flatMap { $0 > 0 ? $0 : nil } ?? 100_000)) }
    private var initializationKey: String {
        "\(anime.id)-\(store.isSignedIn)-\(store.loadingLibrary)-\(store.entry(for: anime.id)?.progressValue ?? -1)-\(store.libraryError ?? "")"
    }
    private var availability: SeanimeProviderAvailability { SeanimeProviderAvailability(seanime.installations, allowAdult: store.includeAdult) }
    /// Empty while no torrents are wanted.
    private var torrentKey: String {
        initialized && kind != .streaming ? "\(seanime.revision)-\(store.includeAdult)-\(anime.id)-\(episode)" : ""
    }
    private var sources: [AddonStreamSource] { sourceResults?.sources ?? [] }
    private var hasTorrents: Bool { !torrents.providers.isEmpty }
    private var filters: StreamPickList.Filters {
        StreamPickList.Filters(kind: kind, audio: StreamAudioFilter(rawValue: audioFilterValue) ?? .all, sort: TorrentSort(rawValue: sortValue) ?? .seeders,
                               search: filter, playableOnly: playableOnly)
    }
    var body: some View {
        AppNavigationStack {
            GeometryReader { geometry in
                ScrollView {
                    page(width: min(780, geometry.size.width) - 32)
                        .frame(maxWidth: 780).padding(.horizontal, 16).padding(.bottom, 32).frame(maxWidth: .infinity)
                        // The title stands beside the bar's buttons, not under them.
                        .padding(.top, 14 - geometry.safeAreaInsets.top)
                }.accessibilityIdentifier("stream-picker-scroll").scrollDismissesKeyboard(.interactively)
            }.coordinateSpace(.named(StreamPageSpace.name)).background(Theme.background)
                .navigationTitle("Find streams").navigationBarTitleDisplayMode(.inline)
                .modifier(StreamPickerBar(title: anime.displayTitle, place: place, close: { dismiss() }) { barOptions })
                .task(id: initializationKey) { initializeEpisode() }
                .sheet(item: $sourceInformation) { source in SourceInformationView(stream: source.stream, addonName: source.addonName) }
                .sheet(item: $releaseInformation) { ReleaseInformationView(choice: $0) }
                .sheet(isPresented: $torBoxFiles) { TorBoxFilesView(anime: anime, episode: episode, restart: restart) }
                .sheet(isPresented: $options) { AppNavigationStack { StreamPickerOptionsView(playableOnly: $playableOnly) } }
                .sheet(isPresented: $help) { AppNavigationStack { StreamPickerHelpView().toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { help = false } } } } }
                .alert("Downloads", isPresented: Binding(get: { downloadNotice != nil }, set: { if !$0 { downloadNotice = nil } })) {
                    Button("OK", role: .cancel) { downloadNotice = nil }
                } message: { Text(downloadNotice ?? "") }
                .onChange(of: torrentKey, initial: true) { _, key in if !key.isEmpty { synchronizeTorrents() } }
                .onChange(of: playback.enabled) { _, _ in resetSources(); loadSources() }
                .onChange(of: playback.addonRevision) { _, _ in resetSources(); loadSources() }
                .onDisappear {
                    searchTask?.cancel(); torrents.stop()
                    if loading { lookupID = UUID(); loading = false }
                }
                .onChange(of: scenePhase) { _, phase in
                    if phase == .background { torrents.pause() }
                    else if phase == .active {
                        torrents.resumeIfNeeded()
                        // Back from the player: what just played stands on top, to go on with.
                        recall()
                    }
                }
        }.disabled(playback.openingPlayer)
    }
    @ViewBuilder private var barOptions: some View {
        Button("Look again", systemImage: "arrow.clockwise") { loadSources(); torrents.search() }
            .disabled(!initialized || loading || playback.openingPlayer).accessibilityIdentifier("reload-playback-sources")
        Button("Browse TorBox files", systemImage: "folder") { torBoxFiles = true }.disabled(!initialized).accessibilityIdentifier("watch-torbox-files")
        Button("Sources and options", systemImage: "slider.horizontal.3") { options = true }
        if hasTorrents { Button("Edit torrent search", systemImage: "pencil") { editingTorrentSearch = true } }
        Button("Playback help", systemImage: "questionmark.circle") { help = true }
    }

    // MARK: Page

    private func page(width: CGFloat) -> some View {
        let onTV = playback.tv.target != nil
        let direct = playback.ready ? book.direct(revision, sources, onTV: onTV) : [], releases = book.torrents(torrents)
        let picks = direct + releases
        let list = book.list(.init(direct: playback.ready ? revision : -1, onTV: onTV, torrents: torrents.revision, filters: filters, remembered: remembered, offersBest: true), picks)
        let addons: [StreamPlace] = playback.ready ? StreamPlace.addons(playback.activeAddons, snapshot: sourceResults, loading: loading, episode: episode) : []
        let extensions: [StreamPlace] = kind == .streaming ? [] : StreamPlace.torrents(torrents)
        let places = addons + extensions
        let searching = !initialized || loading || torrents.loading
        let failed = !searching && (places.contains(where: \.failed) || error != nil)
        return VStack(alignment: .leading, spacing: 0) {
            top(width: width)
            best(list, picks: picks, searching: searching).padding(.top, 16)
            if failed { status(places, picks: picks).padding(.top, 10) }
            if editingTorrentSearch { StreamTorrentSearchField(search: torrents) { editingTorrentSearch = false }.padding(.top, 14) }
            if !picks.isEmpty {
                StreamListHeading(title: heading(list, searching: searching), audio: $audioFilterValue, kind: hasTorrents && playback.ready ? $kind : nil,
                                  sort: hasTorrents ? $sortValue : nil, query: $filter, searching: $filtering).padding(.top, failed ? 10 : 24)
            }
            if !searching && list.isEmpty && (searched || torrents.searched) { empty(nothing: picks.isEmpty).padding(.top, 14) }
            StreamGroups(groups: list.groups) { pick, first, last in row(pick, first: first, last: last) }
            if !failed && !places.isEmpty { status(places, picks: picks).padding(.top, 12) }
        }
    }
    @ViewBuilder private func top(width: CGFloat) -> some View {
        let entry = store.entry(for: anime.id)
        StreamPickerHeader(anime: anime, detail: detail(entry), spoken: spoken(entry),
                           detailID: entry == nil ? "playback-player-name" : "playback-anilist-progress", place: place)
        HStack(spacing: 10) {
            if isMovie {
                if initialized { discuss { Label("Discuss this movie", systemImage: "text.bubble").font(.subheadline.weight(.semibold)).padding(.horizontal, 18).frame(minHeight: 48) } }
            } else if initialized {
                StreamEpisodeBar(episode: episode, limit: limit, choosing: $choosingEpisode, select: selectEpisode)
                discuss { Image(systemName: "text.bubble").font(.body.weight(.semibold)).frame(width: 48, height: 48) }
            } else {
                ProgressView("Loading AniList progress…").font(.caption).frame(maxWidth: .infinity, minHeight: 48)
            }
        }.padding(.top, 16)
        if choosingEpisode && initialized && !isMovie {
            StreamEpisodeGrid(episode: episode, count: episodeCount, open: (anime.episodes ?? 0) <= 0, watched: entry?.progressValue ?? 0,
                              unaired: anime.nextAiringEpisode?.episode, width: width, select: selectEpisode).padding(.top, 10)
        }
        if playback.tv.tv != nil { PlaybackDestinationPicker().padding(.top, 10) }
        if let message = playback.playerMessage {
            StreamPickerCard {
                Text(message).font(.subheadline).accessibilityIdentifier("playback-player-message")
                if playback.saved(animeID: anime.id, episode: episode)?.finished == true && store.isSignedIn && (entry?.progressValue ?? 0) < episode {
                    Button("Mark episode watched on AniList") { markWatched() }.buttonStyle(SheetTap(.borderless))
                        .disabled(store.loadingLibrary || store.savingMedia.contains(anime.id))
                }
                if let trackingError { Text(trackingError).font(.caption).foregroundStyle(.orange).accessibilityIdentifier("playback-tracking-error") }
            }.padding(.top, 12)
        }
        if let notice = store.libraryError {
            Text("Progress could not refresh. Choose the episode manually if needed. \(notice)").font(.caption).foregroundStyle(.orange).padding(.horizontal, 4).padding(.top, 10)
        }
    }
    private func discuss<Look: View>(@ViewBuilder _ look: () -> Look) -> some View {
        PageLink { SeriesDiscussionsView(anime: anime, requestedEpisode: episode) } label: {
            look().background(Theme.secondarySurface, in: Capsule()).contentShape(Capsule())
        }.buttonStyle(.plain).accessibilityLabel(isMovie ? "Discuss this movie" : "Discuss episode \(episode)").accessibilityIdentifier("watch-discuss-episode")
    }
    /// The one to play first, or what stands in its place.
    @ViewBuilder private func best(_ list: StreamPickList, picks: [StreamPick], searching: Bool) -> some View {
        let saved = playback.saved(animeID: anime.id, episode: episode)
        let resume = saved.flatMap { $0.finished || $0.position <= 0 ? nil : timeLabel($0.position) }
        if let pick = list.best, sources.indices.contains(pick.index) {
            let source = sources[pick.index]
            StreamBestCard(pick: pick, resume: resume, finished: saved?.finished == true, restart: $restart, busy: playback.openingPlayer,
                play: { play(source, pick) }, information: { sourceInformation = source }) {
                if let request = download(source) { StreamSaveButton(request: request) { downloadNotice = $0 } }
            }.contextMenu { directItems(source, pick, resume: resume) }
        } else {
            VStack(alignment: .leading, spacing: 12) {
                if !playback.ready { addonSetup } else if picks.isEmpty && searching { StreamLookingCard() }
                if !hasTorrents && !playback.ready && initialized {
                    StreamTorrentSetup(search: torrents, availability: availability) { synchronizeTorrents(force: true) }
                }
                if saved?.finished == true { Label("Finished on this device", systemImage: "checkmark.circle").font(.subheadline).foregroundStyle(Spotlight.finished).padding(.horizontal, 4) }
                if let resume, !picks.isEmpty {
                    VStack(spacing: 0) {
                        Text(restart ? "Plays from the beginning" : "Resume at \(resume)").font(.subheadline.weight(.semibold)).accessibilityIdentifier("playback-resume-position")
                        StreamRestartButton(resume: resume, restart: $restart)
                    }.frame(maxWidth: .infinity)
                }
            }
        }
    }
    private var addonSetup: some View {
        StreamPickerCard {
            Label("Streaming add-ons", systemImage: "play.rectangle").font(.subheadline.weight(.semibold))
            Text(playback.installations.isEmpty ? "Add a streaming manifest to include direct video sources." : "No compatible streaming add-ons are enabled.")
                .font(.caption).foregroundStyle(.secondary)
            NavigationLink("Set up add-on & video player") { PlaybackSettingsView() }
        }
    }
    private func heading(_ list: StreamPickList, searching: Bool) -> String {
        guard list.best != nil else { return list.others == 0 ? L("Nothing found") : L("\(list.others) found") }
        return list.others > 0 ? L("\(list.others) more") : (searching ? L("Looking for more…") : L("Only one found"))
    }
    private func empty(nothing: Bool) -> some View {
        StreamPickerCard {
            Text(nothing ? (isMovie ? L("No streams found") : L("No streams for this episode")) : L("Nothing matches")).font(.subheadline.weight(.semibold))
                .accessibilityIdentifier(nothing ? "playback-empty-results" : "playback-no-matches")
            Text(nothing ? "Try another episode, look again from the three dots, or check your add-ons." : "Unlisted audio may still include your language.").font(.footnote).foregroundStyle(.secondary)
            if !nothing {
                Button("Show all sources") { audioFilterValue = StreamAudioFilter.all.rawValue; filter = ""; filtering = false; playableOnly = false; kind = .all }
                    .buttonStyle(SheetTap(.borderless)).accessibilityIdentifier("playback-reset-source-filters")
            }
        }
    }
    private func status(_ places: [StreamPlace], picks: [StreamPick]) -> some View {
        var notes: [String] = []
        if let error { notes.append(error) }
        if let skipped = sourceResults?.skippedCount, skipped > 0 { notes.append(L("\(skipped) malformed source entries were skipped.")) }
        let opensItself = picks.isEmpty && (error != nil || places.contains(where: \.explains))
        let open = Binding<Bool>(get: { statusOpen ?? opensItself }, set: { statusOpen = $0 })
        return VStack(alignment: .leading, spacing: 0) {
            StreamSearchStatus(places: places, torrents: torrents, availability: availability, notes: notes, open: open,
                               retry: { loadSources() }, editSearch: { editingTorrentSearch = true })
            if let summary = englishSummary(picks) {
                Text(summary).font(.footnote).foregroundStyle(.secondary).padding(.horizontal, 4).accessibilityIdentifier("playback-english-availability")
            }
        }
    }
    private func englishSummary(_ picks: [StreamPick]) -> String? {
        guard searched || torrents.searched else { return nil }
        let direct = picks.filter { $0.kind == .direct && $0.problem == nil && $0.audio.english }.count
        let releases = picks.filter { $0.kind == .torrent && $0.audio.english }.count
        if !playback.ready || kind == .torrents {
            return releases > 0 ? L(releases, "English audio · 1 TorBox release", "English audio · \(releases) TorBox releases") : L("No English audio listed yet")
        }
        if hasTorrents && kind == .all { return L("English audio · \(direct) direct · \(releases) TorBox") }
        return direct > 0 ? L(direct, "English audio · 1 playable source", "English audio · \(direct) playable sources") : L("No playable English source listed")
    }

    // MARK: Rows

    @ViewBuilder private func row(_ pick: StreamPick, first: Bool, last: Bool) -> some View {
        if pick.kind == .torrent {
            if torrents.results.indices.contains(pick.index) {
                let choice = torrents.results[pick.index]
                StreamReleaseRow(pick: pick, choice: choice, first: first, last: last, search: torrents, anime: anime, episode: episode, restart: restart,
                                 played: { remember(pick) }) { releaseInformation = choice }
            }
        } else if sources.indices.contains(pick.index) {
            let source = sources[pick.index]
            StreamRow(pick: pick, first: first, last: last, busy: playback.openingPlayer, label: pick.spoken,
                      identifier: "playback-source-\(pick.index)", moreIdentifier: "playback-source-more-\(pick.index)", action: { play(source, pick) }) {
                directItems(source, pick, resume: nil)
            } details: { EmptyView() }
        }
    }
    /// The three dots of a stream, and the same when it's held.
    @ViewBuilder private func directItems(_ source: AddonStreamSource, _ pick: StreamPick, resume: String?) -> some View {
        if pick.problem == nil {
            Button("Play from the beginning", systemImage: "backward.end.fill") { play(source, pick, fromBeginning: true) }
            ForEach(Array((source.stream.subtitles ?? []).filter { $0.videoURL != nil }.enumerated()), id: \.offset) { index, subtitle in
                Button("Play with \(subtitle.lang ?? L("track \(index + 1)")) subtitles", systemImage: "captions.bubble") { play(source, pick, subtitle: subtitle.videoURL) }
            }
            if let request = download(source) {
                Button("Download for offline", systemImage: "arrow.down.circle") { downloadNotice = request.start() }
            }
        }
        Button("Information", systemImage: "info.circle") { sourceInformation = source }.accessibilityIdentifier("playback-source-info-\(pick.index)")
    }
    private func download(_ source: AddonStreamSource) -> OfflineDownloadRequest? {
        OfflineDownloadRequest(stream: source.stream, provider: source.addonName, anime: anime, episode: episode,
            adult: playback.installations.first(where: { $0.id == source.id.addonID })?.addon.manifest.behaviorHints?.adult == true)
    }

    // MARK: Episode

    /// Under the title: how far the person is, or what the episode opens in.
    private func detail(_ entry: LibraryEntry?) -> String {
        guard let entry else { return isMovie ? L("Movie · \(playback.destination)") : L("Opens in \(playback.destination)") }
        return watched(entry.progressValue)
    }
    private func spoken(_ entry: LibraryEntry?) -> String {
        guard let entry else { return L("Opens in \(playback.destination)") }
        return L("AniList · \(entry.progressValue) episodes watched") + (isComplete(entry.progressValue) ? L(" · Completed") : "")
    }
    private func isComplete(_ progress: Int) -> Bool { anime.episodes.map { $0 > 0 && progress >= $0 } ?? false }
    private func watched(_ progress: Int) -> String {
        if isMovie { return progress > 0 ? L("Watched") : L("Movie · \(playback.destination)") }
        guard let total = anime.episodes, total > 0 else { return L("\(progress) watched") }
        return progress >= total ? L("All \(total) watched") : L("\(progress) of \(total) watched")
    }
    private var episodeCount: Int {
        if let total = anime.episodes, total > 0 { return min(total, limit) }
        return min(limit, max(12, anime.nextAiringEpisode?.episode ?? 0, (store.entry(for: anime.id)?.progressValue ?? 0) + 1, episode))
    }
    private func initializeEpisode() {
        guard !episodeChangedByUser else { return }
        if requestedEpisode == nil && store.isSignedIn && store.savedAt == nil && store.libraryError == nil {
            resetSources(); initialized = false; return
        }
        let next = PlaybackEpisodeSelection.initial(anime: anime, entry: store.entry(for: anime.id),
                                                   resumeEpisode: playback.resumeEpisode(animeID: anime.id), requestedEpisode: requestedEpisode)
        if !initialized || next != episode {
            resetSources(); episode = next; restart = false
            playback.playerMessage = nil; initialized = true
        }
        if !loading && (!searched || (sourceResults?.pendingCount ?? 0) > 0) { loadSources() }
    }
    private func selectEpisode(_ value: Int) {
        episodeChangedByUser = true; choosingEpisode = false
        let next = min(limit, max(1, value))
        guard next != episode else { return }
        resetSources(); episode = next; restart = false
        playback.playerMessage = nil
        loadSources()
    }

    // MARK: Streams

    private func resetSources() {
        searchTask?.cancel(); lookupID = UUID(); sourceResults = nil; revision += 1; searched = false; loading = false; error = nil; trackingError = nil
        filter = ""; filtering = false; statusOpen = nil; editingTorrentSearch = false; book.best = nil
        recall()
    }
    private func loadSources() {
        guard initialized, playback.ready else { return }
        searchTask?.cancel()
        let attempt = UUID(); lookupID = attempt
        let requestedEpisode = episode
        let installations = playback.activeAddons
        let previous = sourceResults?.sources ?? []
        loading = true; error = nil
        searchTask = Task {
            defer { if lookupID == attempt { loading = false } }
            do {
                _ = try await playback.client.streams(installations: installations, anime: anime, episode: requestedEpisode, previous: previous) { snapshot in
                    await MainActor.run {
                        guard lookupID == attempt, episode == requestedEpisode else { return }
                        sourceResults = snapshot; revision += 1
                        searched = !snapshot.sources.isEmpty || snapshot.pendingCount == 0
                    }
                }
            } catch is CancellationError {} catch { if lookupID == attempt { self.error = error.localizedDescription } }
        }
    }
    private func synchronizeTorrents(force: Bool = false) {
        torrents.synchronize(store: seanime, anime: anime, allowAdult: store.includeAdult, context: String(episode), force: force)
    }
    private func recall() {
        let saved = RememberedStreams(data: UserDefaults.standard.data(forKey: RememberedStreams.storageKey)).stream(for: anime.id)
        if saved != remembered { remembered = saved }
    }
    /// Kept for the next episode. The page itself stays as it is until the player is left.
    private func remember(_ pick: StreamPick) {
        var streams = RememberedStreams(data: UserDefaults.standard.data(forKey: RememberedStreams.storageKey))
        streams.remember(pick, animeID: anime.id)
        UserDefaults.standard.set(streams.data, forKey: RememberedStreams.storageKey)
        if pick.kind == .direct { book.best = pick.id }
    }
    private func play(_ source: AddonStreamSource, _ pick: StreamPick, subtitle: URL? = nil, fromBeginning: Bool? = nil) {
        trackingError = nil
        remember(pick)
        let requestedEpisode = episode, requestedRestart = fromBeginning ?? restart
        Task { await playback.play(stream: source.stream, anime: anime, episode: requestedEpisode, subtitle: subtitle, restart: requestedRestart) }
    }
    private func markWatched() {
        trackingError = nil
        let progress = max(episode, store.entry(for: anime.id)?.progressValue ?? 0)
        Task {
            do {
                try await store.save(anime: anime, progress: progress, status: isComplete(progress) ? .completed : .watching)
                playback.playerMessage = L("Watched progress saved to AniList.")
            } catch { self.trackingError = error.localizedDescription }
        }
    }
    private func timeLabel(_ seconds: Double) -> String {
        let value = Int(min(VidHubPlayback.maximumPosition, max(0, seconds.isFinite ? seconds : 0)))
        return value >= 3600 ? String(format: "%d:%02d:%02d", value / 3600, value / 60 % 60, value % 60) : String(format: "%d:%02d", value / 60, value % 60)
    }
}

/// Shared by tracked anime playback and exact-ID add-on catalog playback.
struct SourceInformationView: View {
    let stream: StremioStream
    let addonName: String
    @EnvironmentObject private var playback: PlaybackStore
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        AppNavigationStack {
            Form {
                Section(stream.displayName) {
                    Text("Add-on · \(addonName)").font(.caption).foregroundStyle(.secondary)
                    PlaybackAudioBadge(audio: StreamSourceMetadata(stream: stream).audio)
                    Text(stream.details).textSelection(.enabled)
                }
                if let reason = stream.unavailableReason(onTV: playback.tv.target != nil) { Section("Playback") { Text(reason) } }
                Section {
                    DisclosureGroup("Original add-on text") {
                        Text([stream.name, stream.description, stream.title, stream.behaviorHints?.filename]
                            .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "\n\n"))
                            .font(.caption.monospaced()).textSelection(.enabled)
                    }.accessibilityIdentifier("playback-original-source-text")
                } footer: { Text("Source descriptions are supplied by your add-on. You can review its original text here.") }
            }.navigationTitle("Source information").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() }.accessibilityIdentifier("close-source-information") } }
        }
    }
}
