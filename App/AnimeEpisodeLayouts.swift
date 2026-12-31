import SwiftUI
import UIKit
import AnimeCore

/// What can be done with one episode, the same in every layout.
struct EpisodeActions {
    let number: Int
    let watched: Bool
    let released: Bool
    let canTrack: Bool
    let signedIn: Bool
    let play: () -> Void
    let setWatched: (Bool) -> Void
    var state: String { watched ? L("Watched") : (released ? L("Unwatched") : L("Not yet aired")) }
    var playLabel: String { watched ? L("Replay episode \(number)") : L("Find streams for episode \(number)") }
}

/// Holding an episode, in every layout.
struct EpisodeMenu: View {
    let actions: EpisodeActions
    var body: some View {
        if actions.released {
            Button(actions.watched ? "Replay episode" : "Find streams", systemImage: actions.watched ? "arrow.counterclockwise" : "play.fill", action: actions.play)
            if actions.signedIn {
                Section {
                    Button(actions.watched ? "Mark unwatched" : "Mark watched", systemImage: actions.watched ? "circle" : "checkmark.circle") {
                        actions.setWatched(!actions.watched)
                    }.disabled(!actions.canTrack)
                        .accessibilityIdentifier(actions.watched ? "episode-unwatch-\(actions.number)" : "episode-mark-watched-\(actions.number)")
                } header: {
                    Text(actions.watched ? "Progress becomes \(max(0, actions.number - 1)) watched" : "Watched through episode \(actions.number)")
                }
            } else {
                Button("Connect AniList", systemImage: "person.crop.circle") { actions.setWatched(true) }.disabled(!actions.canTrack)
            }
        } else { Label("Not yet aired", systemImage: "clock") }
    }
}

/// "Dec 28, 2026, 24 min" and the rating, on one line where it fits.
private struct EpisodeFacts: View {
    let episode: AnimeEpisodeMetadata
    var body: some View {
        let facts = [episode.dateLabel, episode.runtime.map { L("\($0) min") }, episode.filler ? L("Filler") : (episode.recap ? L("Recap") : nil)]
            .compactMap { $0 }.joined(separator: ", ")
        if !facts.isEmpty || episode.rating != nil {
            (Text(facts) + rating(after: !facts.isEmpty)).font(.footnote).foregroundStyle(.secondary).monospacedDigit()
        }
    }
    private func rating(after facts: Bool) -> Text {
        guard let rating = episode.rating else { return Text(verbatim: "") }
        let star = Text(Image(systemName: "star.fill")).foregroundStyle(Theme.highlight)
        let value = Text(" " + rating.formatted(.number.precision(.fractionLength(1))))
        return Text(verbatim: facts ? "   " : "") + star + value
    }
}

private struct EpisodePicture: View {
    let episode: AnimeEpisodeMetadata
    let watched: Bool
    let size: CGFloat
    var body: some View {
        ArtworkImage(url: episode.imageURL, pointSize: size) { $0.resizable().scaledToFill() } placeholder: {
            // The number alone, in the middle: play and the check mark have the corners.
            ZStack {
                LinearGradient(colors: [Theme.accent.opacity(0.35), Color.indigo.opacity(0.2), Theme.surface], startPoint: .topLeading, endPoint: .bottomTrailing)
                Text(verbatim: String(episode.number)).font(.system(size: size > 200 ? 60 : 27, weight: .bold, design: .rounded))
                    .monospacedDigit().lineLimit(1).minimumScaleFactor(0.5).foregroundStyle(Theme.accent).padding(.horizontal, 30)
            }
        }.opacity(watched ? 0.5 : 1).accessibilityHidden(true)
    }
}

/// Play and "Mark watched" as capsules, under an unfolded episode.
private struct EpisodeButtons: View {
    let actions: EpisodeActions
    /// Nil when the picture plays already.
    var playTitle: String?
    var markTitle = L("Mark watched")
    var body: some View {
        HStack(spacing: 8) {
            if let playTitle {
                Button(action: actions.play) {
                    capsule(playTitle, actions.watched ? "arrow.counterclockwise" : "play.fill", fill: Theme.accent, ink: Theme.onAccent)
                }.buttonStyle(.plain).accessibilityLabel(actions.playLabel).accessibilityIdentifier("episode-details-play-\(actions.number)")
            }
            if actions.watched {
                Label("Watched", systemImage: "checkmark.circle.fill").font(.subheadline.weight(.semibold)).foregroundStyle(StatusPalette.green)
                    .frame(minHeight: 44).padding(.horizontal, 6).accessibilityIdentifier("episode-watched-\(actions.number)")
            } else {
                Button { actions.setWatched(true) } label: {
                    if actions.signedIn { capsule(markTitle, "checkmark", fill: Theme.secondarySurface, ink: .primary) }
                    else { capsule(L("Connect AniList"), "person.crop.circle", fill: Theme.secondarySurface, ink: .primary) }
                }.buttonStyle(.plain).disabled(!actions.canTrack).accessibilityIdentifier("episode-mark-\(actions.number)")
            }
            Spacer(minLength: 0)
        }
    }
    private func capsule(_ title: String, _ symbol: String, fill: Color, ink: Color) -> some View {
        Label(title, systemImage: symbol).font(.subheadline.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.8)
            .foregroundStyle(ink).padding(.horizontal, 16).frame(minHeight: 44).background(fill, in: Capsule()).contentShape(Capsule())
    }
}

// MARK: Slim rows

/// One episode with a small picture. The picture plays, the words unfold the summary.
struct SlimEpisodeRow: View {
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let episode: AnimeEpisodeMetadata
    let actions: EpisodeActions
    /// The next one to watch, on a light tint.
    let next: Bool
    @State private var open = false
    private var width: CGFloat { sizeClass == .regular ? 160 : 134 }
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if textSize.isAccessibilitySize { VStack(alignment: .leading, spacing: 10) { picture; words } }
            else { HStack(spacing: 13) { picture; words } }
            if open { details.transition(.opacity) }
        }.padding(.vertical, 11).frame(maxWidth: .infinity, alignment: .leading)
            .background { if next { RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Theme.accent.opacity(0.1)).padding(.horizontal, -10) } }
            .overlay(alignment: .bottom) { if !next { Rectangle().fill(Theme.border).frame(height: 1).allowsHitTesting(false) } }
            .animation(AppMotion.content(reduceMotion), value: actions.watched)
            .contentShape(Rectangle())
            .contentShape(.contextMenuPreview, RoundedRectangle(cornerRadius: 18, style: .continuous))
            .contextMenu { EpisodeMenu(actions: actions) }
            .accessibilityElement(children: .contain).accessibilityIdentifier("episode-row-\(episode.number)")
    }
    private var picture: some View {
        Button(action: actions.play) {
            EpisodePicture(episode: episode, watched: actions.watched, size: width)
                .frame(width: width, height: width * 9 / 16).clipped()
                .overlay(alignment: .bottomLeading) {
                    Image(systemName: actions.released ? (actions.watched ? "arrow.counterclockwise" : "play.fill") : "clock")
                        .font(.system(size: 12, weight: .bold)).foregroundStyle(.white)
                        .frame(width: 28, height: 28).background(.black.opacity(0.6), in: Circle()).padding(7)
                }
                .overlay(alignment: .topTrailing) {
                    if actions.watched {
                        Image(systemName: "checkmark.circle.fill").font(.system(size: 20, weight: .semibold))
                            .symbolRenderingMode(.palette).foregroundStyle(.white, Color(uiColor: .systemGreen)).padding(6)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous)).contentShape(Rectangle())
        }.buttonStyle(.plain).disabled(!actions.released)
            .accessibilityLabel(actions.playLabel).accessibilityIdentifier("episode-play-\(episode.number)")
    }
    private var words: some View {
        Button { withAnimation(AppMotion.content(reduceMotion)) { open.toggle() } } label: {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(episode.heading).font(.callout.weight(.semibold)).foregroundStyle(actions.watched ? Color.secondary : Color.primary).lineLimit(open ? nil : 2)
                    EpisodeFacts(episode: episode)
                }.multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.down").font(.footnote.weight(.bold)).foregroundStyle(.secondary)
                    .rotationEffect(.degrees(open ? 180 : 0)).frame(width: 24)
            }.frame(minHeight: 60).contentShape(Rectangle())
        }.buttonStyle(.plain)
            .accessibilityValue(actions.state + (open ? L(", unfolded") : "")).accessibilityHint(open ? "Folds the summary" : "Unfolds the summary")
            .accessibilityAction(named: Text(actions.watched ? "Mark unwatched" : "Mark watched")) {
                if actions.canTrack { actions.setWatched(!actions.watched) }
            }
            .accessibilityIdentifier("episode-open-\(episode.number)")
    }
    private var details: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(episode.overview ?? L("No summary for this episode.")).font(.subheadline).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if actions.released { EpisodeButtons(actions: actions, playTitle: actions.watched ? L("Replay") : L("Play")) }
        }.padding(.top, 10)
    }
}

// MARK: Numbers

/// Every episode as its number with the chosen one on top, for long series.
struct EpisodeNumbersView: View {
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Released episodes, first to last.
    let numbers: [Int]
    let newest: Bool
    let watched: Int
    let signedIn: Bool
    let episode: AnimeEpisodeMetadata
    let choose: (Int) -> Void
    let actions: (Int) -> EpisodeActions
    /// The part looked at, when it isn't the one with the chosen episode.
    @State private var part: ClosedRange<Int>?
    @State private var text = ""
    @State private var expanded = false
    @State private var taps = 0
    @FocusState private var typing: Bool
    private var last: Int { numbers.last ?? 0 }
    private var parts: [ClosedRange<Int>] {
        let all = EpisodeNumberRanges.ranges(through: last)
        return newest ? all.reversed() : all
    }
    private var shownPart: ClosedRange<Int> {
        part ?? EpisodeNumberRanges.range(holding: episode.number, through: last) ?? 1...max(1, last)
    }
    var body: some View {
        let shown = numbers.filter(shownPart.contains)
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                Text(signedIn ? "\(min(watched, last)) of \(last) watched" : "Pick an episode")
                    .font(.subheadline.weight(.semibold)).monospacedDigit().frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier("episode-numbers-progress")
                numberField
            }
            chosen.background(ChosenEpisodeReveal(taps: taps).accessibilityHidden(true))
            if parts.count > 1 { partPicker }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 52), spacing: 8)], spacing: 8) {
                ForEach(newest ? shown.reversed() : shown, id: \.self) { cell($0) }
            }.accessibilityElement(children: .contain).accessibilityIdentifier("episode-numbers")
        }
        .onChange(of: text) { _, value in
            let digits = String(value.filter(\.isNumber).prefix(5))
            if digits != value { text = digits; return }
            if let number = Int(digits), numbers.contains(number) { pick(number) }
        }
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) { if typing { Spacer(); Button("Done") { typing = false }.fontWeight(.semibold) } }
        }
        .sensoryFeedback(.selection, trigger: taps)
    }
    private func pick(_ number: Int) {
        withAnimation(AppMotion.content(reduceMotion)) { part = nil; expanded = false; choose(number) }
    }
    private var numberField: some View {
        HStack(spacing: 7) {
            Image(systemName: "number").font(.footnote.weight(.semibold)).foregroundStyle(.secondary).accessibilityHidden(true)
            TextField("Go to", text: $text).keyboardType(.numberPad).focused($typing).monospacedDigit()
                .staysAboveKeyboard(typing, text: text).accessibilityLabel("Go to an episode").accessibilityIdentifier("episode-number-field")
        }.padding(.horizontal, 14).frame(width: 124).frame(minHeight: 44).background(Theme.secondarySurface, in: Capsule())
    }

    // The chosen episode
    private var chosen: some View {
        let one = actions(episode.number)
        return Group {
            if sizeClass == .regular {
                HStack(alignment: .top, spacing: 0) { picture(one).frame(width: 340, height: 192).clipped(); words(one) }
            } else {
                VStack(alignment: .leading, spacing: 0) { picture(one).frame(maxWidth: .infinity).frame(height: 190).clipped(); words(one) }
            }
        }.background(Theme.surface).clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(Theme.border).allowsHitTesting(false) }
            .contextMenu { EpisodeMenu(actions: one) }
            .accessibilityElement(children: .contain).accessibilityIdentifier("episode-chosen")
    }
    private func picture(_ one: EpisodeActions) -> some View {
        Button(action: one.play) {
            // The picture fills whatever room it gets and never widens the card.
            Color.clear.overlay { EpisodePicture(episode: episode, watched: false, size: 400) }.clipped()
                .overlay(alignment: .bottomTrailing) {
                    Image(systemName: one.watched ? "arrow.counterclockwise" : "play.fill").font(.title3.weight(.bold)).foregroundStyle(Theme.onAccent)
                        .frame(width: 54, height: 54).background(Theme.accent, in: Circle()).padding(14)
                }.contentShape(Rectangle())
        }.buttonStyle(.plain).disabled(!one.released).accessibilityLabel(one.playLabel).accessibilityIdentifier("episode-play-\(one.number)")
    }
    private func words(_ one: EpisodeActions) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(episode.heading).font(.title3.weight(.bold)).fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader).accessibilityIdentifier("episode-chosen-title")
            EpisodeFacts(episode: episode)
            if let overview = episode.overview {
                Button { withAnimation(AppMotion.content(reduceMotion)) { expanded.toggle() } } label: {
                    Text(overview).font(.subheadline).foregroundStyle(.secondary).lineLimit(expanded ? nil : 3)
                        .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityHint(expanded ? "Shortens the summary" : "Shows the whole summary")
            }
            EpisodeButtons(actions: one, markTitle: one.number > watched + 1 ? L("Mark watched up to here") : L("Mark watched")).padding(.top, 4)
        }.padding(16).frame(maxWidth: .infinity, alignment: .leading)
    }

    // The numbers
    private var partPicker: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(parts, id: \.lowerBound) { range in
                        let on = range == shownPart
                        Button { withAnimation(AppMotion.content(reduceMotion)) { part = range } } label: {
                            Text(verbatim: "\(range.lowerBound)–\(range.upperBound)").font(.subheadline.weight(.semibold)).monospacedDigit()
                                .foregroundStyle(on ? Theme.onAccent : Color.primary).padding(.horizontal, 16).frame(minHeight: 44)
                                .background(on ? Theme.accent : Theme.secondarySurface, in: Capsule()).contentShape(Capsule())
                        }.buttonStyle(.plain).id(range.lowerBound)
                            .accessibilityLabel("Episodes \(range.lowerBound) to \(range.upperBound)").accessibilityAddTraits(on ? .isSelected : [])
                            .accessibilityIdentifier("episode-part-\(range.lowerBound)")
                    }
                }.padding(.horizontal, 20)
            }.padding(.horizontal, -20)
                .onAppear { proxy.scrollTo(shownPart.lowerBound, anchor: .center) }
                .onChange(of: shownPart) { _, range in withAnimation(AppMotion.content(reduceMotion)) { proxy.scrollTo(range.lowerBound, anchor: .center) } }
        }
    }
    private func cell(_ number: Int) -> some View {
        let on = number == episode.number, seen = number <= watched
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        return Button { taps += 1; pick(number) } label: {
            Text(verbatim: String(number)).font(.body.weight(.semibold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
                .foregroundStyle(on ? Theme.onAccent : (seen ? StatusPalette.green : Color.primary)).padding(.horizontal, 3)
                .frame(maxWidth: .infinity, minHeight: 50)
                .background { shape.fill(on ? AnyShapeStyle(Theme.accent) : (seen ? AnyShapeStyle(StatusPalette.green.opacity(0.18)) : AnyShapeStyle(Theme.secondarySurface))) }
                .overlay { if number == watched + 1 && !on { shape.strokeBorder(Theme.accent, lineWidth: 2) } }
                .contentShape(Rectangle())
        }.buttonStyle(.plain).contextMenu { EpisodeMenu(actions: actions(number)) }
            .accessibilityLabel(L("Episode \(number)") + (seen ? L(", watched") : (number == watched + 1 ? L(", next") : "")))
            .accessibilityAddTraits(on ? .isSelected : []).accessibilityIdentifier("episode-number-\(number)")
    }
}

/// Moves the page so the chosen episode shows again after a number further down was tapped.
private struct ChosenEpisodeReveal: UIViewRepresentable {
    let taps: Int
    func makeUIView(context: Context) -> Probe { let view = Probe(); view.taps = taps; return view }
    func updateUIView(_ view: Probe, context: Context) {
        guard view.taps != taps else { return }
        view.taps = taps; view.reveal()
    }
    final class Probe: UIView {
        var taps = 0
        init() { super.init(frame: .zero); isUserInteractionEnabled = false; isAccessibilityElement = false }
        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
        /// Only when the episode's top is under the bar and the list's own toolbar.
        func reveal() {
            DispatchQueue.main.async { [weak self] in
                guard let self, let window = self.window else { return }
                var parent = self.superview
                while let view = parent, !(view is UIScrollView) { parent = view.superview }
                guard let scroll = parent as? UIScrollView else { return }
                var responder: UIResponder? = self
                while let next = responder, !(next is UIViewController) { responder = next.next }
                let inset = (responder as? UIViewController)?.view.safeAreaInsets.top ?? 0
                let top = max(inset, window.safeAreaInsets.top) + 66
                let y = self.convert(self.bounds, to: nil).minY
                guard y < top - 1 else { return }
                let place = max(-scroll.adjustedContentInset.top, scroll.contentOffset.y + y - top)
                scroll.setContentOffset(CGPoint(x: scroll.contentOffset.x, y: place), animated: !UIAccessibility.isReduceMotionEnabled)
            }
        }
    }
}
