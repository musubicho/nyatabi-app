import SwiftUI
import UIKit

extension MusubiIcon {
    // A destructive item tints its title red, so its icon is the one-color glyph the menu can tint to match.
    static func menuImage(for symbol: String, destructive: Bool = false) -> UIImage? {
        destructive ? glyph(for: symbol, side: 17) : uiImage(for: symbol)
    }
}

extension UIAction {
    convenience init(title: String, subtitle: String? = nil, musubi symbol: String, identifier: UIAction.Identifier? = nil,
                     attributes: UIMenuElement.Attributes = [], state: UIMenuElement.State = .off, handler: @escaping UIActionHandler) {
        self.init(title: title, subtitle: subtitle, image: MusubiIcon.menuImage(for: symbol, destructive: attributes.contains(.destructive)),
                  identifier: identifier, attributes: attributes, state: state, handler: handler)
    }
}

extension Button where Label == SwiftUI.Label<Text, Image> {
    init(_ title: LocalizedStringKey, menuMusubi symbol: String, role: ButtonRole? = nil, action: @escaping () -> Void) {
        self.init(role: role, action: action) {
            SwiftUI.Label { Text(title) } icon: { Image(uiImage: MusubiIcon.menuImage(for: symbol, destructive: role == .destructive) ?? UIImage()) }
        }
    }

    init(verbatim title: String, menuMusubi symbol: String, role: ButtonRole? = nil, action: @escaping () -> Void) {
        self.init(role: role, action: action) {
            SwiftUI.Label { Text(verbatim: title) } icon: { Image(uiImage: MusubiIcon.menuImage(for: symbol, destructive: role == .destructive) ?? UIImage()) }
        }
    }
}
