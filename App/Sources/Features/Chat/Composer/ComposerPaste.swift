import Lexical
import LexicalHTML
import LexicalMarkdown
import UIKit
import UniformTypeIdentifiers

enum ComposerMarkdown {
    static let importer = MarkdownImporter(
        elements: [.heading, .quote, .bulletList, .orderedList],
        formats: [("***", [.bold, .italic]), ("___", [.bold, .italic]), ("**", [.bold]), ("__", [.bold]),
                  ("*", [.italic]), ("_", [.italic]), ("~~", [.strikethrough])],
        importsCode: false,
        importsLinks: true
    )
    static let paste = RichPaste(html: .gfm, markdown: importer, exporter: .gfm)
    static let richTypes = [UTType.html.identifier, UTType.rtf.identifier, PasteboardReader.markdownType, PasteboardReader.lexicalType]

    // Pasted content can carry formats the composer has no control for; they become plain text so what is sent matches what is shown.
    static func dropUnofferedFormats(in editor: Editor) {
        func visit(_ node: Node) throws {
            if let code = node as? CodeNode { return try flatten(code) }
            if let text = node as? TextNode {
                var format = text.getFormat()
                guard format.code || format.underline || format.highlight || format.subScript || format.superScript else { return }
                format.code = false
                format.underline = false
                format.highlight = false
                format.subScript = false
                format.superScript = false
                _ = try text.setFormat(format: format)
            }
            for child in (node as? ElementNode)?.getChildren() ?? [] { try visit(child) }
        }
        try? editor.update {
            for child in getRoot()?.getChildren() ?? [] { try visit(child) }
        }
    }

    private static func flatten(_ code: CodeNode) throws {
        var anchor: Node = code
        for line in code.getTextContent().components(separatedBy: "\n") {
            let paragraph = createParagraphNode()
            if !line.isEmpty { try paragraph.append([createTextNode(text: line)]) }
            anchor = try anchor.insertAfter(nodeToInsert: paragraph)
        }
        try code.remove()
    }
}

// The editor is touched only on the main actor; the pasted content is parsed off it on a headless peer.
private final class ComposerPasteJob: @unchecked Sendable {
    let editor: Editor
    init(_ editor: Editor) { self.editor = editor }
}

extension ComposerTextView {
    @objc func pastePlainText(_ sender: Any?) {
        pasteContent(from: pasteboard, plainTextOnly: true)
    }

    // Read straight from the pasteboard, in PasteboardReader's order: Lexical, Markdown, HTML (or RTF), then plain text.
    static func sources(in pasteboard: UIPasteboard, plainTextOnly: Bool) -> [PasteSource] {
        func string(_ type: String) -> String? {
            guard let data = pasteboard.data(forPasteboardType: type) else { return pasteboard.value(forPasteboardType: type) as? String }
            return String(data: data, encoding: .utf8) ?? String(data: data, encoding: .utf16)
        }
        var sources: [PasteSource] = []
        if !plainTextOnly {
            if let lexical = string(PasteboardReader.lexicalType) { sources.append(PasteSource(kind: .lexical, text: lexical)) }
            if let markdown = string(PasteboardReader.markdownType) { sources.append(PasteSource(kind: .markdown, text: markdown)) }
            if let html = string(UTType.html.identifier) ?? pasteboard.data(forPasteboardType: UTType.rtf.identifier).flatMap(html(fromRTF:)) {
                sources.append(PasteSource(kind: .html, text: html))
            }
        }
        if let plain = pasteboard.string, !plain.isEmpty { sources.append(PasteSource(kind: .plain, text: plain)) }
        return sources
    }

    private static func html(fromRTF data: Data) -> String? {
        guard let attributed = try? NSAttributedString(data: data, options: [.documentType: NSAttributedString.DocumentType.rtf], documentAttributes: nil),
              let html = try? attributed.data(from: NSRange(location: 0, length: attributed.length),
                                              documentAttributes: [.documentType: NSAttributedString.DocumentType.html]) else { return nil }
        return String(data: html, encoding: .utf8)
    }

    func pasteContent(from pasteboard: UIPasteboard, plainTextOnly: Bool) {
        guard isEditable else { return }
        unmarkText()
        let job = ComposerPasteJob(editor)
        let plain = plainTextOnly || ((try? ComposerMarkdown.paste.prefersPlainText(in: editor)) ?? false)
        let sources = Self.sources(in: pasteboard, plainTextOnly: plain)
        pasteTask = Task { @MainActor [weak self] in
            let trial = await Task.detached { try? ComposerMarkdown.paste.trial(sources, for: job.editor) }.value
            guard let self, let trial, isEditable,
                  delegate?.textView?(self, shouldChangeTextIn: selectedRange, replacementText: trial.markdown) != false,
                  (try? ComposerMarkdown.paste.insert(trial, into: editor)) != nil else { return }
            ComposerMarkdown.dropUnofferedFormats(in: editor)
            delegate?.textViewDidChange?(self)
        }
    }
}

extension ChatComposerView {
    @objc func textView(_ textView: UITextView, editMenuForTextIn range: NSRange, suggestedActions: [UIMenuElement]) -> UIMenu? {
        guard input.pasteboard.hasStrings, input.canPerformAction(#selector(UIResponderStandardEditActions.paste(_:)), withSender: nil) else {
            return UIMenu(children: suggestedActions)
        }
        let plain = UIAction(title: String(localized: "Paste as Plain Text")) { [weak self] _ in self?.input.pastePlainText(nil) }
        return UIMenu(children: [plain] + suggestedActions)
    }
}
