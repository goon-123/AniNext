import SwiftUI
import AnimeCore

/// Where the streams of this page open: on this device or on the TV. Only there once a TV is connected.
struct PlaybackDestinationPicker: View {
    @EnvironmentObject private var playback: PlaybackStore
    var body: some View {
        if let tv = playback.tv.tv {
            HStack(spacing: 8) {
                Menu {
                    Picker("Play on", selection: Binding(get: { playback.tv.isOn }, set: { playback.tv.isOn = $0 })) {
                        Label("This \(SetupDevice.name) · \(playback.player.label)", systemImage: "iphone").tag(false)
                        Label(tv.name, systemImage: "tv").tag(true)
                    }
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: playback.tv.isOn ? "tv" : "iphone").foregroundStyle(Theme.accent).accessibilityHidden(true)
                        Text("Plays on \(playback.tv.isOn ? tv.name : SetupDevice.name)").font(.subheadline.weight(.semibold)).lineLimit(1)
                        Image(systemName: "chevron.up.chevron.down").font(.caption2.weight(.bold)).foregroundStyle(.secondary).accessibilityHidden(true)
                    }.padding(.horizontal, 16).frame(maxWidth: .infinity, minHeight: 44).background(Theme.secondarySurface, in: Capsule()).contentShape(Capsule())
                }.buttonStyle(.plain).accessibilityIdentifier("playback-destination")
                TVRemoteButton(tv: playback.tv)
            }
        }
    }
}

struct TVSettingsView: View {
    @EnvironmentObject private var playback: PlaybackStore
    var body: some View { TVSettingsForm(tv: playback.tv) }
}

private struct TVSettingsForm: View {
    @ObservedObject var tv: TVStore
    @State private var found: [TVService] = []
    @State private var chosen: String?
    @State private var code = ""
    @State private var remoteCode = ""
    @State private var showsRemoteCode = false
    @State private var error: String?
    @State private var remoteError: String?
    @State private var forgetting = false
    @State private var woke = false
    private static let guide = URL(string: "https://github.com/goon-123/AniNext/blob/main/AndroidTV/README.md")!

    var body: some View {
        Form {
            if let connected = tv.tv { paired(connected) } else { pairing }
        }.navigationTitle("Play on TV").navigationBarTitleDisplayMode(.inline).accessibilityIdentifier("tv-settings")
            .onDisappear { tv.cancelRemoteSetup() }
    }

    // MARK: Connecting

    @ViewBuilder private var pairing: some View {
        Section {
            step(1, L("Install AniNext TV on your Android TV or Google TV."))
            Link("Get AniNext TV", destination: Self.guide)
            step(2, L("Open it there. It shows a code."))
            step(3, L("Point this device’s Camera app at the code and tap “Open in AniNext”."))
        } header: { Text("Connect your TV") } footer: { Text("The stream you pick then plays on the TV. This device can sleep meanwhile: the TV loads the video itself and tells AniNext where you stopped.") }
        Section {
            ForEach(found) { service in
                Button { chosen = service.id } label: {
                    HStack {
                        Label(service.name, systemImage: "tv").foregroundStyle(Color.primary)
                        Spacer()
                        if selected?.id == service.id { Image(systemName: "checkmark").foregroundStyle(Theme.accent) }
                    }.contentShape(Rectangle())
                }.accessibilityAddTraits(selected?.id == service.id ? .isSelected : [])
            }
            if found.isEmpty {
                HStack(spacing: 10) { ProgressView(); Text("Looking for a TV with AniNext TV open…").foregroundStyle(.secondary) }.font(.subheadline)
            }
            TextField("Code on the TV", text: $code).textInputAutocapitalization(.characters).autocorrectionDisabled().font(.body.monospaced())
                .accessibilityIdentifier("tv-code")
            Button { connect() } label: { working(L("Connect")) }.disabled(selected == nil || TVPairing.secret(code: code) == nil || tv.connecting)
                .accessibilityIdentifier("tv-connect")
            if let error { Text(error).font(.footnote).foregroundStyle(.orange).accessibilityIdentifier("tv-error") }
        } header: { Text("Or type the code") } footer: { Text("Both must be on the same Wi-Fi. A VPN or a guest network can keep them apart.") }
            .task {
                for await list in TVService.watch(TVPairing.service) { found = list }
            }
    }
    private var selected: TVService? { found.first { $0.id == chosen } ?? found.first }
    private func step(_ number: Int, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(verbatim: "\(number)").font(.subheadline.weight(.bold).monospacedDigit()).foregroundStyle(Theme.accent).accessibilityHidden(true)
            Text(text).font(.subheadline)
        }
    }
    @ViewBuilder private func working(_ title: String) -> some View {
        HStack { Text(title); Spacer(); if tv.connecting { ProgressView() } }
    }
    private func connect() {
        guard let service = selected, let secret = TVPairing.secret(code: code) else { return }
        error = nil
        Task {
            do { try await tv.pair(TVPairing(id: service.id, name: service.name, host: "", secret: secret), at: service.endpoint, patience: 10); code = "" }
            catch is CancellationError {} catch { self.error = error.localizedDescription }
        }
    }

    // MARK: Connected

    @ViewBuilder private func paired(_ connected: TVPairing) -> some View {
        Section {
            LabeledContent("TV", value: connected.name)
            Toggle("Play streams on the TV", isOn: $tv.isOn).accessibilityIdentifier("tv-on")
        } footer: { Text("You can also switch above the streams of an episode. Downloads always play on this device.") }
        Section {
            Picker("Audio", selection: $tv.audio) {
                Text("Same as last time").tag("")
                ForEach(TVStore.audioLanguages, id: \.self) { code in Text(verbatim: Locale.current.localizedString(forLanguageCode: code)?.capitalized(with: .current) ?? code).tag(code) }
            }.accessibilityIdentifier("tv-audio")
        } footer: { Text("When a video has several languages, the TV starts with this one. In a language you understand, only subtitles for signs and songs are shown. You can change both in the remote; another language you pick for a show stays for its next episodes.") }
        Section {
            Button { TVPages.showRemote(tv) } label: { Label("Open the remote", systemImage: "av.remote") }.accessibilityIdentifier("tv-open-remote")
        } footer: { Text("Volume, arrows, typing and the video that is on.") }
        Section {
            if tv.opensItself {
                Label("AniNext turns the TV on and opens the app", systemImage: "checkmark.circle.fill").foregroundStyle(Spotlight.finished)
                Button { wake() } label: { working(L("Try it")) }.disabled(tv.connecting).accessibilityIdentifier("tv-wake")
                if woke { Text("The TV was asked to open AniNext TV.").font(.footnote).foregroundStyle(.secondary) }
            } else if showsRemoteCode {
                TextField("Six characters on the TV", text: $remoteCode).textInputAutocapitalization(.characters).autocorrectionDisabled().font(.body.monospaced())
                    .accessibilityIdentifier("tv-remote-code")
                Button { finishRemote() } label: { working(L("Confirm")) }.disabled(!AndroidTVRemote.isCode(remoteCode) || tv.connecting)
                Button("Show a new code") { startRemote() }.disabled(tv.connecting)
            } else {
                Button { startRemote() } label: { working(L("Show a code on the TV")) }.disabled(tv.connecting).accessibilityIdentifier("tv-remote-start")
            }
            if let remoteError { Text(remoteError).font(.footnote).foregroundStyle(.orange) }
        } header: { Text("Turn on by itself") } footer: {
            Text("Without this, open AniNext TV with the TV’s remote before you play something. With it, AniNext turns the TV on and opens the app. It uses the TV’s own remote control service, like the Google TV app. The TV must stay on the network in standby: some TVs have a setting for that, often called “Quick start” or “Network standby”.")
        }
        Section {
            Button("Disconnect this TV", role: .destructive) { forgetting = true }
                .confirmationDialog("Disconnect \(connected.name)?", isPresented: $forgetting, titleVisibility: .visible) {
                    Button("Disconnect", role: .destructive) { tv.forget(); showsRemoteCode = false; remoteCode = "" }
                }
        }
    }
    private func wake() {
        remoteError = nil; woke = false
        Task { do { try await tv.wake(); woke = true } catch is CancellationError {} catch { remoteError = error.localizedDescription } }
    }
    private func startRemote() {
        remoteError = nil; remoteCode = ""
        Task {
            do { try await tv.showRemoteCode(); showsRemoteCode = true }
            catch is CancellationError {} catch { remoteError = error.localizedDescription; showsRemoteCode = false }
        }
    }
    private func finishRemote() {
        remoteError = nil
        Task {
            do { try await tv.finishRemote(code: remoteCode); showsRemoteCode = false; remoteCode = "" }
            catch is CancellationError {} catch { remoteError = error.localizedDescription }
        }
    }
}

/// Asks before AniNext connects to a TV whose code was opened, over whatever page is open:
/// a link on a website could look the same.
struct TVPairingPrompt: ViewModifier {
    @ObservedObject var tv: TVStore
    func body(content: Content) -> some View {
        content.onChange(of: tv.offered) { _, offer in
            guard let offer else { return }
            tv.offered = nil
            TVPages.alert(L("Connect to \(offer.name)?"), L("Streams you play on the TV are sent to it, with their private links. Only connect to a TV you’re looking at."), action: L("Connect")) {
                Task {
                    do {
                        try await tv.pair(offer)
                        if tv.opensItself { TVPages.alert(L("\(offer.name) is connected"), L("Streams now play there.")) } else { TVPages.offerSetup(tv, after: offer.name) }
                    } catch is CancellationError {} catch { TVPages.alert(L("\(offer.name) isn’t connected"), error.localizedDescription) }
                }
            }
        }.onAppear { tv.started = { [weak tv] in if let tv { TVPages.showRemote(tv) } } }
    }
}
