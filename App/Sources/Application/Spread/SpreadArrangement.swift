import UIKit

@MainActor
enum SpreadArrangement {
    // Build with the iOS 27.1 SDK or later; older OS versions keep the single stack.
    static var isAvailable: Bool {
        if #available(iOS 27.1, *) { return true }
        return false
    }

    static func make(primary: UIViewController, secondary: UIViewController) -> UIViewController? {
        guard #available(iOS 27.1, *) else { return nil }
        let arrangement = UIArrangementViewController()
        arrangement.updateArrangement(.split.axes(.horizontal))
        arrangement.setViewController(primary, for: .primary)
        arrangement.setViewController(secondary, for: .secondary)
        return arrangement
    }

    static func fold(in view: UIView) -> CGRect? {
        if #available(iOS 27.1, *) {
            return view.reservedRegions(kind: .division, options: .includeInactive).first?.frame
        }
        return nil
    }
}
