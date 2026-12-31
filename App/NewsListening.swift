import SwiftUI
import AVFoundation
import MediaPlayer
import AnimeCore

/// Reads headlines aloud with the device's own voice, also while the screen is off.
@MainActor final class NewsListening: NSObject, ObservableObject {
    static let shared = NewsListening()
    @Published private(set) var current: NewsArticle?
    @Published private(set) var paused = false
    private var queue: [NewsArticle] = []
    private var voice: AVSpeechSynthesizer?
    /// The words being spoken. Late word about earlier ones is ignored.
    private var spoken: AVSpeechUtterance?
    private var remoteReady = false
    var isLast: Bool { current.map { $0.id == queue.last?.id } ?? true }
    /// UI tests look at the bar without making a sound.
    private static let isSilent: Bool = {
        #if DEBUG
        return ProcessInfo.processInfo.arguments.contains { $0.hasPrefix("--ui-") }
        #else
        return false
        #endif
    }()

    func start(_ articles: [NewsArticle]) {
        guard !articles.isEmpty else { return }
        queue = Array(articles.prefix(30))
        if !Self.isSilent {
            try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio)
            try? AVAudioSession.sharedInstance().setActive(true)
            prepareRemote()
        }
        speak(queue[0])
    }
    func togglePause() {
        guard current != nil else { return }
        paused.toggle()
        if paused { voice?.pauseSpeaking(at: .word) } else {
            try? AVAudioSession.sharedInstance().setActive(true)
            // Nothing is left to go on with after a call or another app's sound.
            if voice?.continueSpeaking() != true, !Self.isSilent, let current { speak(current) }
        }
        announce()
    }
    func next() {
        guard let current, let index = queue.firstIndex(where: { $0.id == current.id }), index + 1 < queue.count else { stop(); return }
        speak(queue[index + 1])
    }
    func stop() {
        spoken = nil; queue = []; current = nil; paused = false
        voice?.stopSpeaking(at: .immediate)
        guard !Self.isSilent else { return }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
    private func speak(_ article: NewsArticle) {
        current = article; paused = false
        guard !Self.isSilent else { return }
        // The voice is made once it is needed, and again for each story after a skip.
        spoken = nil
        voice?.stopSpeaking(at: .immediate)
        let voice = voice ?? AVSpeechSynthesizer()
        voice.delegate = self; self.voice = voice
        let words = AVSpeechUtterance(string: [article.title, article.summary].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ". "))
        words.voice = AVSpeechSynthesisVoice(language: "en-US")
        words.postUtteranceDelay = 0.6
        spoken = words
        voice.speak(words)
        announce()
    }
    fileprivate func finished(_ words: ObjectIdentifier) {
        guard let spoken, ObjectIdentifier(spoken) == words else { return }
        next()
    }
    /// The headline and its controls on the lock screen.
    private func announce() {
        guard !Self.isSilent, let current else { return }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = [MPMediaItemPropertyTitle: current.title, MPMediaItemPropertyArtist: current.source.label,
                                                           MPNowPlayingInfoPropertyPlaybackRate: paused ? 0.0 : 1.0]
    }
    private func prepareRemote() {
        guard !remoteReady else { return }
        remoteReady = true
        let center = MPRemoteCommandCenter.shared()
        func on(_ command: MPRemoteCommand, _ act: @escaping @MainActor (NewsListening) -> Void) {
            command.addTarget { _ in
                Task { @MainActor in let listening = NewsListening.shared; if listening.current != nil { act(listening) } }
                return .success
            }
        }
        on(center.playCommand) { if $0.paused { $0.togglePause() } }
        on(center.pauseCommand) { if !$0.paused { $0.togglePause() } }
        on(center.togglePlayPauseCommand) { $0.togglePause() }
        on(center.nextTrackCommand) { $0.next() }
        NotificationCenter.default.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { note in
            let began = (note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt).flatMap(AVAudioSession.InterruptionType.init) == .began
            Task { @MainActor in let listening = NewsListening.shared; if began, listening.current != nil, !listening.paused { listening.togglePause() } }
        }
    }
}

extension NewsListening: AVSpeechSynthesizerDelegate {
    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        let words = ObjectIdentifier(utterance)
        Task { @MainActor in NewsListening.shared.finished(words) }
    }
}

/// What is being read aloud, above the tab bar on every page until it is stopped.
struct NewsListeningBar: View {
    @ObservedObject private var listening = NewsListening.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        ZStack {
            if let story = listening.current {
                HStack(spacing: 4) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(listening.paused ? "Paused" : "Reading aloud").font(.caption.weight(.semibold)).foregroundStyle(Theme.accent)
                        Text(story.title).font(.subheadline.weight(.semibold)).lineLimit(1).accessibilityIdentifier("news-listening-title")
                    }.frame(maxWidth: .infinity, alignment: .leading)
                    control(listening.paused ? "play.fill" : "pause.fill", listening.paused ? L("Go on reading") : L("Pause"), "news-listening-pause") { listening.togglePause() }
                    control("forward.fill", L("Next headline"), "news-listening-next") { listening.next() }.disabled(listening.isLast).opacity(listening.isLast ? 0.35 : 1)
                    control("xmark", L("Stop reading"), "news-listening-stop") { listening.stop() }
                }.padding(.leading, 18).padding(.trailing, 6).padding(.vertical, 6).frame(maxWidth: 520)
                    .background(.regularMaterial, in: Capsule()).overlay { Capsule().strokeBorder(Spotlight.line) }
                    .shadow(color: .black.opacity(0.25), radius: 14, y: 6).padding(.horizontal, 14)
                    .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                    .accessibilityElement(children: .contain).accessibilityIdentifier("news-listening")
            }
        }.animation(AppMotion.content(reduceMotion), value: listening.current?.id).dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }
    private func control(_ symbol: String, _ label: String, _ id: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol).font(.body.weight(.semibold)).frame(width: 44, height: 44).contentShape(Circle()) }
            .buttonStyle(.plain).accessibilityLabel(label).accessibilityIdentifier(id)
    }
}
