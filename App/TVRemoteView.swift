import SwiftUI
import UIKit
import AnimeCore

/// The video on the TV, over every page: a tap opens its remote.
struct TVPlayingBar: View {
    let tv: TVStore
    @ObservedObject private var now: TVNow
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    init(tv: TVStore) { self.tv = tv; now = tv.now }
    var body: some View {
        ZStack {
            if let playing = now.playing {
                HStack(spacing: 4) {
                    Button { TVPages.showRemote(tv) } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "tv").foregroundStyle(Theme.accent).accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 1) {
                                Text("On \(tv.tv?.name ?? L("the TV"))").font(.caption.weight(.semibold)).foregroundStyle(Theme.accent).lineLimit(1)
                                Text(verbatim: playing.name).font(.subheadline.weight(.semibold)).lineLimit(1)
                            }.frame(maxWidth: .infinity, alignment: .leading)
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityHint("Opens the remote").accessibilityIdentifier("tv-bar")
                    Button { tv.control(playing.isPlaying ? .pause : .resume) } label: {
                        Image(systemName: playing.isPlaying ? "pause.fill" : "play.fill").font(.body.weight(.semibold)).frame(width: 44, height: 44).contentShape(Circle())
                    }.buttonStyle(.plain).accessibilityLabel(playing.isPlaying ? "Pause" : "Play").accessibilityIdentifier("tv-bar-pause")
                }.padding(.leading, 18).padding(.trailing, 6).padding(.vertical, 6).frame(maxWidth: 520)
                    .background(.regularMaterial, in: Capsule()).overlay { Capsule().strokeBorder(Spotlight.line) }
                    .shadow(color: .black.opacity(0.25), radius: 14, y: 6).padding(.horizontal, 14)
                    .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
            }
        }.animation(AppMotion.content(reduceMotion), value: now.playing?.id).dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }
}
extension TVPlaying {
    var name: String { [title, detail].compactMap { $0 }.joined(separator: " · ") }
}

/// Next to where streams play, while something is on.
struct TVRemoteButton: View {
    let tv: TVStore
    @ObservedObject private var now: TVNow
    init(tv: TVStore) { self.tv = tv; now = tv.now }
    var body: some View {
        if now.playing != nil {
            Button { TVPages.showRemote(tv) } label: {
                Image(systemName: "av.remote").foregroundStyle(Theme.accent).frame(width: 52, height: 44).background(Theme.secondarySurface, in: Capsule()).contentShape(Capsule())
            }.buttonStyle(.plain).accessibilityLabel("TV remote").accessibilityIdentifier("tv-remote-open")
        }
    }
}

/// Pause, skip, jump to a chapter and stop, for the video on the TV.
struct TVRemoteView: View {
    @ObservedObject var tv: TVStore
    @ObservedObject private var now: TVNow
    let close: () -> Void
    /// Where the finger is on the time bar.
    @State private var drag: Double?
    init(tv: TVStore, close: @escaping () -> Void) { self.tv = tv; now = tv.now; self.close = close }

    var body: some View {
        NavigationStack {
            Group {
                if let playing = now.playing {
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        List {
                            Section { controls(playing, at: drag ?? playing.position(at: context.date)) }.listRowBackground(Color.clear).listRowSeparator(.hidden)
                            if !playing.chapters.isEmpty { chapters(playing, at: playing.position(at: context.date)) }
                        }.listStyle(.insetGrouped).scrollContentBackground(.hidden)
                    }
                } else {
                    ContentUnavailableView("Nothing is playing on the TV", systemImage: "tv", description: now.problem.map { Text(verbatim: $0) } ?? Text("Pick a stream to start one."))
                }
            }.background(Theme.background).navigationTitle(tv.tv?.name ?? L("TV")).navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done", action: close).accessibilityIdentifier("tv-remote-done") } }
        }.tint(Theme.accent)
    }

    private func controls(_ playing: TVPlaying, at position: Double) -> some View {
        VStack(spacing: 18) {
            VStack(spacing: 4) {
                Text(verbatim: playing.title).font(.title3.weight(.bold)).lineLimit(2).accessibilityIdentifier("tv-remote-title")
                if let detail = playing.detail { Text(verbatim: detail).font(.subheadline).foregroundStyle(.secondary).lineLimit(1) }
            }.multilineTextAlignment(.center)
            if let duration = playing.duration {
                VStack(spacing: 2) {
                    Slider(value: Binding(get: { min(position, duration) }, set: { drag = $0 }), in: 0...duration) { editing in
                        if !editing, let place = drag { tv.control(.seek(place)); drag = nil }
                    }.accessibilityLabel("Place in the video").accessibilityValue(Self.time(position, of: duration)).accessibilityIdentifier("tv-remote-place")
                    HStack { Text(verbatim: Self.time(position, of: duration)); Spacer(); Text(verbatim: Self.time(duration, of: duration)) }
                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary).accessibilityHidden(true)
                }
            } else if playing.state == "loading" {
                HStack(spacing: 10) { ProgressView(); Text("Loading on the TV…").foregroundStyle(.secondary) }.font(.subheadline)
            }
            HStack(spacing: 14) {
                if !playing.chapters.isEmpty { key("backward.end.fill", L("Chapter before"), "tv-remote-chapter-before") { tv.control(.seek(playing.before(position))) } }
                key("gobackward.10", L("Back 10 seconds"), "tv-remote-back") { tv.control(.seek(position - 10)) }
                Button { tv.control(playing.isPlaying ? .pause : .resume) } label: {
                    Image(systemName: playing.isPlaying ? "pause.fill" : "play.fill").font(.title.weight(.bold)).foregroundStyle(Theme.background)
                        .frame(width: 72, height: 72).background(Theme.accent, in: Circle()).contentShape(Circle())
                }.buttonStyle(.plain).accessibilityLabel(playing.isPlaying ? "Pause" : "Play").accessibilityIdentifier("tv-remote-pause")
                key("goforward.10", L("Forward 10 seconds"), "tv-remote-forward") { tv.control(.seek(min(position + 10, playing.duration ?? .greatestFiniteMagnitude))) }
                if !playing.chapters.isEmpty {
                    let next = playing.after(position)
                    key("forward.end.fill", L("Next chapter"), "tv-remote-chapter-next") { if let next { tv.control(.seek(next)) } }.disabled(next == nil).opacity(next == nil ? 0.35 : 1)
                }
            }
            Button { tv.control(.stop); close() } label: { Label("Stop on the TV", systemImage: "stop.fill").font(.subheadline.weight(.semibold)).padding(.horizontal, 18).frame(minHeight: 44).background(Theme.secondarySurface, in: Capsule()).contentShape(Capsule()) }
                .buttonStyle(.plain).accessibilityIdentifier("tv-remote-stop")
        }.frame(maxWidth: .infinity).padding(.vertical, 6).dynamicTypeSize(...DynamicTypeSize.accessibility1)
    }
    private func key(_ symbol: String, _ label: String, _ id: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol).font(.title2.weight(.semibold)).frame(width: 48, height: 56).contentShape(Rectangle()) }
            .buttonStyle(.plain).accessibilityLabel(label).accessibilityIdentifier(id)
    }
    private func chapters(_ playing: TVPlaying, at position: Double) -> some View {
        let current = playing.chapter(at: position)
        return Section("Chapters") {
            ForEach(Array(playing.chapters.enumerated()), id: \.offset) { index, chapter in
                Button { tv.control(.seek(chapter.start)) } label: {
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: chapter.title ?? L("Chapter \(index + 1)")).font(.body.weight(index == current ? .semibold : .regular)).foregroundStyle(index == current ? Theme.accent : Color.primary)
                            Text(verbatim: Self.range(playing, index)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if index == current { Image(systemName: "play.fill").font(.caption).foregroundStyle(Theme.accent).accessibilityHidden(true) }
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityElement(children: .combine).accessibilityAddTraits(index == current ? .isSelected : []).accessibilityIdentifier("tv-remote-chapter-\(index)")
            }
        }.listRowBackground(Theme.secondarySurface)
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
        let page = UIHostingController(rootView: TVRemoteView(tv: tv) { shown?.dismiss(animated: true) })
        shown = page
        page.overrideUserInterfaceStyle = top.traitCollection.userInterfaceStyle
        page.sheetPresentationController?.detents = [.medium(), .large()]
        page.sheetPresentationController?.prefersGrabberVisible = true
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
