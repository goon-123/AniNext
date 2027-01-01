import SwiftUI
import AnimeCore

enum NewsLineSpacing: String, CaseIterable, Identifiable {
    case tight, normal, wide
    var id: String { rawValue }
    var label: String { switch self { case .tight: return L("Tight"); case .normal: return L("Normal"); case .wide: return L("Wide") } }
    var points: CGFloat { switch self { case .tight: return 1; case .normal: return 4; case .wide: return 10 } }
}
/// The paper a story is on. Auto is the app's own theme.
enum NewsPaper: String, CaseIterable, Identifiable {
    case app, light, sepia, dark
    var id: String { rawValue }
    var label: String { switch self { case .app: return L("Auto"); case .light: return L("Light"); case .sepia: return L("Sepia"); case .dark: return L("Dark") } }
    var background: Color {
        switch self {
        case .app: return Theme.background
        case .light: return .white
        case .sepia: return Color(red: 0.953, green: 0.902, blue: 0.812)
        case .dark: return .black
        }
    }
    var ink: Color {
        switch self {
        case .app: return .primary
        case .light: return Color(white: 0.08)
        case .sepia: return Color(red: 0.24, green: 0.18, blue: 0.118)
        case .dark: return Color(white: 0.92)
        }
    }
    var quietInk: Color { self == .app ? .secondary : ink.opacity(0.68) }
    var accent: Color {
        switch self {
        case .app: return Theme.accent
        case .light, .sepia: return Color(red: 0.541, green: 0.298, blue: 0.125)
        case .dark: return Color(red: 0.973, green: 0.784, blue: 0.643)
        }
    }
    var onAccent: Color { switch self { case .app: return Theme.onAccent; case .light, .sepia: return .white; case .dark: return Color(red: 0.16, green: 0.1, blue: 0.06) } }
    /// Nil is what the app shows at the moment.
    var scheme: ColorScheme? { switch self { case .app: return nil; case .light, .sepia: return .light; case .dark: return .dark } }
}

/// How stories look, the same for every story.
struct NewsTextLook: DynamicProperty {
    static let sizes = 0.8...1.6
    static let keys = ["news.text.size", "news.text.spacing", "news.text.paper"]
    @AppStorage("news.text.size") var size = 1.0
    @AppStorage("news.text.spacing") var spacing = NewsLineSpacing.normal
    @AppStorage("news.text.paper") var paper = NewsPaper.app
    @Environment(\.dynamicTypeSize) private var typeSize
    /// On top of the text size of the device, not in place of it.
    func font(_ style: UIFont.TextStyle, _ weight: Font.Weight = .regular) -> Font { .system(size: points(style), weight: weight) }
    func points(_ style: UIFont.TextStyle) -> CGFloat {
        let traits = UITraitCollection(preferredContentSizeCategory: UIContentSizeCategory(typeSize))
        return UIFont.preferredFont(forTextStyle: style, compatibleWith: traits).pointSize * CGFloat(size)
    }
}

private struct NewsPaperStyle: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    let paper: NewsPaper
    func body(content: Content) -> some View {
        content
            .foregroundStyle(paper.ink, paper.quietInk)
            .background(paper.background.ignoresSafeArea())
            .environment(\.colorScheme, paper.scheme ?? scheme)
            .tint(paper.accent)
            .toolbarColorScheme(paper.scheme, for: .navigationBar)
            .toolbarBackground(paper.background, for: .navigationBar)
    }
}
extension View { func newsPaper(_ paper: NewsPaper) -> some View { modifier(NewsPaperStyle(paper: paper)) } }

/// Opens low on the screen, so the story above shows each change.
struct NewsTextOptionsView: View {
    @Environment(\.dismiss) private var dismiss
    private var look = NewsTextLook()
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack {
                    Text("Text options").font(.headline)
                    Spacer()
                    Button("Done") { dismiss() }.accessibilityIdentifier("news-text-done")
                }
                VStack(alignment: .leading, spacing: 8) {
                    Text("Text size").font(.subheadline).foregroundStyle(.secondary)
                    HStack(spacing: 14) {
                        Image(systemName: "textformat.size.smaller").accessibilityHidden(true)
                        Slider(value: look.$size, in: NewsTextLook.sizes, step: 0.1).accessibilityLabel("Text size").accessibilityIdentifier("news-text-size")
                        Image(systemName: "textformat.size.larger").accessibilityHidden(true)
                    }
                }
                VStack(alignment: .leading, spacing: 8) {
                    Text("Space between lines").font(.subheadline).foregroundStyle(.secondary)
                    Picker("Space between lines", selection: look.$spacing) { ForEach(NewsLineSpacing.allCases) { Text($0.label).tag($0) } }
                        .pickerStyle(.segmented).accessibilityIdentifier("news-text-spacing")
                }
                VStack(alignment: .leading, spacing: 8) {
                    Text("Page").font(.subheadline).foregroundStyle(.secondary)
                    HStack(spacing: 10) { ForEach(NewsPaper.allCases) { paper in choice(paper) } }
                }
            }.padding(20)
        }.scrollBounceBehavior(.basedOnSize)
            .presentationDetents([.height(330), .large]).presentationBackgroundInteraction(.enabled(upThrough: .height(330)))
    }
    private func choice(_ paper: NewsPaper) -> some View {
        let chosen = look.paper == paper
        return Button { look.paper = paper } label: {
            Text(paper.label).font(.callout.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.7).foregroundStyle(paper.ink)
                .frame(maxWidth: .infinity, minHeight: 46).background(paper.background, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay { RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(chosen ? Theme.accent : Color.primary.opacity(0.2), lineWidth: chosen ? 3 : 1) }
                .contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(chosen ? .isSelected : []).accessibilityIdentifier("news-paper-\(paper.rawValue)")
    }
}
