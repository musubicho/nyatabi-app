import UIKit

@MainActor extension ChatCardParts {
    static func noted(_ view: UIView, _ text: String?) -> UIView {
        guard let text else { return view }
        let column = UIStackView(arrangedSubviews: [view, note(text)])
        column.axis = .vertical
        column.spacing = Spacing.s
        return column
    }

    static func disableButtons(in view: UIView) {
        for subview in view.subviews {
            if let button = subview as? UIButton { button.isEnabled = false } else { disableButtons(in: subview) }
        }
    }
}
