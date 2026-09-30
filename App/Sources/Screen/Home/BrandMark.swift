import SwiftUI
import UIKit

final class BrandMark: UIView {
    init() {
        super.init(frame: .zero)
        let word = UILabel()
        word.text = "Musubicho"
        word.font = UIFont(name: "HiraMinProN-W6", size: 22)
        word.textColor = .label
        word.translatesAutoresizingMaskIntoConstraints = false
        addSubview(word)
        NSLayoutConstraint.activate([
            word.leadingAnchor.constraint(equalTo: leadingAnchor),
            word.trailingAnchor.constraint(equalTo: trailingAnchor),
            word.topAnchor.constraint(equalTo: topAnchor),
            word.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        isAccessibilityElement = true
        accessibilityLabel = "Musubicho"
        accessibilityTraits = .header
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }
}

extension UIButton {
    @MainActor func showProfile(name: String, avatar: String?) {
        let renderer = ImageRenderer(content: AvatarBadge(name: name, avatar: avatar, size: 30)
            .environment(\.colorScheme, traitCollection.userInterfaceStyle == .dark ? .dark : .light))
        renderer.scale = traitCollection.displayScale
        setImage(renderer.uiImage?.withRenderingMode(.alwaysOriginal), for: .normal)
        frame.size = CGSize(width: 30, height: 30)
    }
}
