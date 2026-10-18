import UIKit

@MainActor
enum SpreadArrangement {
    // The arrangement API ships only in the iOS 27.1 SDK; older toolchains compile this out and keep the single stack.
    static var isAvailable: Bool {
        #if compiler(>=6.4.2)
        if #available(iOS 27.1, *) { return true }
        #endif
        return false
    }

    static func make(primary: UIViewController, secondary: UIViewController) -> UIViewController? {
        #if compiler(>=6.4.2)
        guard #available(iOS 27.1, *) else { return nil }
        let arrangement = UIArrangementViewController()
        arrangement.updateArrangement(.split.axes(.horizontal))
        arrangement.setViewController(primary, for: .primary)
        arrangement.setViewController(secondary, for: .secondary)
        return arrangement
        #else
        return nil
        #endif
    }

    static func fold(in view: UIView) -> CGRect? {
        #if compiler(>=6.4.2)
        if #available(iOS 27.1, *) {
            return view.reservedRegions(kind: .division, options: .includeInactive).first?.frame
        }
        #endif
        return nil
    }
}
