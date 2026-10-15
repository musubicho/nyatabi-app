import UIKit

extension ChatCardParts {
    static func noted(_ view: UIView, _ text: String?) -> UIView {
        guard let text else { return view }
        let column = UIStackView(arrangedSubviews: [view, note(text)])
        column.axis = .vertical
        column.spacing = Spacing.s
        return column
    }
}
