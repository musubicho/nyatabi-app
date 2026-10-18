import SwiftUI
import UIKit

@MainActor @Observable
final class DisplayFold {
    var region: CGRect?
    // SwiftUI folds the keyboard into its safe area; UIKit's bottom inset leaves it out, so layout that must not jump with the keyboard reads this.
    var restingBottomInset: CGFloat?

    func update(in view: UIView) {
        #if compiler(>=6.4.2)
        if #available(iOS 27.1, *) {
            // Inactive regions are included because a fully open Duo reports its fold as inactive.
            guard let frame = view.reservedRegions(kind: .division, options: .includeInactive).first?.frame,
                  frame != region else { return }
            region = frame
        }
        #endif
    }
}

class FoldHostingController<Content: View>: UIHostingController<Content> {
    let fold: DisplayFold

    init(fold: DisplayFold, rootView: Content) {
        self.fold = fold
        super.init(rootView: rootView)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        fold.update(in: view)
        if fold.restingBottomInset != view.safeAreaInsets.bottom { fold.restingBottomInset = view.safeAreaInsets.bottom }
    }

    // Reserved regions are still empty during the first layout pass and nothing reports when they arrive.
    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        fold.update(in: view)
    }
}
