import UIKit

extension UIFont {
    static func preferredFont(_ style: TextStyle, weight: Weight) -> UIFont {
        let base = UIFont.appPreferredFont(forTextStyle: style)
        let descriptor = base.fontDescriptor.addingAttributes([.traits: [UIFontDescriptor.TraitKey.weight: weight.rawValue]])
        return UIFont(descriptor: descriptor, size: base.pointSize)
    }
}
