import SwiftUI
import UIKit

enum CapsuleKind { case primary, neutral, tint, kin }

struct CapsuleButtonStyle: ButtonStyle {
    var kind: CapsuleKind
    var circle = false
    @Environment(\.controlSize) private var controlSize
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        let small = controlSize == .small || controlSize == .mini
        let side: CGFloat = small ? 28 : 34
        configuration.label
            .font(CapsuleLook.font(kind, small: small))
            .foregroundStyle(Color(uiColor: CapsuleLook.text(kind)))
            .padding(.horizontal, circle ? 0 : small ? Spacing.m : Spacing.l)
            .frame(minWidth: side, minHeight: side)
            .background {
                Capsule()
                    .fill(Color(uiColor: CapsuleLook.fill(kind, pressed: configuration.isPressed)))
                    .overlay(Capsule().fill(LinearGradient(colors: [Color(uiColor: CapsuleLook.sheen(kind)), .clear], startPoint: .top, endPoint: .center))
                        .opacity(configuration.isPressed ? 0 : 1))
            }
            .opacity(isEnabled ? 1 : 0.45)
            .scaleEffect(configuration.isPressed ? CapsuleLook.pressedScale : 1)
            .animation(.spring(duration: 0.25, bounce: 0.35), value: configuration.isPressed)
            .contentShape(Capsule())
    }
}

extension ButtonStyle where Self == CapsuleButtonStyle {
    static func capsule(_ kind: CapsuleKind, circle: Bool = false) -> CapsuleButtonStyle { CapsuleButtonStyle(kind: kind, circle: circle) }
}

extension UIButton {
    static func capsule(_ kind: CapsuleKind, small: Bool = true) -> UIButton {
        var configuration = UIButton.Configuration.plain()
        configuration.background.customView = CapsuleFillView(kind: kind)
        configuration.cornerStyle = .capsule
        configuration.baseForegroundColor = CapsuleLook.text(kind)
        configuration.contentInsets = small
            ? NSDirectionalEdgeInsets(top: Spacing.xs, leading: Spacing.m, bottom: Spacing.xs, trailing: Spacing.m)
            : NSDirectionalEdgeInsets(top: 6, leading: Spacing.l, bottom: 6, trailing: Spacing.l)
        let font = CapsuleLook.uiFont(kind, small: small)
        configuration.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { attributes in
            var attributes = attributes
            attributes.font = font
            return attributes
        }
        let button = UIButton(configuration: configuration)
        button.heightAnchor.constraint(greaterThanOrEqualToConstant: small ? 28 : 34).isActive = true
        button.configurationUpdateHandler = { button in
            let pressed = button.isHighlighted
            button.configuration?.baseForegroundColor = CapsuleLook.text(kind)
            (button.configuration?.background.customView as? CapsuleFillView)?.pressed = pressed
            button.alpha = button.isEnabled ? 1 : 0.45
            UIView.animate(springDuration: 0.25, bounce: 0.35, options: [.allowUserInteraction, .beginFromCurrentState]) {
                button.transform = pressed ? CGAffineTransform(scaleX: CapsuleLook.pressedScale, y: CapsuleLook.pressedScale) : .identity
            }
        }
        return button
    }
}

private final class CapsuleFillView: UIView {
    var pressed = false {
        didSet { if pressed != oldValue { update() } }
    }
    private let kind: CapsuleKind
    private let sheen = CAGradientLayer()

    init(kind: CapsuleKind) {
        self.kind = kind
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        layer.cornerCurve = .continuous
        sheen.startPoint = CGPoint(x: 0.5, y: 0)
        sheen.endPoint = CGPoint(x: 0.5, y: 0.5)
        layer.addSublayer(sheen)
        update()
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self, _) in self.update() }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func layoutSubviews() {
        super.layoutSubviews()
        layer.cornerRadius = bounds.height / 2
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        sheen.frame = bounds
        sheen.cornerRadius = bounds.height / 2
        CATransaction.commit()
    }

    private func update() {
        backgroundColor = CapsuleLook.fill(kind, pressed: pressed)
        let color = CapsuleLook.sheen(kind).resolvedColor(with: traitCollection)
        sheen.colors = [color.cgColor, color.withAlphaComponent(0).cgColor]
        sheen.opacity = pressed ? 0 : 1
    }
}

private enum CapsuleLook {
    static let pressedScale: CGFloat = 0.96

    static func font(_ kind: CapsuleKind, small: Bool) -> Font {
        small ? .subheadline.weight(kind == .neutral || kind == .kin ? .medium : .semibold) : .body.weight(.semibold)
    }

    static func uiFont(_ kind: CapsuleKind, small: Bool) -> UIFont {
        .preferredFont(small ? .subheadline : .body, weight: small && (kind == .neutral || kind == .kin) ? .medium : .semibold)
    }

    static func text(_ kind: CapsuleKind) -> UIColor {
        switch kind {
        case .primary: .onAccent
        case .neutral: .label
        case .tint: dynamic(light: UIColor(hex: 0xB3341D), dark: UIColor(hex: 0xFF8A6E))
        case .kin: .iconInk
        }
    }

    static func fill(_ kind: CapsuleKind, pressed: Bool) -> UIColor {
        switch kind {
        case .primary:
            pressed ? dynamic(light: UIColor(hex: 0xAE331D), dark: UIColor(hex: 0xEE6A4D)) : .accent
        case .neutral:
            dynamic(light: UIColor(hex: 0x1C1A18).withAlphaComponent(pressed ? 0.11 : 0.06),
                    dark: UIColor(hex: 0xF2EEE9).withAlphaComponent(pressed ? 0.16 : 0.10))
        case .tint:
            dynamic(light: UIColor(hex: 0xC23B22).withAlphaComponent(pressed ? 0.18 : 0.10),
                    dark: UIColor(hex: 0xFF7A5C).withAlphaComponent(pressed ? 0.26 : 0.16))
        case .kin:
            dynamic(light: UIColor(hex: 0x8A6200).withAlphaComponent(pressed ? 0.10 : 0.06),
                    dark: UIColor(hex: 0xE0A526).withAlphaComponent(pressed ? 0.09 : 0.05))
        }
    }

    static func sheen(_ kind: CapsuleKind) -> UIColor {
        switch kind {
        case .primary: dynamic(light: .white.withAlphaComponent(0.14), dark: .white.withAlphaComponent(0.16))
        case .neutral: dynamic(light: .white.withAlphaComponent(0.55), dark: .white.withAlphaComponent(0.06))
        case .tint: dynamic(light: .white.withAlphaComponent(0.45), dark: .white.withAlphaComponent(0.05))
        case .kin: .clear
        }
    }

    private static func dynamic(light: UIColor, dark: UIColor) -> UIColor {
        UIColor { $0.userInterfaceStyle == .dark ? dark : light }
    }
}

private extension UIColor {
    convenience init(hex: Int) {
        self.init(red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }
}
