import Foundation
import Lexical

// Lexical's own history can only replay editor states, but the composer's attachment changes register on the same
// UndoManager and must undo together with the text they replaced (a pasted Maps link becoming a place).
// So editor edits are recorded here as state snapshots; a burst of typing collapses into one step.
@MainActor
final class ComposerUndo {
    let manager = UndoManager()
    // setEditorState sends no textViewDidChange, so the composer's placeholder and send state are refreshed here.
    var onRestore: (() -> Void)?
    private weak var editor: Editor?
    private var restoring = false
    private var lastChange = Date.distantPast
    private var removeListener: (() -> Void)?
    private static let burst: TimeInterval = 1

    init(editor: Editor) {
        self.editor = editor
        removeListener = editor.registerUpdateListener { [weak self] active, previous, dirty in
            MainActor.assumeIsolated { self?.record(previous, to: active, changed: !dirty.isEmpty) }
        }
    }

    private func record(_ previous: EditorState, to active: EditorState, changed: Bool) {
        guard changed, !restoring, !manager.isUndoing, !manager.isRedoing else { return }
        let now = Date()
        defer { lastChange = now }
        guard manager.groupingLevel > 0 || now.timeIntervalSince(lastChange) > Self.burst || !manager.canUndo else { return }
        let snapshot = previous.clone(selection: previous.selection as? RangeSelection)
        manager.registerUndo(withTarget: self) { $0.restore(snapshot) }
    }

    private func restore(_ state: EditorState) {
        guard let editor else { return }
        let current = editor.getEditorState()
        let redo = current.clone(selection: current.selection as? RangeSelection)
        restoring = true
        try? editor.setEditorState(state)
        restoring = false
        lastChange = .distantPast
        manager.registerUndo(withTarget: self) { $0.restore(redo) }
        onRestore?()
    }
}
