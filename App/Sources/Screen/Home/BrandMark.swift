import SwiftUI
import UIKit

final class BrandMark: UIView {
    init() {
        super.init(frame: .zero)
        let seal = UIImageView(image: Self.seal())
        seal.transform = CGAffineTransform(rotationAngle: -4 * .pi / 180)
        let word = UILabel()
        word.text = "Musubicho"
        word.font = UIFont(name: "HiraMinProN-W6", size: 22)
        word.textColor = .label
        let stack = UIStackView(arrangedSubviews: [seal, word])
        stack.spacing = 9
        stack.alignment = .center
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            seal.widthAnchor.constraint(equalToConstant: 32),
            seal.heightAnchor.constraint(equalToConstant: 32),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        isAccessibilityElement = true
        accessibilityLabel = "Musubicho"
        accessibilityTraits = .header
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    private static func seal() -> UIImage {
        let size = CGSize(width: 32, height: 32)
        let image = UIGraphicsImageRenderer(size: size).image { context in
            UIColor.black.setFill()
            UIBezierPath(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: 8).fill()
            let text = NSAttributedString(string: "結", attributes: [
                .font: UIFont(name: "HiraMinProN-W6", size: 19) ?? .systemFont(ofSize: 19, weight: .bold),
                .foregroundColor: UIColor.white,
            ])
            let bounds = text.size()
            context.cgContext.setBlendMode(.destinationOut)
            text.draw(at: CGPoint(x: (size.width - bounds.width) / 2, y: (size.height - bounds.height) / 2))
        }
        return image.withTintColor(UIColor(named: "AccentColor") ?? .systemRed, renderingMode: .alwaysOriginal)
    }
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
