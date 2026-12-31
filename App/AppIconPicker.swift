import SwiftUI
import UIKit
import AnimeCore

/// The icons that come with the app: five designs, each in its own look and in
/// six colors. The colored ones are drawn by Tools/AppIcons/make.cjs, which also
/// lists them in project.yml. Each has a small copy named "…Preview", because an
/// app icon can't be drawn inside the app.
struct AppIconChoice: Equatable {
    enum Design: String, CaseIterable, Identifiable {
        case bookshelf = "Bookshelf", turningPage = "TurningPage", twoPages = "TwoPages", books = "Books", volumes = "Volumes"
        var id: String { rawValue }
        var label: String {
            switch self {
            case .bookshelf: return L("Bookshelf")
            case .turningPage: return L("Turning page")
            case .twoPages: return L("Two pages")
            case .books: return L("Books")
            case .volumes: return L("Volumes")
            }
        }
    }
    enum Tint: String, CaseIterable, Identifiable {
        /// The design's first look, which turns dark on a dark home screen.
        case original = "", cream = "Cream", red = "Red", yellow = "Yellow", green = "Green", blue = "Blue", black = "Black"
        var id: String { rawValue }
        var label: String { self == .original ? L("Original") : tr(rawValue) }
        /// The icon's background, the same as in Tools/AppIcons/make.cjs.
        var color: Color? {
            switch self {
            case .original: return nil
            case .cream: return Color(red: 0.969, green: 0.949, blue: 0.918)
            case .red: return Color(red: 1, green: 0.341, blue: 0.278)
            case .yellow: return Color(red: 1, green: 0.824, blue: 0.247)
            case .green: return Color(red: 0.090, green: 0.251, blue: 0.227)
            case .blue: return Color(red: 0.122, green: 0.110, blue: 0.267)
            case .black: return Color(red: 0.071, green: 0.071, blue: 0.082)
            }
        }
    }
    var design = Design.bookshelf
    var tint = Tint.original

    /// Its name in Assets.xcassets.
    var name: String { design == .bookshelf && tint == .original ? "AppIcon" : "Icon" + design.rawValue + tint.rawValue }
    var label: String { design.label + (tint == .original ? "" : ", " + tint.label.lowercased()) }
    init(design: Design = .bookshelf, tint: Tint = .original) { self.design = design; self.tint = tint }
    init?(name: String) {
        for design in Design.allCases {
            for tint in Tint.allCases where AppIconChoice(design: design, tint: tint).name == name {
                self.init(design: design, tint: tint); return
            }
        }
        return nil
    }
    /// Written after each change, so views that show the current icon redraw.
    static let changedKey = "app.icon.shown"
    @MainActor static var current: AppIconChoice {
        UIApplication.shared.alternateIconName.flatMap { AppIconChoice(name: $0) } ?? AppIconChoice()
    }
}

struct AppIconImage: View {
    let icon: AppIconChoice
    let size: CGFloat
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: size * 0.225, style: .continuous)
        Image(icon.name + "Preview").resizable().frame(width: size, height: size).clipShape(shape)
            .overlay { shape.strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5) }
            .accessibilityHidden(true)
    }
}

/// The icon in use, for the row on Settings' first page.
struct CurrentAppIcon: View {
    @AppStorage(AppIconChoice.changedKey) private var shown = ""
    // iOS knows the icon; the saved name only says that it changed.
    var body: some View { AppIconImage(icon: .current, size: 30).id(shown) }
}

/// Which icon stands on the home screen: a design and a color, tried out here
/// and put on the home screen with one button, so iOS asks for a look once.
struct AppIconSection: View {
    @State private var current = AppIconChoice.current
    @State private var picked = AppIconChoice.current
    @State private var changing = false
    @State private var problem: String?
    var body: some View {
        if UIApplication.shared.supportsAlternateIcons {
            Section {
                VStack(spacing: 18) {
                    HStack(spacing: 16) {
                        AppIconImage(icon: picked, size: 84)
                        VStack(alignment: .leading, spacing: 10) {
                            Text(picked.label).font(.headline).accessibilityIdentifier("app-icon-picked")
                            if picked == current && problem == nil {
                                Label("On your home screen", systemImage: "checkmark").font(.subheadline).foregroundStyle(.secondary)
                                    .frame(minHeight: 36).accessibilityIdentifier("app-icon-in-use")
                            } else {
                                Button { use(picked) } label: {
                                    Text(changing ? "Changing…" : "Use this icon").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.onAccent)
                                        .padding(.horizontal, 16).frame(minHeight: 36).background(Theme.accent, in: Capsule()).contentShape(Capsule())
                                }.disabled(changing).accessibilityIdentifier("app-icon-use")
                            }
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }
                    HStack(spacing: 0) {
                        ForEach(AppIconChoice.Design.allCases) { design in
                            let on = design == picked.design
                            Button { pick(AppIconChoice(design: design, tint: picked.tint)) } label: {
                                AppIconImage(icon: AppIconChoice(design: design, tint: picked.tint), size: 50).padding(4)
                                    .overlay { RoundedRectangle(cornerRadius: 15, style: .continuous).stroke(on ? Theme.accent : .clear, lineWidth: 2.5) }
                                    .frame(maxWidth: .infinity).contentShape(Rectangle())
                            }.accessibilityLabel(design.label).accessibilityIdentifier("app-icon-design-" + design.rawValue).accessibilityAddTraits(on ? .isSelected : [])
                        }
                    }
                    HStack(spacing: 0) {
                        ForEach(AppIconChoice.Tint.allCases) { tint in
                            let on = tint == picked.tint
                            Button { pick(AppIconChoice(design: picked.design, tint: tint)) } label: {
                                swatch(tint).frame(width: 30, height: 30).padding(4)
                                    .overlay { Circle().stroke(on ? Theme.accent : .clear, lineWidth: 2.5) }
                                    .frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle())
                            }.accessibilityLabel(tint.label).accessibilityIdentifier("app-icon-color-" + tint.label).accessibilityAddTraits(on ? .isSelected : [])
                        }
                    }
                }.padding(.vertical, 8)
                    // One list row: without a style of its own, any button in it takes every tap.
                    .buttonStyle(.borderless)
                    .settingsAnchor(.appIcon, announces: false)
            } header: { Text("App icon") } footer: {
                Text(problem ?? (picked.tint == .original ? L("Original turns dark when your home screen is dark. The colors stay as they are.")
                                 : L("This color stays when your home screen is dark.")))
            }
            .onAppear { current = .current; if !changing { picked = current } }
        }
    }
    /// The first choice is half light and half dark, like what it does.
    @ViewBuilder private func swatch(_ tint: AppIconChoice.Tint) -> some View {
        Group {
            if let color = tint.color { Circle().fill(color) }
            else { Circle().fill(LinearGradient(stops: [.init(color: .white, location: 0.5), .init(color: Color(white: 0.1), location: 0.5)], startPoint: .topLeading, endPoint: .bottomTrailing)) }
        }.overlay { Circle().strokeBorder(Color.primary.opacity(0.22), lineWidth: 1) }
    }
    private func pick(_ icon: AppIconChoice) { picked = icon; problem = nil }
    /// iOS sometimes answers that it is busy, also right after another change, so
    /// a failed change is tried twice more before anyone hears of it.
    private func use(_ icon: AppIconChoice) {
        guard !changing else { return }
        changing = true; problem = nil
        Task {
            defer { changing = false }
            let name = icon.tint == .original && icon.design == .bookshelf ? nil : icon.name
            var failure: Error?
            for attempt in 0..<3 {
                if attempt > 0 { try? await Task.sleep(for: .milliseconds(600)) }
                do { try await UIApplication.shared.setAlternateIconName(name); failure = nil; break } catch { failure = error }
            }
            current = .current
            UserDefaults.standard.set(current.name, forKey: AppIconChoice.changedKey)
            if let failure { problem = L("iOS didn't change the icon: \(failure.localizedDescription) Try again in a moment.") }
        }
    }
}
