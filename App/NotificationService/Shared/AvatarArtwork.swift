import UIKit

enum AvatarArtwork {
    static let palette: [UIColor] = [.systemIndigo, .systemGreen, .systemOrange, .systemPink, .systemTeal, .systemPurple, .systemBlue, .systemBrown]

    static func color(for name: String) -> UIColor {
        palette[name.unicodeScalars.reduce(0) { $0 + Int($1.value) } % palette.count]
    }

    static func sticker(_ avatar: String?) -> UIImage? {
        avatar.flatMap { UIImage(named: "avatar-" + $0) }
    }

    static func image(name: String, avatar: String?, side: CGFloat = 180) -> UIImage {
        image(name: name, sticker: sticker(avatar), side: side)
    }

    static func image(name: String, sticker: UIImage?, side: CGFloat = 180) -> UIImage {
        let bounds = CGRect(x: 0, y: 0, width: side, height: side)
        let format = UIGraphicsImageRendererFormat(for: UITraitCollection(userInterfaceStyle: .light))
        format.scale = 1
        return UIGraphicsImageRenderer(bounds: bounds, format: format).image { _ in
            let circle = UIBezierPath(ovalIn: bounds)
            if let sticker {
                UIColor(red: 0.936, green: 0.914, blue: 0.86, alpha: 1).setFill()
                circle.fill()
                sticker.draw(in: fitted(sticker.size, in: bounds.insetBy(dx: side * 0.06, dy: side * 0.06)))
            } else {
                color(for: name).setFill()
                circle.fill()
                let initial = NSAttributedString(string: String(name.prefix(1)).uppercased(), attributes: [
                    .font: UIFont.systemFont(ofSize: side * 0.46, weight: .semibold),
                    .foregroundColor: UIColor.white,
                ])
                let size = initial.size()
                initial.draw(at: CGPoint(x: (side - size.width) / 2, y: (side - size.height) / 2))
            }
        }
    }

    private static func fitted(_ size: CGSize, in rect: CGRect) -> CGRect {
        guard size.width > 0, size.height > 0 else { return rect }
        let scale = min(rect.width / size.width, rect.height / size.height)
        let fitted = CGSize(width: size.width * scale, height: size.height * scale)
        return CGRect(x: rect.midX - fitted.width / 2, y: rect.midY - fitted.height / 2, width: fitted.width, height: fitted.height)
    }
}
