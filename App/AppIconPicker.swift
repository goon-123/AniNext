import SwiftUI
import UIKit
import AnimeCore

/// The icons that come with the app. Each has a light, dark and tinted version,
/// and a small copy named "…Preview": an app icon can't be drawn inside the app.
/// A new one needs both sets in Assets.xcassets and its name in project.yml.
enum AppIconChoice: String, CaseIterable, Identifiable {
    case bookshelf = "AppIcon"
    case turningPage = "IconTurningPage"
    case twoPages = "IconTwoPages"
    case books = "IconBooks"
    case volumes = "IconVolumes"
    var id: String { rawValue }
    var label: String {
        switch self {
        case .bookshelf: return "Bookshelf"
        case .turningPage: return "Turning page"
        case .twoPages: return "Two pages"
        case .books: return "Books"
        case .volumes: return "Volumes"
        }
    }
    /// Written after each change, so views that show the current icon redraw.
    static let changedKey = "app.icon.shown"
    @MainActor static var current: AppIconChoice {
        UIApplication.shared.alternateIconName.flatMap(AppIconChoice.init(rawValue:)) ?? .bookshelf
    }
}

struct AppIconImage: View {
    let icon: AppIconChoice
    let size: CGFloat
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: size * 0.225, style: .continuous)
        Image(icon.rawValue + "Preview").resizable().frame(width: size, height: size).clipShape(shape)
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

/// Which icon stands on the home screen. iOS confirms each change itself.
struct AppIconSection: View {
    @State private var current = AppIconChoice.current
    @State private var problem: String?
    var body: some View {
        if UIApplication.shared.supportsAlternateIcons {
            Section {
                HStack(spacing: 0) {
                    ForEach(AppIconChoice.allCases) { icon in
                        let on = icon == current
                        Button { choose(icon) } label: {
                            AppIconImage(icon: icon, size: 50).padding(4)
                                .overlay { RoundedRectangle(cornerRadius: 15, style: .continuous).stroke(on ? Theme.accent : .clear, lineWidth: 2.5) }
                                .frame(maxWidth: .infinity).contentShape(Rectangle())
                        }.accessibilityLabel(icon.label).accessibilityIdentifier("app-icon-" + icon.rawValue).accessibilityAddTraits(on ? .isSelected : [])
                    }
                }.padding(.vertical, 6)
                    // One list row: without a style of its own, any button in it takes every tap.
                    .buttonStyle(.borderless)
                    .settingsAnchor(.appIcon, announces: false)
            } header: { Text("App icon") } footer: {
                Text(problem ?? "\(current.label). Each icon also has a dark and a tinted version, which follow your home screen.")
            }
            .onAppear { current = .current }
        }
    }
    private func choose(_ icon: AppIconChoice) {
        guard icon != .current else { return }
        problem = nil
        UIApplication.shared.setAlternateIconName(icon == .bookshelf ? nil : icon.rawValue) { error in
            Task { @MainActor in
                current = .current
                UserDefaults.standard.set(current.rawValue, forKey: AppIconChoice.changedKey)
                if error != nil { problem = "iOS didn't change the icon. Try again in a moment." }
            }
        }
    }
}
