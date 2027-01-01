import SwiftUI
import UIKit
import AnimeCore

/// The video on the TV, over every page: a tap opens its remote.
struct TVPlayingBar: View {
    let tv: TVStore
    /// With room for the keys to skip.
    let wide: Bool
    @ObservedObject private var now: TVNow
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    init(tv: TVStore, wide: Bool = false) { self.tv = tv; self.wide = wide; now = tv.now }
    private static let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
    var body: some View {
        ZStack {
            if let playing = now.playing {
                HStack(spacing: 0) {
                    Button { TVPages.showRemote(tv) } label: {
                        HStack(spacing: 11) {
                            Image(systemName: "tv").font(.body.weight(.semibold)).foregroundStyle(Theme.accent).frame(width: 26).accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(verbatim: playing.name).font(.subheadline.weight(.semibold)).lineLimit(1)
                                Text("On \(tv.tv?.name ?? L("the TV"))").font(.caption).foregroundStyle(Color.secondary).lineLimit(1)
                            }.frame(maxWidth: .infinity, alignment: .leading)
                        }.padding(.vertical, 8).contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityHint("Opens the remote").accessibilityIdentifier("tv-bar")
                    if wide { key("gobackward.10", L("Back 10 seconds"), "tv-bar-back") { skip(-10) } }
                    key(playing.isPlaying ? "pause.fill" : "play.fill", playing.isPlaying ? L("Pause") : L("Play"), "tv-bar-pause") { tv.control(playing.isPlaying ? .pause : .resume) }
                    if wide { key("goforward.10", L("Forward 10 seconds"), "tv-bar-forward") { skip(10) } }
                }.padding(.leading, 14).padding(.trailing, 6).frame(minHeight: 56)
                    .overlay { Color.clear.overlay(alignment: .bottomLeading) { TVProgressLine(playing: playing) }.clipShape(Self.shape).allowsHitTesting(false) }
                    .background(.regularMaterial, in: Self.shape).overlay { Self.shape.strokeBorder(Spotlight.line) }
                    .shadow(color: .black.opacity(0.22), radius: 10, y: 4).padding(.horizontal, 12)
                    .contextMenu {
                        Button("Open the remote", systemImage: "av.remote") { TVPages.showRemote(tv) }
                        Button("Stop on the TV", systemImage: "stop.fill", role: .destructive) { tv.control(.stop) }
                    }
                    .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
            }
        }.animation(AppMotion.content(reduceMotion), value: now.playing?.id).dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }
    private func skip(_ seconds: Double) { if let playing = now.playing { tv.control(.seek(playing.position(at: Date()) + seconds)) } }
    private func key(_ symbol: String, _ label: String, _ id: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol).font(.body.weight(.semibold)).frame(width: 44, height: 44).contentShape(Circle()) }
            .buttonStyle(.plain).accessibilityLabel(label).accessibilityIdentifier(id)
    }
}
/// How far the video is, along the bottom of its bar.
private struct TVProgressLine: View {
    let playing: TVPlaying
    var body: some View {
        if let duration = playing.duration {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                GeometryReader { geometry in
                    Rectangle().fill(Theme.accent).frame(width: geometry.size.width * CGFloat(min(1, max(0, playing.position(at: context.date) / duration))))
                }
            }.frame(height: 2.5).allowsHitTesting(false).accessibilityHidden(true)
        }
    }
}
extension TVPlaying {
    var name: String { [title, detail].compactMap { $0 }.joined(separator: " · ") }
}

/// Next to where streams play: while something is on, and whenever this device can be the TV's remote.
struct TVRemoteButton: View {
    let tv: TVStore
    @ObservedObject private var now: TVNow
    init(tv: TVStore) { self.tv = tv; now = tv.now }
    var body: some View {
        if now.playing != nil || tv.opensItself {
            Button { TVPages.showRemote(tv) } label: {
                Image(systemName: "av.remote").foregroundStyle(Theme.accent).frame(width: 52, height: 44).background(Theme.secondarySurface, in: Capsule()).contentShape(Capsule())
            }.buttonStyle(.plain).accessibilityLabel("TV remote").accessibilityIdentifier("tv-remote-open")
        }
    }
}

/// The video on the TV and the keys of the TV's own remote: two pages on an iPhone, side by side where there is room.
struct TVRemoteView: View {
    private enum Page: Hashable { case video, keys }
    @ObservedObject var tv: TVStore
    @ObservedObject private var now: TVNow
    /// Makes room for all keys.
    let grow: () -> Void
    let close: () -> Void
    @State private var page: Page
    init(tv: TVStore, grow: @escaping () -> Void = {}, close: @escaping () -> Void) {
        self.tv = tv; now = tv.now; self.grow = grow; self.close = close
        _page = State(initialValue: tv.now.playing == nil ? .keys : .video)
    }

    var body: some View {
        NavigationStack {
            GeometryReader { geometry in
                if geometry.size.width >= 640 {
                    HStack(spacing: 0) {
                        video(beside: true).frame(maxWidth: .infinity)
                        Divider().ignoresSafeArea(edges: .bottom)
                        ScrollView { TVKeyPad(tv: tv).padding(20) }.scrollBounceBehavior(.basedOnSize).frame(width: 330)
                    }
                } else {
                    VStack(spacing: 0) {
                        Picker("Page", selection: $page) {
                            Text("Video").tag(Page.video)
                            Text("Remote").tag(Page.keys)
                        }.pickerStyle(.segmented).padding(.horizontal, 20).padding(.vertical, 8).accessibilityIdentifier("tv-remote-page")
                        switch page {
                        case .video: video(beside: false)
                        case .keys: ScrollView { TVKeyPad(tv: tv).padding(.horizontal, 24).padding(.vertical, 14) }.scrollBounceBehavior(.basedOnSize)
                        }
                    }
                }
            }.background(Theme.background).navigationTitle(tv.tv?.name ?? L("TV")).navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    if let playing = now.playing, playing.speed != nil {
                        ToolbarItem(placement: .topBarLeading) {
                            Menu {
                                Button(playing.usesVLC ? "Play with the TV’s own player" : "Play with VLC", systemImage: "arrow.triangle.2.circlepath") { tv.control(.player(vlc: !playing.usesVLC)) }
                            } label: { Image(systemName: "ellipsis.circle") }.accessibilityLabel("More options").accessibilityIdentifier("tv-remote-more")
                        }
                    }
                    ToolbarItem(placement: .confirmationAction) { Button("Done", action: close).accessibilityIdentifier("tv-remote-done") }
                }
        }.tint(Theme.accent)
            .onChange(of: page) { _, page in if page == .keys { grow() } }
            .onAppear { tv.openKeys() }.onDisappear { tv.keys.close() }
    }
    @ViewBuilder private func video(beside: Bool) -> some View {
        if let playing = now.playing {
            ScrollView { TVVideoControls(tv: tv, playing: playing, volume: !beside && tv.opensItself, close: close).padding(.horizontal, 20).padding(.top, 10).padding(.bottom, 28) }
        } else {
            ContentUnavailableView("Nothing is playing on the TV", systemImage: "tv", description: now.problem.map { Text(verbatim: $0) } ?? Text("Pick a stream to start one."))
        }
    }
}

/// Pause, skip, speed, sound, subtitles and chapters, for the video on the TV.
private struct TVVideoControls: View {
    let tv: TVStore
    let playing: TVPlaying
    /// Keys for the volume, where the TV's remote isn't beside this.
    let volume: Bool
    let close: () -> Void
    /// Where the finger is on the time bar.
    @State private var drag: Double?
    @State private var choosesSpeed = false

    var body: some View {
        VStack(spacing: 20) {
            VStack(spacing: 4) {
                Text(verbatim: playing.title).font(.title3.weight(.bold)).lineLimit(2).accessibilityIdentifier("tv-remote-title")
                if let detail = playing.detail { Text(verbatim: detail).font(.subheadline).foregroundStyle(.secondary).lineLimit(1) }
            }.multilineTextAlignment(.center)
            TimelineView(.periodic(from: .now, by: 1)) { context in place(drag ?? playing.position(at: context.date)) }
            HStack(spacing: 0) {
                if !playing.chapters.isEmpty { key("backward.end.fill", L("Chapter before"), "tv-remote-chapter-before") { tv.control(.seek(playing.before(position))) } }
                key("gobackward.10", L("Back 10 seconds"), "tv-remote-back") { tv.control(.seek(position - 10)) }
                Button { tv.control(playing.isPlaying ? .pause : .resume) } label: {
                    Image(systemName: playing.isPlaying ? "pause.fill" : "play.fill").font(.title.weight(.bold)).foregroundStyle(Theme.background)
                        .frame(width: 72, height: 72).background(Theme.accent, in: Circle()).contentShape(Circle())
                }.buttonStyle(.plain).accessibilityLabel(playing.isPlaying ? "Pause" : "Play").accessibilityIdentifier("tv-remote-pause").padding(.horizontal, 4)
                key("goforward.10", L("Forward 10 seconds"), "tv-remote-forward") { tv.control(.seek(min(position + 10, playing.duration ?? .greatestFiniteMagnitude))) }
                if !playing.chapters.isEmpty { key("forward.end.fill", L("Next chapter"), "tv-remote-chapter-next") { if let next = playing.after(position) { tv.control(.seek(next)) } } }
            }.frame(maxWidth: 400)
            options
            if volume { TVVolumeKeys(tv: tv) }
            if !playing.chapters.isEmpty { TimelineView(.periodic(from: .now, by: 1)) { context in chapters(playing.chapter(at: playing.position(at: context.date))) } }
        }.frame(maxWidth: .infinity).dynamicTypeSize(...DynamicTypeSize.accessibility1)
    }
    private var position: Double { playing.position(at: Date()) }

    @ViewBuilder private func place(_ position: Double) -> some View {
        if let duration = playing.duration {
            VStack(spacing: 2) {
                Slider(value: Binding(get: { min(position, duration) }, set: { drag = $0 }), in: 0...duration) { editing in
                    if !editing, let place = drag { tv.control(.seek(place)); drag = nil }
                }.accessibilityLabel("Place in the video").accessibilityValue(Self.time(position, of: duration)).accessibilityIdentifier("tv-remote-place")
                HStack { Text(verbatim: Self.time(position, of: duration)); Spacer(); Text(verbatim: "−" + Self.time(duration - position, of: duration)) }
                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary).accessibilityHidden(true)
            }
        } else if playing.state == "loading" {
            HStack(spacing: 10) { ProgressView(); Text("Loading on the TV…").foregroundStyle(.secondary) }.font(.subheadline)
        }
    }
    private func key(_ symbol: String, _ label: String, _ id: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol).font(.title2.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 60).contentShape(Rectangle()) }
            .buttonStyle(.plain).accessibilityLabel(label).accessibilityIdentifier(id)
    }

    // MARK: Speed, sound and subtitles

    private var options: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                if let speed = playing.speed {
                    speedMenu(speed)
                    audioMenu
                    subtitleMenu
                }
                Button { tv.control(.stop); close() } label: { chip("stop.fill", L("Stop"), L("On the TV")) }.buttonStyle(.plain).accessibilityLabel("Stop on the TV").accessibilityIdentifier("tv-remote-stop")
            }
            if playing.speed == nil, playing.state != "loading" {
                Text("Update AniNext TV to change the speed, the audio and the subtitles here.").font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
        }
    }
    private func speedMenu(_ speed: Double) -> some View {
        Button { choosesSpeed = true } label: { chip("gauge.with.dots.needle.67percent", L("Speed"), TVSpeedPanel.name(speed)) }
            .buttonStyle(.plain).accessibilityIdentifier("tv-remote-speed")
            .popover(isPresented: $choosesSpeed) { TVSpeedPanel(current: speed) { tv.control(.speed($0)) }.presentationCompactAdaptation(.popover) }
    }
    private var audioMenu: some View {
        let choice = Binding<String>(get: { playing.audio.first(where: \.selected)?.id ?? "" }, set: { if !$0.isEmpty { tv.control(.audio($0)) } })
        return Menu { Picker("Audio", selection: choice) { names(playing.audio) } } label: { chip("waveform", L("Audio"), chosen(playing.audio) ?? "–") }
            .buttonStyle(.plain).disabled(playing.audio.count < 2).accessibilityIdentifier("tv-remote-audio")
    }
    private var subtitleMenu: some View {
        let choice = Binding<String>(get: { playing.subtitles.first(where: \.selected)?.id ?? "" }, set: { tv.control(.subtitles($0.isEmpty ? nil : $0)) })
        return Menu {
            Picker("Subtitles", selection: choice) { Text("Off").tag(""); names(playing.subtitles) }
        } label: { chip("captions.bubble", L("Subtitles"), chosen(playing.subtitles) ?? L("Off")) }
            .buttonStyle(.plain).disabled(playing.subtitles.isEmpty).accessibilityIdentifier("tv-remote-subtitles")
    }
    private func chip(_ symbol: String, _ title: String, _ value: String) -> some View {
        VStack(spacing: 3) {
            Image(systemName: symbol).font(.body.weight(.semibold)).foregroundStyle(Theme.accent).frame(height: 22)
            Text(verbatim: title).font(.caption2).foregroundStyle(.secondary)
            Text(verbatim: value).font(.caption.weight(.semibold))
        }.lineLimit(1).minimumScaleFactor(0.7).padding(.horizontal, 6).frame(maxWidth: .infinity, minHeight: 74)
            .background(Theme.secondarySurface, in: RoundedRectangle(cornerRadius: 16, style: .continuous)).contentShape(Rectangle())
            .accessibilityElement(children: .ignore).accessibilityLabel(title).accessibilityValue(value)
    }
    private func names(_ tracks: [TVTrack]) -> some View {
        ForEach(Array(tracks.enumerated()), id: \.element.id) { index, track in Text(verbatim: track.title(number: index + 1)).tag(track.id) }
    }
    private func chosen(_ tracks: [TVTrack]) -> String? { tracks.firstIndex(where: \.selected).map { tracks[$0].short(number: $0 + 1) } }

    // MARK: Chapters

    private func chapters(_ current: Int?) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Chapters").font(.headline).accessibilityAddTraits(.isHeader)
            VStack(spacing: 0) {
                ForEach(Array(playing.chapters.enumerated()), id: \.offset) { index, chapter in
                    if index > 0 { Divider().padding(.leading, 16) }
                    Button { tv.control(.seek(chapter.start)) } label: {
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(verbatim: chapter.title ?? L("Chapter \(index + 1)")).font(.body.weight(index == current ? .semibold : .regular)).foregroundStyle(index == current ? Theme.accent : Color.primary)
                                Text(verbatim: Self.range(playing, index)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if index == current { Image(systemName: "play.fill").font(.caption).foregroundStyle(Theme.accent).accessibilityHidden(true) }
                        }.padding(.horizontal, 16).frame(minHeight: 56).contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityElement(children: .combine).accessibilityAddTraits(index == current ? .isSelected : []).accessibilityIdentifier("tv-remote-chapter-\(index)")
                }
            }.background(Theme.secondarySurface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
    private static func range(_ playing: TVPlaying, _ index: Int) -> String {
        let end = playing.end(of: index), whole = playing.duration ?? end ?? playing.chapters[index].start
        return time(playing.chapters[index].start, of: whole) + (end.map { " – " + time($0, of: whole) } ?? "")
    }
    private static func time(_ seconds: Double, of whole: Double) -> String {
        let all = Int(max(0, seconds.isFinite ? seconds : 0)), rest = String(format: "%02d:%02d", all / 60 % 60, all % 60)
        return whole >= 3600 || all >= 3600 ? "\(all / 3600):" + rest : rest
    }
}

/// A quarter to five times: a slider, small steps, and the usual ones.
private struct TVSpeedPanel: View {
    let current: Double
    let set: (Double) -> Void
    /// Chosen here. The TV hears it a moment later, not every step on the way.
    @State private var wish: Double?
    @State private var sending: Task<Void, Never>?
    private var speed: Double { wish ?? TVControl.cleanSpeed(current) }
    static func name(_ speed: Double) -> String { speed.formatted(.number.precision(.fractionLength(0...2))) + "×" }

    var body: some View {
        VStack(spacing: 16) {
            HStack {
                step("minus", L("Slower"), "tv-speed-slower", -TVControl.speedStep).disabled(speed <= TVControl.speeds.lowerBound)
                Text(verbatim: Self.name(speed)).font(.title.weight(.bold).monospacedDigit()).frame(maxWidth: .infinity).accessibilityIdentifier("tv-speed-value")
                step("plus", L("Faster"), "tv-speed-faster", TVControl.speedStep).disabled(speed >= TVControl.speeds.upperBound)
            }
            Slider(value: Binding(get: { speed }, set: choose), in: TVControl.speeds, step: TVControl.speedStep)
                .accessibilityLabel("Speed").accessibilityValue(Self.name(speed)).accessibilityIdentifier("tv-speed-slider")
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 8) {
                ForEach(TVControl.usualSpeeds, id: \.self) { usual in
                    let chosen = abs(usual - speed) < 0.01
                    Button { choose(usual) } label: {
                        Text(verbatim: Self.name(usual)).font(.subheadline.weight(.semibold).monospacedDigit()).foregroundStyle(chosen ? Theme.background : Color.primary)
                            .frame(maxWidth: .infinity, minHeight: 44).background(chosen ? Theme.accent : Theme.secondarySurface, in: RoundedRectangle(cornerRadius: 12, style: .continuous)).contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityAddTraits(chosen ? .isSelected : []).accessibilityIdentifier("tv-speed-\(Int(usual * 100))")
                }
            }
        }.padding(18).frame(width: 320).tint(Theme.accent).dynamicTypeSize(...DynamicTypeSize.xxxLarge).sensoryFeedback(.selection, trigger: speed)
            .onDisappear { if let wish, sending != nil { sending?.cancel(); set(wish) } }
    }
    private func step(_ symbol: String, _ label: String, _ id: String, _ by: Double) -> some View {
        Button { choose(speed + by) } label: {
            Image(systemName: symbol).font(.title3.weight(.bold)).frame(width: 52, height: 52).background(Theme.secondarySurface, in: Circle()).contentShape(Circle())
        }.buttonStyle(.plain).buttonRepeatBehavior(.enabled).accessibilityLabel(label).accessibilityIdentifier(id)
    }
    private func choose(_ speed: Double) {
        let next = TVControl.cleanSpeed(speed)
        guard next != wish else { return }
        wish = next
        sending?.cancel()
        sending = Task {
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            set(next); sending = nil
        }
    }
}

/// The keys of the remote that came with the TV, and typing.
private struct TVKeyPad: View {
    @ObservedObject var tv: TVStore
    @ObservedObject private var keys: TVKeys
    @State private var typing = false
    @State private var text = ""
    @State private var presses = 0
    /// The OK key is held: its tap doesn't count when it's let go.
    @State private var held = false
    @State private var holding: Task<Void, Never>?
    @FocusState private var writes: Bool
    init(tv: TVStore) { self.tv = tv; keys = tv.keys }

    var body: some View {
        if tv.opensItself { pad } else {
            VStack(spacing: 14) {
                Image(systemName: "av.remote").font(.largeTitle).foregroundStyle(Theme.accent).accessibilityHidden(true)
                Text("Use this device as the TV’s remote").font(.title3.weight(.bold))
                Text("Keep the TV on for the setup: it shows six characters, which you type here once. AniNext can then also turn the TV on when you pick a stream.").font(.subheadline).foregroundStyle(.secondary)
                Button { TVPages.setUp(tv) } label: {
                    HStack(spacing: 8) { if tv.connecting { ProgressView() }; Text("Set up").font(.body.weight(.semibold)) }.padding(.horizontal, 28).frame(minHeight: 48).background(Theme.secondarySurface, in: Capsule()).contentShape(Capsule())
                }.buttonStyle(.plain).disabled(tv.connecting).accessibilityIdentifier("tv-keys-setup")
            }.multilineTextAlignment(.center).frame(maxWidth: 420).frame(maxWidth: .infinity).padding(.top, 24)
        }
    }
    private var pad: some View {
        VStack(spacing: 20) {
            status
            HStack {
                round("power", L("Power"), "tv-key-power", tint: .red) { tap(.power) }
                Spacer()
                round("keyboard", L("Type on the TV"), "tv-key-typing", on: typing) { typing.toggle(); writes = typing }
                Spacer()
                round("play.tv", L("Open AniNext TV"), "tv-key-open") { presses += 1; tv.openOnTV() }
            }
            if typing { writer }
            directions
            HStack {
                round("arrow.uturn.backward", L("Back"), "tv-key-back") { tap(.back) }
                Spacer()
                round("house.fill", L("Home"), "tv-key-home") { tap(.home) }
                Spacer()
                round("playpause.fill", L("Play or pause"), "tv-key-play") { tap(.playPause) }
            }
            HStack(spacing: 14) {
                round("backward.fill", L("Rewind"), "tv-key-rewind") { tap(.rewind) }
                TVVolumeKeys(tv: tv)
                round("forward.fill", L("Fast forward"), "tv-key-forward") { tap(.forward) }
            }
        }.frame(maxWidth: 340).frame(maxWidth: .infinity).dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            .sensoryFeedback(.impact(weight: .light), trigger: presses)
            .onAppear { tv.openKeys() }.onChange(of: tv.opensItself) { tv.openKeys() }
    }
    @ViewBuilder private var status: some View {
        switch keys.state {
        case .ready: EmptyView()
        case .connecting: HStack(spacing: 8) { ProgressView().controlSize(.small); Text("Connecting to the TV…") }.font(.footnote).foregroundStyle(.secondary)
        case .closed: Button("Connect again") { tv.openKeys() }.font(.footnote.weight(.semibold))
        case .failed(let problem):
            VStack(spacing: 8) {
                Text(verbatim: problem).font(.footnote).foregroundStyle(.orange).multilineTextAlignment(.center)
                Button("Try again") { tv.openKeys() }.font(.footnote.weight(.semibold))
            }
        }
    }
    private var directions: some View {
        ZStack {
            Circle().fill(Theme.secondarySurface)
            arrow("chevron.up", L("Up"), .up).frame(width: 120, height: 70).offset(y: -84)
            arrow("chevron.down", L("Down"), .down).frame(width: 120, height: 70).offset(y: 84)
            arrow("chevron.left", L("Left"), .left).frame(width: 70, height: 120).offset(x: -84)
            arrow("chevron.right", L("Right"), .right).frame(width: 70, height: 120).offset(x: 84)
            Button { if !held { tap(.ok) } } label: {
                Text("OK").font(.title3.weight(.bold)).foregroundStyle(Theme.background).frame(width: 92, height: 92).background(Theme.accent, in: Circle()).contentShape(Circle())
            }.buttonStyle(TVHoldStyle(changed: hold)).accessibilityIdentifier("tv-key-ok")
        }.frame(width: 240, height: 240).environment(\.layoutDirection, .leftToRight)
    }
    private func arrow(_ symbol: String, _ label: String, _ key: AndroidTVRemote.Key) -> some View {
        Button { tap(key) } label: { Image(systemName: symbol).font(.title2.weight(.bold)).frame(maxWidth: .infinity, maxHeight: .infinity).contentShape(Rectangle()) }
            .buttonStyle(.plain).buttonRepeatBehavior(.enabled).accessibilityLabel(label).accessibilityIdentifier("tv-key-\(key)")
    }
    private func round(_ symbol: String, _ label: String, _ id: String, tint: Color = .primary, on: Bool = false, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.title3.weight(.semibold)).foregroundStyle(on ? Theme.background : tint).frame(width: 60, height: 60)
                .background(on ? Theme.accent : Theme.secondarySurface, in: Circle()).contentShape(Circle())
        }.buttonStyle(.plain).accessibilityLabel(label).accessibilityIdentifier(id).accessibilityAddTraits(on ? .isSelected : [])
    }
    private var writer: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                TextField("Type on the TV", text: $text).focused($writes).submitLabel(.send).onSubmit(send).autocorrectionDisabled()
                    .padding(.horizontal, 14).frame(minHeight: 48).background(Theme.secondarySurface, in: RoundedRectangle(cornerRadius: 14, style: .continuous)).accessibilityIdentifier("tv-type")
                Button("Send", action: send).font(.body.weight(.semibold)).disabled(text.isEmpty).accessibilityIdentifier("tv-type-send")
            }
            HStack {
                Button("Delete", systemImage: "delete.left") { tap(.delete) }.buttonRepeatBehavior(.enabled)
                Spacer()
                Button("Enter", systemImage: "return") { tap(.enter) }
            }.font(.footnote.weight(.semibold))
            Text("Choose a text field on the TV first.").font(.caption).foregroundStyle(.secondary)
        }
    }
    private func send() {
        guard !text.isEmpty else { return }
        presses += 1; tv.type(text); text = ""
    }
    private func tap(_ key: AndroidTVRemote.Key) { presses += 1; tv.press(key) }
    /// As with the TV's remote: many apps have more choices behind a long press.
    private func hold(_ pressed: Bool) {
        holding?.cancel()
        if pressed {
            holding = Task {
                try? await Task.sleep(for: .milliseconds(500))
                guard !Task.isCancelled else { return }
                held = true; presses += 1; tv.press(.ok, .down)
            }
        } else if held {
            tv.press(.ok, .up)
            // The button's own action comes with the release, before or after this.
            Task { try? await Task.sleep(for: .milliseconds(150)); held = false }
        }
    }
}
private struct TVHoldStyle: ButtonStyle {
    let changed: (Bool) -> Void
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? 0.6 : 1).onChange(of: configuration.isPressed) { _, pressed in changed(pressed) }
    }
}

/// Quieter, mute and louder, in one capsule.
private struct TVVolumeKeys: View {
    let tv: TVStore
    @ObservedObject private var keys: TVKeys
    @State private var presses = 0
    init(tv: TVStore) { self.tv = tv; keys = tv.keys }
    var body: some View {
        let muted = keys.volume?.muted == true
        HStack(spacing: 0) {
            key("minus", L("Volume down"), "tv-volume-down", .volumeDown).buttonRepeatBehavior(.enabled)
            Button { press(.mute) } label: {
                HStack(spacing: 4) {
                    Image(systemName: muted ? "speaker.slash.fill" : "speaker.wave.2.fill").foregroundStyle(muted ? Theme.accent : Color.primary)
                    if let volume = keys.volume, volume.most > 0, !muted { Text(verbatim: "\(volume.level)").monospacedDigit().lineLimit(1).fixedSize() }
                }.font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 56).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityLabel(muted ? "Sound on" : "Mute").accessibilityIdentifier("tv-volume-mute")
            key("plus", L("Volume up"), "tv-volume-up", .volumeUp).buttonRepeatBehavior(.enabled)
        }.background(Theme.secondarySurface, in: Capsule()).frame(maxWidth: 280).sensoryFeedback(.impact(weight: .light), trigger: presses)
    }
    private func key(_ symbol: String, _ label: String, _ id: String, _ code: AndroidTVRemote.Key) -> some View {
        Button { press(code) } label: { Image(systemName: symbol).font(.body.weight(.bold)).frame(width: 44, height: 56).contentShape(Rectangle()) }
            .buttonStyle(.plain).accessibilityLabel(label).accessibilityIdentifier(id)
    }
    private func press(_ key: AndroidTVRemote.Key) { presses += 1; tv.press(key) }
}

/// What the TV needs from the person, over whatever page is open.
@MainActor
enum TVPages {
    private static func top() -> UIViewController? {
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first { $0.activationState != .background }
        guard var top = scene?.keyWindow?.rootViewController else { return nil }
        while let next = top.presentedViewController, !next.isBeingDismissed { top = next }
        return top
    }
    static func showRemote(_ tv: TVStore) {
        guard let top = top(), !(top is UIHostingController<TVRemoteView>), !(top is UIAlertController) else { return }
        weak var shown: UIViewController?
        let page = UIHostingController(rootView: TVRemoteView(tv: tv, grow: {
            guard let sheet = shown?.sheetPresentationController else { return }
            sheet.animateChanges { sheet.selectedDetentIdentifier = .large }
        }, close: { shown?.dismiss(animated: true) }))
        shown = page
        page.overrideUserInterfaceStyle = top.traitCollection.userInterfaceStyle
        page.modalPresentationStyle = .formSheet
        if PhoneDesign.onTablet, let window = top.viewIfLoaded?.window, window.bounds.width >= 740 {
            // A card with the video and the keys beside each other.
            page.preferredContentSize = CGSize(width: 720, height: 680)
        } else {
            page.sheetPresentationController?.detents = [.medium(), .large()]
            page.sheetPresentationController?.prefersGrabberVisible = true
            if tv.now.playing == nil { page.sheetPresentationController?.selectedDetentIdentifier = .large }
        }
        top.present(page, animated: true)
    }
    static func alert(_ title: String, _ message: String, action: String? = nil, dismiss: String? = nil, run: (() -> Void)? = nil) {
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: dismiss ?? (action == nil ? L("OK") : L("Cancel")), style: .cancel))
        if let action { alert.addAction(UIAlertAction(title: action, style: .default) { _ in run?() }) }
        top()?.present(alert, animated: true)
    }

    // MARK: Turning the TV on

    static func offerSetup(_ tv: TVStore, after connected: String? = nil) {
        alert(connected.map { L("\($0) is connected") } ?? L("Let AniNext turn the TV on?"),
              L("AniNext can turn the TV on and open the player when you pick a stream. Keep the TV on for the setup: it shows six characters, which you type here once."),
              action: L("Set up"), dismiss: L("Not now")) { setUp(tv) }
    }
    static func setUp(_ tv: TVStore) {
        Task {
            do { try await tv.showRemoteCode(); askCode(tv) }
            catch is CancellationError {} catch { alert(L("The setup didn’t work"), error.localizedDescription, action: L("Try again")) { setUp(tv) } }
        }
    }
    private static func askCode(_ tv: TVStore) {
        let alert = UIAlertController(title: L("Type the code on the TV"), message: L("The TV shows six characters."), preferredStyle: .alert)
        alert.addTextField {
            $0.placeholder = L("Six characters on the TV"); $0.autocapitalizationType = .allCharacters; $0.autocorrectionType = .no
            $0.accessibilityIdentifier = "tv-setup-code"
        }
        alert.addAction(UIAlertAction(title: L("Cancel"), style: .cancel) { _ in tv.cancelRemoteSetup() })
        alert.addAction(UIAlertAction(title: L("Confirm"), style: .default) { [weak alert] _ in
            let code = alert?.textFields?.first?.text ?? ""
            Task {
                do {
                    try await tv.finishRemote(code: code)
                    Self.alert(L("That’s it"), L("Pick a stream with the TV off or on another app: AniNext turns it on and starts the video. A TV that is unplugged or cut off from the network in standby can’t be reached."))
                } catch is CancellationError {} catch { Self.alert(L("The setup didn’t work"), error.localizedDescription, action: L("Try again")) { setUp(tv) } }
            }
        })
        top()?.present(alert, animated: true)
    }
}
