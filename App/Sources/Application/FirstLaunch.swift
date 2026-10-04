import GRDB
import LedgerDomain
import LedgerPersistence
import SwiftUI
import UIKit

@MainActor
enum FirstLaunch {
    static var done: Bool {
        get { UserDefaults.standard.bool(forKey: "onboarded") }
        set { UserDefaults.standard.set(newValue, forKey: "onboarded") }
    }

    private static weak var welcome: UIViewController?
    private static var observation: AnyDatabaseCancellable?
    private static var handingOff = false
    private static weak var covered: UIView?

    static func begin(in navigation: UINavigationController) {
        guard !done, let hasLedger = try? AppServices.store.hasLiveLedger() else { return }
        guard !hasLedger else {
            done = true
            return
        }
        guard let home = navigation.viewControllers.first as? HomeViewController else { return }
        if AccountModel.shared.isSignedIn { restore(home) } else { presentWelcome(over: navigation) }
    }

    static func restore(_ home: HomeViewController) {
        home.emptyMode = .restoring
        Task {
            do {
                let account = try await AccountModel.keptAccount()
                guard !done else { return }
                guard let account, !account.ledgerIds.isEmpty else { return startLocally(home) }
                let resumed = await AccountModel.resume()
                guard !done else { return }
                if (try? AppServices.store.hasLiveLedger()) == true {
                    done = true
                    home.leaveRestoring()
                } else if resumed {
                    startLocally(home)
                } else {
                    home.emptyMode = .offline
                }
            } catch {
                guard !done else { return }
                home.emptyMode = .offline
            }
        }
    }

    static func startLocally(_ home: HomeViewController) {
        guard !done else { return }
        home.hideRestoring {
            home.emptyMode = .start
            presentWelcome(over: home.navigationController ?? home)
        }
    }

    static func finish(animated: Bool = true, then completion: @escaping () -> Void = {}) {
        done = true
        observation = nil
        handingOff = false
        covered?.accessibilityElementsHidden = false
        guard let controller = welcome else { return completion() }
        welcome = nil
        controller.dismiss(animated: animated, completion: completion)
    }

    static func presentWelcome(over presenter: UIViewController) {
        guard welcome == nil else { return }
        let name = (try? AppServices.store.profile()?.displayName) ?? ""
        let home = ((presenter as? UINavigationController)?.viewControllers.first ?? presenter) as? HomeViewController
        let controller = UIHostingController(rootView: OnboardingView(name: name, onChoose: { choice, name in
            handingOff = true
            do {
                try AppServices.store.setProfileName(name)
                if choice == .daily { _ = try AppServices.store.createDaily(myName: name) }
            } catch {
                handingOff = false
                throw error
            }
        }, targetFrame: { _ in home?.leadingCardFrame() }, onFinished: { finish(animated: false) }))
        controller.modalPresentationStyle = .overFullScreen
        controller.view.backgroundColor = .clear
        controller.isModalInPresentation = true
        welcome = controller
        observation = ValueObservation.tracking { try Ledger.filter(Column("deletedAt") == nil && Column("archivedAt") == nil).fetchCount($0) }
            .start(in: AppServices.store.writer, scheduling: .immediate, onError: { _ in }) { count in
                if count > 0, !handingOff { finish() }
            }
        guard welcome != nil else { return }
        covered = presenter.view
        presenter.view.accessibilityElementsHidden = true
        presenter.afterTransition { presenter.present(controller, animated: false) }
    }
}
