import SwiftUI
import UIKit

extension HomeViewController {
    func showRestoring(animated: Bool) {
        restoringSince = .now
        guard restoringScreen == nil else {
            restoring.done = false
            return
        }
        restoring = RestoringModel()
        let controller = UIHostingController(rootView: RestoringScreen(model: restoring))
        controller.modalPresentationStyle = .fullScreen
        controller.modalTransitionStyle = .crossDissolve
        restoringScreen = controller
        let presenter = navigationController ?? self
        presenter.afterTransition { presenter.present(controller, animated: animated) }
    }

    func hideRestoring(then completion: @escaping () -> Void = {}) {
        guard let controller = restoringScreen else { return completion() }
        restoringScreen = nil
        controller.afterTransition { controller.dismiss(animated: true, completion: completion) }
    }

    func leaveRestoring() {
        switch emptyMode {
        case .restoring:
            emptyMode = .restored
            let hold = max(1, 1.2 - Date.now.timeIntervalSince(restoringSince))
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(hold))
                if self?.emptyMode == .restored { self?.emptyMode = .start }
            }
        case .offline: emptyMode = .start
        case .start, .restored: break
        }
    }

    func leadingCardFrame() -> CGRect? {
        collectionView.layoutIfNeeded()
        guard let cell = collectionView.cellForItem(at: IndexPath(item: 0, section: 0)) else { return nil }
        return cell.convert(cell.bounds, to: nil)
    }
}

extension UIViewController {
    func afterTransition(_ action: @escaping () -> Void) {
        guard let coordinator = transitionCoordinator ?? presentedViewController?.transitionCoordinator else { return action() }
        coordinator.animate(alongsideTransition: nil) { _ in action() }
    }
}
