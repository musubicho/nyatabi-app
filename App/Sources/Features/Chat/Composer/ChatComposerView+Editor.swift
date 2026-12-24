import Lexical
import LexicalMarkdown
import UIKit

extension ChatComposerView {
    private static let importer = MarkdownImporter(
        elements: [.heading, .quote, .bulletList, .orderedList],
        formats: [("***", [.bold, .italic]), ("___", [.bold, .italic]), ("**", [.bold]), ("__", [.bold]),
                  ("*", [.italic]), ("_", [.italic]), ("~~", [.strikethrough])],
        importsCode: false,
        importsLinks: true
    )

    var markdown: String {
        let exported = (try? MarkdownExporter.gfm.export(input.editor)) ?? input.text ?? ""
        return exported.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var isBlank: Bool { (input.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    // Restores a sent message with its formatting; text that does not parse stays as typed.
    func setMarkdown(_ markdown: String) {
        guard !markdown.isEmpty else { return text = "" }
        let applied = (try? input.editor.update {
            guard let root = getRoot() else { return }
            let nodes = try Self.importer.generateNodes(markdown)
            for child in root.getChildren() { try child.remove() }
            try root.append(nodes)
            _ = try root.selectEnd()
        }) != nil
        if !applied { input.text = markdown }
        update()
    }
}
