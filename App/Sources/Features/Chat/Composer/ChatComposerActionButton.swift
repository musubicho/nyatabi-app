import UIKit

enum ChatComposerActionMode {
    case send, loading, stop, dictate

    var plateColor: UIColor? {
        switch self {
        case .dictate: nil
        case .send: .tintColor
        case .loading: .systemGray
        case .stop: .systemRed
        }
    }

    var symbolName: String {
        switch self {
        case .send, .loading: "arrow.up"
        case .stop: "stop.fill"
        case .dictate: "mic"
        }
    }

    var symbolImage: UIImage? {
        let size = self == .dictate ? UIImage.SymbolConfiguration(pointSize: 17, weight: .regular)
            : UIImage.SymbolConfiguration(pointSize: 14, weight: .bold, scale: .medium)
        return UIImage(systemName: symbolName, withConfiguration: size)
    }

    var symbolColor: UIColor { plateColor == nil ? .label : .white }
}

private final class ChatComposerProgressView: UIView {
    private let arc = CAShapeLayer()
    // nil spins a fixed arc; a value draws that share of the ring, still.
    var fraction: Double? {
        didSet {
            guard fraction != oldValue else { return }
            if fraction != nil { stopAnimating() }
            setNeedsLayout()
        }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        arc.fillColor = UIColor.clear.cgColor
        arc.strokeColor = UIColor.white.cgColor
        arc.lineCap = .round
        arc.lineWidth = 2.25
        layer.addSublayer(arc)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func layoutSubviews() {
        super.layoutSubviews()
        arc.frame = bounds
        let inset = arc.lineWidth / 2
        arc.path = UIBezierPath(
            arcCenter: CGPoint(x: bounds.midX, y: bounds.midY),
            radius: max(0, min(bounds.width, bounds.height) / 2 - inset),
            startAngle: -.pi / 2, endAngle: fraction == nil ? .pi : .pi * 1.5, clockwise: true
        ).cgPath
        CATransaction.begin()
        CATransaction.setDisableActions(fraction == nil)
        arc.strokeEnd = fraction.map { CGFloat(max(0.02, min(1, $0))) } ?? 1
        CATransaction.commit()
    }

    func startAnimating() {
        guard fraction == nil, layer.animation(forKey: "rotation") == nil else { return }
        let rotation = CABasicAnimation(keyPath: "transform.rotation.z")
        rotation.fromValue = 0
        rotation.toValue = CGFloat.pi * 2
        rotation.duration = 0.8
        rotation.repeatCount = .infinity
        rotation.timingFunction = CAMediaTimingFunction(name: .linear)
        layer.add(rotation, forKey: "rotation")
    }

    func stopAnimating() {
        layer.removeAnimation(forKey: "rotation")
    }
}

// Each glyph is its own view that keeps its color while it fades out, and the next glyph fades in
// over it. Recoloring a single image view mid-transition is what made the glyph color jump.
final class ChatComposerActionVisual: UIView {
    private let plate = UIView()
    private let progress = ChatComposerProgressView()
    private var glyph: UIImageView?
    private var mode: ChatComposerActionMode?
    private var dimmed = false

    private static let shrunk = CGAffineTransform(scaleX: 0.6, y: 0.6)

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        plate.layer.cornerCurve = .continuous
        addSubview(plate)
        progress.translatesAutoresizingMaskIntoConstraints = false
        addSubview(progress)
        NSLayoutConstraint.activate([
            progress.centerXAnchor.constraint(equalTo: centerXAnchor),
            progress.centerYAnchor.constraint(equalTo: centerYAnchor),
            progress.widthAnchor.constraint(equalToConstant: 15),
            progress.heightAnchor.constraint(equalToConstant: 15),
        ])
        render(.send)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    // Bounds and center, not frame or autoresizing: the plate and glyphs are often scaled when the size arrives.
    override func layoutSubviews() {
        super.layoutSubviews()
        for view in subviews where view !== progress {
            place(view)
        }
        plate.layer.cornerRadius = bounds.width / 2
    }

    func render(_ nextMode: ChatComposerActionMode, dimmed nextDimmed: Bool = false, progress fraction: Double? = nil) {
        let nextFraction = nextMode == .loading ? fraction : nil
        if progress.fraction != nextFraction {
            progress.fraction = nextFraction
            if nextMode == .loading, nextFraction == nil { progress.startAnimating() }
        }
        guard mode != nextMode || dimmed != nextDimmed else { return }
        let previous = mode
        mode = nextMode
        dimmed = nextDimmed
        let animated = previous != nil && window != nil
        let hidden = UIAccessibility.isReduceMotionEnabled ? CGAffineTransform.identity : Self.shrunk
        let loading = nextMode == .loading

        var outgoing: UIImageView?
        if previous != nextMode {
            outgoing = glyph
            glyph = loading ? nil : makeGlyph(nextMode, hidden: animated ? hidden : nil)
            if loading { progress.startAnimating() }
        }
        if let color = nextMode.plateColor, isPlateGone {
            // Coming back from no plate: take the new color at once and grow in, never fade from `.clear`.
            plate.backgroundColor = color
        }

        let changes = {
            self.alpha = nextDimmed && !loading ? 0.35 : 1
            if let color = nextMode.plateColor {
                self.plate.backgroundColor = color
                self.plate.alpha = 1
                self.plate.transform = .identity
            } else {
                self.plate.alpha = 0
                self.plate.transform = hidden
            }
            self.glyph?.alpha = 1
            self.glyph?.transform = .identity
            outgoing?.alpha = 0
            outgoing?.transform = hidden
            self.progress.alpha = loading ? 1 : 0
            self.progress.transform = loading ? .identity : hidden
        }
        let finished: (Bool) -> Void = { [weak self] _ in
            outgoing?.removeFromSuperview()
            guard let self, self.mode != .loading else { return }
            self.progress.stopAnimating()
        }
        guard animated else {
            changes()
            finished(true)
            return
        }
        let options: UIView.AnimationOptions = [.beginFromCurrentState, .allowUserInteraction]
        if UIAccessibility.isReduceMotionEnabled {
            UIView.animate(withDuration: 0.2, delay: 0, options: options.union(.curveEaseInOut), animations: changes, completion: finished)
        } else {
            UIView.animate(springDuration: 0.32, bounce: 0.15, options: options, animations: changes, completion: finished)
        }
    }

    private func makeGlyph(_ mode: ChatComposerActionMode, hidden: CGAffineTransform?) -> UIImageView {
        let view = UIImageView(image: mode.symbolImage)
        view.contentMode = .center
        view.tintColor = mode.symbolColor
        place(view)
        if let hidden {
            view.alpha = 0
            view.transform = hidden
        }
        insertSubview(view, belowSubview: progress)
        return view
    }

    private func place(_ view: UIView) {
        view.bounds = CGRect(origin: .zero, size: bounds.size)
        view.center = CGPoint(x: bounds.midX, y: bounds.midY)
    }

    private var isPlateGone: Bool {
        (plate.layer.presentation()?.opacity ?? Float(plate.alpha)) < 0.01
    }
}
