import SwiftUI
import UIKit

final class BrandMark: UIView {
    init() {
        super.init(frame: .zero)
        let mark = UIImage(named: "Wordmark")
        let word = UIImageView(image: mark)
        word.tintColor = .label
        word.contentMode = .scaleAspectFit
        word.translatesAutoresizingMaskIntoConstraints = false
        addSubview(word)
        let dot = UIImageView(image: UIImage(named: "WordmarkDot"))
        dot.tintColor = .accent
        dot.contentMode = .scaleAspectFit
        dot.translatesAutoresizingMaskIntoConstraints = false
        addSubview(dot)
        NSLayoutConstraint.activate([
            dot.leadingAnchor.constraint(equalTo: word.leadingAnchor),
            dot.trailingAnchor.constraint(equalTo: word.trailingAnchor),
            dot.topAnchor.constraint(equalTo: word.topAnchor),
            dot.bottomAnchor.constraint(equalTo: word.bottomAnchor),
            word.leadingAnchor.constraint(equalTo: leadingAnchor),
            // Optical lift: the lowercase mass sits in the x-height and reads low next to the 44pt glass buttons.
            word.topAnchor.constraint(equalTo: topAnchor, constant: -1.5),
            word.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -1.5),
            word.heightAnchor.constraint(equalToConstant: 26),
            word.widthAnchor.constraint(equalTo: word.heightAnchor, multiplier: mark.map { $0.size.width / max($0.size.height, 1) } ?? 3.27),
        ])
        #if DEBUG
        let showsSample = DeveloperMode.isSandbox && PromoScene.launched == nil
        #else
        let showsSample = DeveloperMode.isSandbox
        #endif
        if showsSample {
            let chip = SampleChip()
            chip.translatesAutoresizingMaskIntoConstraints = false
            addSubview(chip)
            NSLayoutConstraint.activate([
                chip.leadingAnchor.constraint(equalTo: word.trailingAnchor, constant: Spacing.s),
                chip.trailingAnchor.constraint(equalTo: trailingAnchor),
                chip.centerYAnchor.constraint(equalTo: word.centerYAnchor),
            ])
            accessibilityValue = String(localized: "Sample")
        } else {
            word.trailingAnchor.constraint(equalTo: trailingAnchor).isActive = true
        }
        isAccessibilityElement = true
        accessibilityLabel = Brand.name
        accessibilityIdentifier = "brand-mark"
        accessibilityTraits = .header
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }
}

private final class SampleChip: UIView {
    init() {
        super.init(frame: .zero)
        let label = UILabel()
        label.text = String(localized: "Sample")
        label.font = .appPreferredFont(forTextStyle: .caption2).withWeight(.semibold)
        label.textColor = UIColor(Color.matcha)
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        backgroundColor = UIColor(Color.matcha).withAlphaComponent(0.14)
        layer.cornerRadius = 6
        layer.cornerCurve = .continuous
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Spacing.s),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Spacing.s),
            label.topAnchor.constraint(equalTo: topAnchor, constant: 2),
            label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -2),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }
}

private extension UIFont {
    func withWeight(_ weight: UIFont.Weight) -> UIFont {
        UIFont.systemFont(ofSize: pointSize, weight: weight)
    }
}

extension UIButton {
    @MainActor func showProfile(name: String, avatar: String?) {
        // 44pt glass platter; 36 leaves a 4pt gap around the avatar.
        let side: CGFloat = 36
        let renderer = ImageRenderer(content: AvatarBadge(name: name, avatar: avatar, size: side)
            .environment(\.colorScheme, traitCollection.userInterfaceStyle == .dark ? .dark : .light))
        renderer.scale = traitCollection.displayScale
        setImage(renderer.uiImage?.withRenderingMode(.alwaysOriginal), for: .normal)
        frame.size = CGSize(width: side, height: side)
    }
}
