import UIKit

// Same cosine fade as lody-ios's LodyEdgeFade; only the opaque tail stretches.
final class ComposerEdgeFade: UIView {
    private static let fadeMask: UIImage = {
        let height: CGFloat = 60
        let colors = (0...24).map { step in
            UIColor(white: 0, alpha: (1 - cos(.pi * CGFloat(step) / 24)) / 2).cgColor
        }
        guard let gradient = CGGradient(colorsSpace: nil, colors: colors as CFArray, locations: nil) else { return UIImage() }
        return UIGraphicsImageRenderer(size: CGSize(width: 1, height: height + 1)).image { context in
            context.cgContext.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 0, y: height), options: [])
            UIColor.black.setFill()
            context.fill(CGRect(x: 0, y: height, width: 1, height: 1))
        }.resizableImage(withCapInsets: UIEdgeInsets(top: height, left: 0, bottom: 0, right: 0), resizingMode: .stretch)
    }()
    private let fadeMask = UIImageView(image: ComposerEdgeFade.fadeMask)

    init() {
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        accessibilityElementsHidden = true
        backgroundColor = .pageBackground
        alpha = 0.85
        mask = fadeMask
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func layoutSubviews() {
        super.layoutSubviews()
        fadeMask.frame = bounds
    }
}
