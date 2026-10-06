import UIKit

enum Washi {
    static let background = UIColor { traits in
        UIColor(patternImage: traits.userInterfaceStyle == .dark ? dark : light)
    }

    private static let light = tile(fiber: UIColor(red: 0.54, green: 0.38, blue: 0, alpha: 0.07), style: .light)
    private static let dark = tile(fiber: UIColor(red: 0.88, green: 0.65, blue: 0.15, alpha: 0.05), style: .dark)

    private static func tile(fiber: UIColor, style: UIUserInterfaceStyle) -> UIImage {
        let size = CGSize(width: 96, height: 96)
        let paper = UIColor.pageBackground.resolvedColor(with: UITraitCollection(userInterfaceStyle: style))
        var seed: UInt64 = 0x9E37_79B9
        func next() -> CGFloat {
            seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return CGFloat(seed >> 33) / CGFloat(UInt32.max >> 1)
        }
        return UIGraphicsImageRenderer(size: size).image { context in
            paper.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            fiber.setStroke()
            for _ in 0..<70 {
                let start = CGPoint(x: next() * size.width, y: next() * size.height)
                let angle = next() * .pi * 2
                let length = 1.5 + next() * 6
                let path = UIBezierPath()
                path.move(to: start)
                path.addQuadCurve(to: CGPoint(x: start.x + cos(angle) * length, y: start.y + sin(angle) * length),
                                  controlPoint: CGPoint(x: start.x + next() * 3 - 1.5, y: start.y + next() * 3 - 1.5))
                path.lineWidth = 0.5 + next() * 0.7
                path.stroke()
            }
        }
    }
}
