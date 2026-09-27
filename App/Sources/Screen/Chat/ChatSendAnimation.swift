import UIKit
import SwiftUI

// Motion curve from lody-ios ChatThrowCurve; keep its tuned timing and spring response.
enum ChatThrowCurve {
  static let duration: CFTimeInterval = 0.300
  static let positionTiming: (Float, Float, Float, Float) = (0.49, 0.09, 0.41, 0.91)
  static let arcRatio: CGFloat = 0.24
  static let arcApex: CGFloat = 0.44
  static let springResponse: CFTimeInterval = 0.32
  static let springDampingRatio: CGFloat = 0.62
  static let settleVelocityCarry: CGFloat = 0.55
  static let settleKick: CGFloat = 90
  static let squash: (scale: CGFloat, at: Float) = (0.86, 0.43)
  static let landing: (scale: CGFloat, at: Float) = (1.005, 0.71)
  static let boundsSpeed: Float = 2.0
  static let sampleRate = 120.0

  struct PositionTrack {
    let points: [CGPoint]
    let times: [CFTimeInterval]
    let duration: CFTimeInterval
  }

  static var timingFunction: CAMediaTimingFunction {
    let (x1, y1, x2, y2) = positionTiming
    return CAMediaTimingFunction(controlPoints: x1, y1, x2, y2)
  }

  static func positionTrack(from source: CGPoint, to destination: CGPoint) -> PositionTrack {
    let dx = destination.x - source.x, dy = destination.y - source.y
    let length = max(hypot(dx, dy), 1)
    let normal = CGPoint(x: dy / length, y: -dx / length)
    let arc = arcRatio * length
    let control = CGPoint(x: source.x + dx * arcApex + normal.x * arc, y: source.y + dy * arcApex + normal.y * arc)
    let tangent = CGPoint(x: destination.x - control.x, y: destination.y - control.y)
    let tangentLength = max(hypot(tangent.x, tangent.y), 1)
    let unit = CGPoint(x: tangent.x / tangentLength, y: tangent.y / tangentLength)
    let (x1, y1, x2, y2) = positionTiming
    let endSlope = Double((1 - y2) / max(1 - x2, 0.02))
    let arrival = endSlope * Double(2 * tangentLength) / duration
    let velocity = arrival * settleVelocityCarry + settleKick
    let omega = 2 * Double.pi / springResponse
    let zeta = min(springDampingRatio, 0.999)
    let damped = omega * (1 - zeta * zeta).squareRoot()
    let amplitude = abs(velocity) / damped
    let tail = amplitude < 0.3 ? 0 : min(log(amplitude / 0.3) / (zeta * omega), 1.2)
    let total = duration + tail
    let count = Int((total * sampleRate).rounded(.up))
    var points: [CGPoint] = []
    var times: [CFTimeInterval] = []
    for index in 0...count {
      let t = min(Double(index) / sampleRate, total)
      if t <= duration {
        points.append(quad(source, control, destination, CGFloat(cubicBezier(x1, y1, x2, y2, at: t / duration))))
      } else {
        let tau = t - duration
        let offset = CGFloat(velocity / damped * exp(-zeta * omega * tau) * sin(damped * tau))
        points.append(CGPoint(x: destination.x + unit.x * offset, y: destination.y + unit.y * offset))
      }
      times.append(t)
    }
    points[points.count - 1] = destination
    return PositionTrack(points: points, times: times, duration: total)
  }

  static func positionAnimation(_ track: PositionTrack) -> CAKeyframeAnimation {
    let position = CAKeyframeAnimation(keyPath: "position")
    position.values = track.points.map { NSValue(cgPoint: $0) }
    position.keyTimes = track.times.map { NSNumber(value: $0 / track.duration) }
    position.calculationMode = .linear
    position.duration = track.duration
    return position
  }

  static func scaleAnimation() -> CAKeyframeAnimation {
    let scale = CAKeyframeAnimation(keyPath: "transform.scale")
    scale.values = [Float(1), Float(squash.scale), Float(landing.scale), 1]
    scale.keyTimes = [0, NSNumber(value: squash.at), NSNumber(value: landing.at), 1]
    scale.timingFunctions = [
      CAMediaTimingFunction(controlPoints: 0.66, 0, 1, 1),
      CAMediaTimingFunction(controlPoints: 0, 0, 0.62268293, 0.92987806),
      CAMediaTimingFunction(controlPoints: 0.45, 0, 0.55, 1),
    ]
    scale.duration = duration
    return scale
  }

  private static func cubicBezier(_ x1: Float, _ y1: Float, _ x2: Float, _ y2: Float, at x: Double) -> Double {
    if x <= 0 { return 0 }
    if x >= 1 { return 1 }
    func curve(_ a: Float, _ b: Float, _ t: Double) -> Double {
      3 * Double(a) * (1 - t) * (1 - t) * t + 3 * Double(b) * (1 - t) * t * t + t * t * t
    }
    var low = 0.0, high = 1.0, t = x
    for _ in 0..<24 {
      let value = curve(x1, x2, t)
      if abs(value - x) < 1e-5 { break }
      if value < x { low = t } else { high = t }
      t = (low + high) / 2
    }
    return curve(y1, y2, t)
  }

  private static func quad(_ a: CGPoint, _ control: CGPoint, _ b: CGPoint, _ p: CGFloat) -> CGPoint {
    let q = 1 - p
    return CGPoint(x: q * q * a.x + 2 * q * p * control.x + p * p * b.x,
                   y: q * q * a.y + 2 * q * p * control.y + p * p * b.y)
  }
}


struct ChatSendOrigin {
    var frame: CGRect
    var snapshot: UIView
}

// Marks the visible bubble inside both hosting cells and SwiftUI transcript rows.
struct SendBubbleAnchor: UIViewRepresentable {
    final class Marker: UIView {}
    func makeUIView(context: Context) -> Marker { Marker() }
    func updateUIView(_ view: Marker, context: Context) {}
}

private func sendBubble(in view: UIView) -> UIView? {
    if view is SendBubbleAnchor.Marker { return view }
    return view.subviews.lazy.compactMap { sendBubble(in: $0) }.first
}

@MainActor
@discardableResult
func animateMessageSend(from origin: ChatSendOrigin, to target: UIView, completion: @escaping () -> Void) -> (() -> Void)? {
    guard let window = target.window, !UIAccessibility.isReduceMotionEnabled,
          let bubble = sendBubble(in: target) else { return nil }
    let bubbleRect = bubble.convert(bubble.bounds, to: target)
    guard !bubbleRect.isEmpty else { return nil }
    // Render without committing a screen update: the real bubble must never flash at the destination.
    target.alpha = 1
    let image = UIGraphicsImageRenderer(size: bubbleRect.size).image { context in
        context.cgContext.translateBy(x: -bubbleRect.minX, y: -bubbleRect.minY)
        target.layer.render(in: context.cgContext)
    }
    target.alpha = 0
    let destination = UIImageView(image: image)
    let frame = target.convert(bubbleRect, to: window)
    let track = ChatThrowCurve.positionTrack(from: CGPoint(x: origin.frame.midX, y: origin.frame.midY),
                                            to: CGPoint(x: frame.midX, y: frame.midY))
    let source = origin.snapshot
    destination.frame = frame
    source.frame = origin.frame
    window.addSubview(destination)
    window.addSubview(source)
    target.alpha = 0
    var finished = false
    let cleanup = { [weak target] in
        guard !finished else { return }
        finished = true
        target?.alpha = 1
        destination.removeFromSuperview()
        source.removeFromSuperview()
        completion()
    }
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    CATransaction.setCompletionBlock(cleanup)
    for copy in [source, destination] {
        copy.isUserInteractionEnabled = false
        copy.isAccessibilityElement = false
        copy.layer.position = CGPoint(x: frame.midX, y: frame.midY)
        copy.layer.add(ChatThrowCurve.positionAnimation(track), forKey: "send.position")
        copy.layer.add(ChatThrowCurve.scaleAnimation(), forKey: "send.scale")
    }
    let size = CABasicAnimation(keyPath: "bounds.size")
    size.fromValue = NSValue(cgSize: origin.frame.size)
    size.toValue = NSValue(cgSize: frame.size)
    size.duration = ChatThrowCurve.duration
    size.speed = ChatThrowCurve.boundsSpeed
    size.timingFunction = CAMediaTimingFunction(controlPoints: 0.54195118, 0, 0.58, 1)
    destination.layer.add(size, forKey: "send.bounds")
    for (copy, start, end) in [(source, Float(1), Float(0)), (destination, Float(0), Float(1))] {
        copy.layer.opacity = end
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = start
        fade.toValue = end
        fade.duration = ChatThrowCurve.duration * 0.3
        copy.layer.add(fade, forKey: "send.opacity")
    }
    CATransaction.commit()
    return cleanup
}

// Keep the same window-space handoff used by the UIKit chat in SwiftUI transcripts.
struct SendingUserBubble: UIViewRepresentable {
    let text: String
    var origin: ChatSendOrigin?
    var onLand: () -> Void

    func makeUIView(context: Context) -> Host { Host(text: text) }

    func updateUIView(_ view: Host, context: Context) {
        view.onLand = onLand
        if let origin, !view.didSend {
            view.origin = origin
            view.content.alpha = 0
            view.setNeedsLayout()
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: Host, context: Context) -> CGSize? {
        guard let width = proposal.width else { return nil }
        return uiView.content.systemLayoutSizeFitting(
            CGSize(width: width, height: 0),
            withHorizontalFittingPriority: .required, verticalFittingPriority: .fittingSizeLevel)
    }

    static func dismantleUIView(_ view: Host, coordinator: ()) {
        view.origin = nil
        view.cancelAnimation?()
    }

    final class Host: UIView {
        let content: UIView
        var origin: ChatSendOrigin?
        var onLand: (() -> Void)?
        var cancelAnimation: (() -> Void)?
        var didSend = false
        private var scheduled = false

        init(text: String) {
            content = UIHostingConfiguration { UserBubbleView(text: text) }
                .margins(.all, 0).makeContentView()
            super.init(frame: .zero)
            addSubview(content)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { nil }

        override func layoutSubviews() {
            super.layoutSubviews()
            content.frame = bounds
            guard origin != nil, !didSend, !scheduled, window != nil, !bounds.isEmpty else { return }
            scheduled = true
            // Wait for the transcript's bottom anchoring and floating panel layout.
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.scheduled = false
                guard let origin = self.origin, let window = self.window else { return }
                window.layoutIfNeeded()
                self.didSend = true
                self.origin = nil
                self.cancelAnimation = animateMessageSend(from: origin, to: self.content) { [weak self] in
                    self?.cancelAnimation = nil
                    self?.onLand?()
                }
                if self.cancelAnimation == nil {
                    self.content.alpha = 1
                    self.onLand?()
                }
            }
        }
    }
}
