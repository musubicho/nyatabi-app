import SwiftUI
import UIKit

final class OnboardingViewController: UIHostingController<OnboardingView> {
    init(name: String, avatar: String?, onChoose: @escaping (WelcomeView.Choice, String, String?) throws -> Void,
         onFinished: @escaping () -> Void) {
        super.init(rootView: OnboardingView(name: name, avatar: avatar, onChoose: onChoose, onFinished: onFinished))
        rootView.onPickAvatar = { [weak self] name, selection, onPick in
            guard let self else { return }
            AvatarPickerViewController.present(from: self, name: name, selection: selection, onPick: onPick)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }
}
