import Lexical
import LexicalMarkdown
import UIKit

extension ChatComposerView {
    var markdown: String {
        let exported = (try? ComposerMarkdown.exporter.export(input.editor)) ?? input.text ?? ""
        return exported.trimmingCharacters(in: CharacterSet(charactersIn: " \t\n"))
    }

    var isBlank: Bool { (input.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    // Restores a sent message with its formatting; text that does not parse stays as typed.
    func setMarkdown(_ markdown: String) {
        guard !markdown.isEmpty else { return text = "" }
        let applied = (try? input.editor.update {
            guard let root = getRoot() else { return }
            let nodes = try ComposerMarkdown.importer.generateNodes(markdown)
            for child in root.getChildren() { try child.remove() }
            try root.append(nodes)
            _ = try root.selectEnd()
        }) != nil
        if !applied { input.text = markdown }
        update()
    }

    // Replaces the @query being typed at the end of the text with the chosen name, leaving the rest of the document as it is.
    @discardableResult
    func completeMention(_ name: String) -> Bool {
        let shown = (input.text ?? "") as NSString
        let at = shown.range(of: "@", options: .backwards)
        guard at.location != NSNotFound else { return false }
        let range = NSRange(location: at.location, length: shown.length - at.location)
        return input.performProgrammaticUpdate(replacing: range) { try $0.insertText("@\(name) ") }
    }

    @objc func textViewDidChangeSelection(_ textView: UITextView) { fullScreen.refreshFormats() }
}
