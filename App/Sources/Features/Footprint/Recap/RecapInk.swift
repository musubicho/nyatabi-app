import UIKit

struct RecapInk {
    let context: CGContext
    let traits = UITraitCollection(userInterfaceStyle: .light)

    static let ink = UIColor(red: 0.11, green: 0.10, blue: 0.09, alpha: 1)
    static let secondary = UIColor(red: 0.435, green: 0.408, blue: 0.38, alpha: 1)
    static let faint = UIColor(red: 0.70, green: 0.67, blue: 0.63, alpha: 1)

    static func font(_ size: CGFloat, _ weight: UIFont.Weight, rounded: Bool = true) -> UIFont {
        let base = UIFont.systemFont(ofSize: size, weight: weight)
        guard rounded, let descriptor = base.fontDescriptor.withDesign(.rounded) else { return base }
        return UIFont(descriptor: descriptor, size: size)
    }

    func color(_ color: UIColor) -> UIColor { color.resolvedColor(with: traits) }

    func attributes(_ font: UIFont, _ color: UIColor, kern: CGFloat = 0) -> [NSAttributedString.Key: Any] {
        [.font: font, .foregroundColor: self.color(color), .kern: kern]
    }

    func measure(_ text: String, _ font: UIFont, kern: CGFloat = 0, width: CGFloat = .greatestFiniteMagnitude) -> CGSize {
        let rect = (text as NSString).boundingRect(with: CGSize(width: width, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin],
                                                   attributes: [.font: font, .kern: kern], context: nil)
        return CGSize(width: ceil(min(rect.width, width)), height: ceil(rect.height))
    }

    @discardableResult
    func text(_ text: String, _ font: UIFont, _ color: UIColor, at origin: CGPoint, kern: CGFloat = 0, width: CGFloat? = nil) -> CGSize {
        let size = measure(text, font, kern: kern, width: width ?? .greatestFiniteMagnitude)
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingTail
        var attributes = attributes(font, color, kern: kern)
        attributes[.paragraphStyle] = style
        (text as NSString).draw(with: CGRect(origin: origin, size: CGSize(width: width ?? size.width + 1, height: font.lineHeight + 2)),
                                options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], attributes: attributes, context: nil)
        return CGSize(width: size.width, height: font.lineHeight)
    }

    func fill(_ path: UIBezierPath, _ color: UIColor, shadow: CGFloat = 0, shadowOpacity: CGFloat = 0.16) {
        context.saveGState()
        if shadow > 0 { context.setShadow(offset: CGSize(width: 0, height: shadow / 3), blur: shadow, color: UIColor.black.withAlphaComponent(shadowOpacity).cgColor) }
        self.color(color).setFill()
        path.fill()
        context.restoreGState()
    }

    func card(_ rect: CGRect, radius: CGFloat, color: UIColor = .cardBackground, shadow: CGFloat = 0) {
        fill(UIBezierPath(roundedRect: rect, cornerRadius: radius), color, shadow: shadow)
    }

    func tile(_ symbol: String, _ tint: UIColor, in rect: CGRect) {
        card(rect, radius: rect.width * 0.27, color: color(tint).withAlphaComponent(0.16))
        let configuration = UIImage.SymbolConfiguration(pointSize: rect.width * 0.5, weight: .semibold)
        guard let image = UIImage(systemName: symbol, withConfiguration: configuration)?.withTintColor(color(tint), renderingMode: .alwaysOriginal) else { return }
        image.draw(in: CGRect(x: rect.midX - image.size.width / 2, y: rect.midY - image.size.height / 2, width: image.size.width, height: image.size.height))
    }

    func image(_ image: UIImage, fill rect: CGRect, radius: CGFloat) {
        context.saveGState()
        UIBezierPath(roundedRect: rect, cornerRadius: radius).addClip()
        let scale = max(rect.width / image.size.width, rect.height / image.size.height)
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        image.draw(in: CGRect(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2, width: size.width, height: size.height))
        context.restoreGState()
    }

    func faded(_ alpha: CGFloat, _ draw: () -> Void) {
        guard alpha > 0.001 else { return }
        context.saveGState()
        context.setAlpha(alpha)
        context.beginTransparencyLayer(auxiliaryInfo: nil)
        draw()
        context.endTransparencyLayer()
        context.restoreGState()
    }

    func transformed(around center: CGPoint, scale: CGFloat = 1, rotation: CGFloat = 0, offset: CGPoint = .zero, _ draw: () -> Void) {
        context.saveGState()
        context.translateBy(x: center.x + offset.x, y: center.y + offset.y)
        context.rotate(by: rotation)
        context.scaleBy(x: scale, y: scale)
        context.translateBy(x: -center.x, y: -center.y)
        draw()
        context.restoreGState()
    }

    func watermark(_ anchor: CGPoint, alignRight: Bool) {
        let name = Brand.name, tag = String(localized: "Trip Footprints")
        let nameFont = Self.font(12, .heavy), tagFont = Self.font(9, .semibold, rounded: false)
        let width = 3 + 24 + 6 + max(measure(name, nameFont).width, measure(tag, tagFont).width) + 10
        let rect = CGRect(x: alignRight ? anchor.x - width : anchor.x, y: anchor.y, width: width, height: 30)
        let pill = UIBezierPath(roundedRect: rect, cornerRadius: 15)
        fill(pill, UIColor.cardBackground.withAlphaComponent(0.86), shadow: 8, shadowOpacity: 0.12)
        color(.kin).withAlphaComponent(0.22).setStroke()
        pill.lineWidth = 1
        pill.stroke()
        let avatar = CGRect(x: rect.minX + 3, y: rect.minY + 3, width: 24, height: 24)
        fill(UIBezierPath(ovalIn: avatar), .pageBackground)
        if let mascot = UIImage(named: "avatar-neko") { image(mascot, fill: avatar, radius: 12) }
        text(name, nameFont, Self.ink, at: CGPoint(x: avatar.maxX + 6, y: rect.minY + 2))
        text(tag, tagFont, .kin, at: CGPoint(x: avatar.maxX + 6, y: rect.minY + 16))
    }

    func progress(_ rect: CGRect, segments: Int, current: Int, fraction: CGFloat, light: Bool) {
        let gap: CGFloat = 6
        let width = (rect.width - gap * CGFloat(segments - 1)) / CGFloat(segments)
        let on = light ? UIColor.cardBackground : UIColor.accent
        let off = light ? UIColor.cardBackground.withAlphaComponent(0.35) : Self.ink.withAlphaComponent(0.15)
        for index in 0..<segments {
            let bar = CGRect(x: rect.minX + CGFloat(index) * (width + gap), y: rect.minY, width: width, height: 3)
            card(bar, radius: 1.5, color: off)
            let filled = index < current ? 1 : index == current ? fraction : 0
            if filled > 0 { card(CGRect(x: bar.minX, y: bar.minY, width: bar.width * filled, height: 3), radius: 1.5, color: on) }
        }
    }
}

extension CGFloat {
    static func ease(_ t: CGFloat) -> CGFloat {
        let t = Swift.min(1, Swift.max(0, t))
        return t * t * (3 - 2 * t)
    }

    static func pop(_ t: CGFloat) -> CGFloat {
        let t = Swift.min(1, Swift.max(0, t))
        return 1 + 2.2 * pow(t - 1, 3) + 1.2 * pow(t - 1, 2)
    }
}
