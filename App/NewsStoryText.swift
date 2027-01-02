import SwiftUI
import UIKit
import AnimeCore

/// Text of a story where any part can be selected: hold a word and move the two
/// handles. SwiftUI's own selection only takes a whole text on an iPhone, so the
/// paragraphs between two pictures are one text view.
struct NewsSelectableText: UIViewRepresentable {
    struct Style: Equatable {
        var size: CGFloat
        var bold = false
        var spacing: CGFloat
        var ink: Color
        var accent: Color
    }
    let blocks: [NewsStoryBody.Block]
    let style: Style
    /// Looks for an anime with the selected words.
    let find: (String) -> Void
    @Environment(\.openURL) private var openURL

    init(_ blocks: [NewsStoryBody.Block], style: Style, find: @escaping (String) -> Void) { self.blocks = blocks; self.style = style; self.find = find }

    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeUIView(context: Context) -> UITextView {
        let view = UITextView()
        view.isEditable = false; view.isSelectable = true; view.isScrollEnabled = false
        view.backgroundColor = .clear
        view.textContainerInset = .zero; view.textContainer.lineFragmentPadding = 0
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        view.delegate = context.coordinator
        return view
    }
    func updateUIView(_ view: UITextView, context: Context) {
        context.coordinator.open = { openURL($0) }
        context.coordinator.find = find
        let ink = UIColor(cgColor: style.ink.resolve(in: context.environment).cgColor)
        let accent = UIColor(cgColor: style.accent.resolve(in: context.environment).cgColor)
        let text = Self.text(blocks, style: style, ink: ink, accent: accent)
        // The same text again would take a selection away.
        guard context.coordinator.shown != text else { return }
        context.coordinator.shown = text
        view.linkTextAttributes = [.foregroundColor: accent]; view.tintColor = accent
        view.attributedText = text
    }
    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UITextView, context: Context) -> CGSize? {
        guard let width = proposal.width, width > 0, width.isFinite else { return nil }
        return CGSize(width: width, height: ceil(uiView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height))
    }

    nonisolated static func runs(of block: NewsStoryBody.Block) -> [NewsStoryBody.Run] {
        switch block {
        case .heading(let runs), .paragraph(let runs), .item(let runs), .quote(let runs): return runs
        case .pictures, .video: return []
        }
    }
    private static func text(_ blocks: [NewsStoryBody.Block], style: Style, ink: UIColor, accent: UIColor) -> NSAttributedString {
        let whole = NSMutableAttributedString()
        for (index, block) in blocks.enumerated() {
            let paragraph = NSMutableParagraphStyle()
            paragraph.lineSpacing = style.spacing
            let last = index == blocks.count - 1
            paragraph.paragraphSpacing = last ? 0 : 16
            let piece = NSMutableAttributedString()
            if case .item = block {
                let indent = style.size * 1.1
                paragraph.headIndent = indent; paragraph.tabStops = [NSTextTab(textAlignment: .natural, location: indent)]
                piece.append(NSAttributedString(string: "•\t", attributes: [.font: font(style, bold: false, italic: false), .foregroundColor: accent]))
            }
            for run in runs(of: block) {
                var attributes: [NSAttributedString.Key: Any] = [.font: font(style, bold: run.bold, italic: run.italic), .foregroundColor: ink]
                if run.struck { attributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
                if let link = run.link { attributes[.link] = link; attributes[.foregroundColor] = accent }
                // A line break inside a paragraph doesn't start a new one.
                piece.append(NSAttributedString(string: run.text.replacingOccurrences(of: "\n", with: "\u{2028}"), attributes: attributes))
            }
            if !last { piece.append(NSAttributedString(string: "\n", attributes: [.font: font(style, bold: false, italic: false)])) }
            piece.addAttribute(.paragraphStyle, value: paragraph, range: NSRange(location: 0, length: piece.length))
            whole.append(piece)
        }
        return whole
    }
    private static func font(_ style: Style, bold: Bool, italic: Bool) -> UIFont {
        let font = UIFont.systemFont(ofSize: style.size, weight: bold || style.bold ? .bold : .regular)
        guard italic, let slanted = font.fontDescriptor.withSymbolicTraits(font.fontDescriptor.symbolicTraits.union(.traitItalic)) else { return font }
        return UIFont(descriptor: slanted, size: style.size)
    }

    final class Coordinator: NSObject, UITextViewDelegate {
        var open: (URL) -> Void = { _ in }
        var find: (String) -> Void = { _ in }
        var shown: NSAttributedString?
        func textView(_ textView: UITextView, editMenuForTextIn range: NSRange, suggestedActions: [UIMenuElement]) -> UIMenu? {
            let whole = textView.text as NSString
            guard range.length > 0, NSMaxRange(range) <= whole.length else { return nil }
            let words = whole.substring(with: range)
            guard words.contains(where: \.isLetter) else { return nil }
            // First, so it stands in the menu without scrolling it.
            let look = UIAction(title: L("Find anime"), image: UIImage(systemName: "magnifyingglass")) { [weak self] _ in self?.find(words) }
            return UIMenu(children: [look] + suggestedActions)
        }
        /// The page decides where a link goes: another story stays in the app.
        func textView(_ textView: UITextView, primaryActionFor textItem: UITextItem, defaultAction: UIAction) -> UIAction? {
            guard case .link(let url) = textItem.content else { return defaultAction }
            return UIAction { [weak self] _ in self?.open(url) }
        }
        /// Its own menu would open the link outside the app.
        func textView(_ textView: UITextView, menuConfigurationFor textItem: UITextItem, defaultMenu: UIMenu) -> UITextItem.MenuConfiguration? { nil }
    }
}
