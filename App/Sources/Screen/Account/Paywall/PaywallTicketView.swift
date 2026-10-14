import UIKit

final class PaywallTicketView: UIView {
    let header: UIStackView
    let body: UIStackView
    var stroke: UIColor? { didSet { setNeedsLayout() } }
    private let radius: CGFloat
    private let maskShape = CAShapeLayer()
    private let border = CAShapeLayer()
    private let perforation = CAShapeLayer()

    init(header: [UIView], body: [UIView], tinted: Bool = false, radius: CGFloat = 22, inset: CGFloat = 20) {
        self.header = PaywallViews.stack(header, spacing: Spacing.m, inset: inset)
        self.body = PaywallViews.stack(body, spacing: Spacing.l, inset: inset)
        self.radius = radius
        super.init(frame: .zero)
        backgroundColor = .cardBackground
        self.header.backgroundColor = tinted ? UIColor.kin.withAlphaComponent(0.13) : .clear
        PaywallViews.pin(PaywallViews.stack([self.header, self.body], spacing: 0), in: self)
        layer.mask = maskShape
        border.fillColor = UIColor.clear.cgColor
        border.lineWidth = 2
        perforation.lineWidth = 1.5
        perforation.lineDashPattern = [5, 4]
        layer.addSublayer(border)
        layer.addSublayer(perforation)
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self, _) in self.setNeedsLayout() }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func layoutSubviews() {
        super.layoutSubviews()
        header.superview?.layoutIfNeeded()
        let rect = bounds.insetBy(dx: 1, dy: 1)
        let r = min(radius, rect.height / 2)
        let notch: CGFloat = 10
        let cut = min(max(header.frame.maxY, r + notch), rect.maxY - r - notch)
        let path = UIBezierPath()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY + r))
        path.addArc(withCenter: CGPoint(x: rect.minX + r, y: rect.minY + r), radius: r, startAngle: .pi, endAngle: .pi * 1.5, clockwise: true)
        path.addArc(withCenter: CGPoint(x: rect.maxX - r, y: rect.minY + r), radius: r, startAngle: .pi * 1.5, endAngle: .pi * 2, clockwise: true)
        path.addArc(withCenter: CGPoint(x: rect.maxX, y: cut), radius: notch, startAngle: -.pi / 2, endAngle: .pi / 2, clockwise: false)
        path.addArc(withCenter: CGPoint(x: rect.maxX - r, y: rect.maxY - r), radius: r, startAngle: 0, endAngle: .pi / 2, clockwise: true)
        path.addArc(withCenter: CGPoint(x: rect.minX + r, y: rect.maxY - r), radius: r, startAngle: .pi / 2, endAngle: .pi, clockwise: true)
        path.addArc(withCenter: CGPoint(x: rect.minX, y: cut), radius: notch, startAngle: .pi / 2, endAngle: -.pi / 2, clockwise: false)
        path.close()
        let line = UIBezierPath()
        line.move(to: CGPoint(x: notch + Spacing.s, y: cut))
        line.addLine(to: CGPoint(x: bounds.width - notch - Spacing.s, y: cut))
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        maskShape.path = path.cgPath
        border.path = path.cgPath
        border.strokeColor = stroke?.resolvedColor(with: traitCollection).cgColor
        perforation.path = line.cgPath
        perforation.strokeColor = UIColor.kin.withAlphaComponent(0.25).resolvedColor(with: traitCollection).cgColor
        CATransaction.commit()
    }
}
