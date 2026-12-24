import Lexical
import LexicalLinkPlugin
import LexicalListPlugin
import LexicalMarkdown
import UIKit

final class ComposerTextView: TextView {
    var pasteboard = UIPasteboard.general
    var onPaste: ((UIPasteboard) -> Bool)?
    var acceptsPastedImages: (() -> Bool)?
    private lazy var undo = {
        let undo = ComposerUndo(editor: editor)
        undo.onRestore = { [weak self] in
            guard let self else { return }
            delegate?.textViewDidChange?(self)
        }
        return undo
    }()
    var pasteTask: Task<Void, Never>?

    static func makeEditorView() -> LexicalView {
        let theme = Theme()
        theme.indentSize = 22
        theme.root = [.font: UIFont.appPreferredFont(forTextStyle: .body), .foregroundColor: UIColor.label]
        theme.quote = [
            .paddingHead: 12.0,
            .quoteCustomDrawing: QuoteCustomDrawingAttributes(barColor: .separator, barWidth: 3, rounded: true, barInsets: .zero),
        ]
        setContentFonts(of: theme, body: .appPreferredFont(forTextStyle: .body))
        // Code is not a format the composer offers, so backticks stay literal.
        let shortcuts = MarkdownShortcutPlugin(blocks: [.heading, .bulletList, .orderedList, .quote],
                                               formats: [(.bold, "**"), (.italic, "*"), (.strikethrough, "~~")])
        let config = EditorConfig(theme: theme, plugins: [ListPlugin(), LinkPlugin(), shortcuts])
        let view = LexicalView(editorConfig: config, featureFlags: FeatureFlags(proxyTextViewInputDelegate: true), textViewType: ComposerTextView.self)
        _ = view.composerInput.undo
        return view
    }

    // Headings stay one step above the body, like the transcript's titles.
    private static func setContentFonts(of theme: Theme, body: UIFont) {
        let heading = UIFont.systemFont(ofSize: body.pointSize * 20 / 17, weight: .semibold)
        for tag in ["h1", "h2", "h3", "h4", "h5", "h6"] {
            theme.setValue(.heading, forSubtype: tag, value: [.font: heading])
        }
    }

    override var font: UIFont? {
        didSet {
            guard let font, (editor.getTheme().root?[.font] as? UIFont) != font else { return }
            editor.getTheme().root?[.font] = font
            Self.setContentFonts(of: editor.getTheme(), body: font)
            try? editor.update { editor.dirtyType = .fullReconcile }
        }
    }

    override var textColor: UIColor? {
        didSet {
            guard let textColor else { return }
            editor.getTheme().root?[.foregroundColor] = textColor
        }
    }

    override var undoManager: UndoManager? { undo.manager }

    // A plain-text view offers Paste only for text; an image on the pasteboard also counts when the composer takes photos.
    override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        // UITextView asks the general pasteboard; the composer reads its own, so the menu must too.
        if action == #selector(paste(_:)) {
            if pasteboard.hasImages, acceptsPastedImages?() == true { return true }
            return isEditable && (pasteboard.hasStrings || pasteboard.hasURLs || pasteboard.contains(pasteboardTypes: ComposerMarkdown.richTypes))
        }
        return super.canPerformAction(action, withSender: sender)
    }

    override func paste(_ sender: Any?) {
        if onPaste?(pasteboard) == true { return }
        pasteContent(from: pasteboard, plainTextOnly: false)
    }
}

extension LexicalView {
    var composerInput: ComposerTextView {
        guard let input = textView as? ComposerTextView else { preconditionFailure("The composer editor view is created with ComposerTextView") }
        return input
    }
}
