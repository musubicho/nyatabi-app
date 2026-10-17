import SwiftUI
import UIKit

final class OnboardingViewController: FoldHostingController<OnboardingView> {
    init(name: String, avatar: String?, startPage: Int = 0, focusesName: Bool = false, onChoose: @escaping (WelcomeView.Choice, String, String?) throws -> Void,
         onFinished: @escaping () -> Void) {
        let fold = DisplayFold()
        super.init(fold: fold, rootView: OnboardingView(name: name, avatar: avatar, fold: fold, startPage: startPage, focusesName: focusesName, onChoose: onChoose, onFinished: onFinished))
        rootView.onPickAvatar = { [weak self] name, selection, onPick in
            guard let self else { return }
            AvatarPickerViewController.present(from: self, name: name, selection: selection, onPick: onPick)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }
}
