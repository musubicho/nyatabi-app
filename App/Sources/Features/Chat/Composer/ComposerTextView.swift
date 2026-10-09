import UIKit

final class ComposerTextView: UITextView {
    var onPaste: (([NSItemProvider], String?) -> Bool)?

    override func paste(_ sender: Any?) {
        if onPaste?(UIPasteboard.general.itemProviders, UIPasteboard.general.string) == true { return }
        super.paste(sender)
    }
}
