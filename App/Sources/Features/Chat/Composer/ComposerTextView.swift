import UIKit

final class ComposerTextView: UITextView {
    var pasteboard = UIPasteboard.general
    var onPaste: ((UIPasteboard) -> Bool)?
    var acceptsPastedImages: (() -> Bool)?

    // A plain-text view offers Paste only for text; an image on the pasteboard also counts when the composer takes photos.
    override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        if action == #selector(paste(_:)), pasteboard.hasImages, acceptsPastedImages?() == true { return true }
        return super.canPerformAction(action, withSender: sender)
    }

    override func paste(_ sender: Any?) {
        if onPaste?(pasteboard) == true { return }
        super.paste(sender)
    }
}
