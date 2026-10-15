import SwiftUI
import UIKit

enum AppTypography {
    static let maximumCategory = UIContentSizeCategory.extraExtraExtraLarge
    static let maximumSize = DynamicTypeSize.xxxLarge

    static func traits(_ source: UITraitCollection? = nil) -> UITraitCollection {
        let source = source ?? .current
        return UITraitCollection(traitsFrom: [source, UITraitCollection(preferredContentSizeCategory: min(source.preferredContentSizeCategory, maximumCategory))])
    }

    static func baseFont(_ style: UIFont.TextStyle) -> UIFont {
        UIFont.preferredFont(forTextStyle: style, compatibleWith: UITraitCollection(preferredContentSizeCategory: .large))
    }
}

extension UIFont {
    static func appPreferredFont(forTextStyle style: TextStyle, compatibleWith traits: UITraitCollection? = nil) -> UIFont {
        preferredFont(forTextStyle: style, compatibleWith: AppTypography.traits(traits))
    }
}

extension UIFontMetrics {
    func appScaledFont(for font: UIFont, maximumPointSize: CGFloat = .greatestFiniteMagnitude, compatibleWith traits: UITraitCollection? = nil) -> UIFont {
        scaledFont(for: font, maximumPointSize: maximumPointSize, compatibleWith: AppTypography.traits(traits))
    }

    func appScaledValue(for value: CGFloat, compatibleWith traits: UITraitCollection? = nil) -> CGFloat {
        scaledValue(for: value, compatibleWith: AppTypography.traits(traits))
    }
}

@MainActor
final class AppTypographyScene: NSObject {
    private weak var scene: UIWindowScene?

    init(_ scene: UIWindowScene) {
        self.scene = scene
        super.init()
        apply(scene.traitCollection.preferredContentSizeCategory)
        NotificationCenter.default.addObserver(self, selector: #selector(contentSizeChanged), name: UIContentSizeCategory.didChangeNotification, object: nil)
    }

    private func apply(_ requested: UIContentSizeCategory) {
        scene?.traitOverrides.preferredContentSizeCategory = min(requested, AppTypography.maximumCategory)
    }

    @objc private func contentSizeChanged(_ notification: Notification) {
        guard let raw = notification.userInfo?[UIContentSizeCategory.newValueUserInfoKey] as? String else { return }
        apply(UIContentSizeCategory(rawValue: raw))
    }
}
