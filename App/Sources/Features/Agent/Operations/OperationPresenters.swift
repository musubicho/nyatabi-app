import LedgerDomain
import UIKit

// The chat page showing each conversation, for operations that need system UI: they use the chat the request came from, never the
// operation's own screen, which may not be open.
@MainActor
enum OperationPresenters {
    private static let pages = NSMapTable<NSString, UIViewController>.strongToWeakObjects()

    static func register(_ page: UIViewController, conversationId: EntityID) {
        pages.setObject(page, forKey: conversationId.description as NSString)
    }

    static func presenter(for conversationId: EntityID) -> UIViewController? {
        guard let page = pages.object(forKey: conversationId.description as NSString), page.viewIfLoaded?.window != nil else { return nil }
        return page
    }
}
