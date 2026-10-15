import MapKit
import UIKit

final class FootprintMarkerView: MKMarkerAnnotationView {
    override func prepareForReuse() {
        super.prepareForReuse()
        layer.removeAnimation(forKey: "footprint-pin-entry")
    }

    func dropIn(delay: TimeInterval) {
        guard !UIAccessibility.isReduceMotionEnabled else { return }
        let drop = CABasicAnimation(keyPath: "transform.translation.y")
        drop.fromValue = -32
        drop.toValue = 0
        drop.isAdditive = true
        drop.duration = 0.42
        drop.timingFunction = CAMediaTimingFunction(controlPoints: 0.18, 0.85, 0.25, 1)
        let opacity = CABasicAnimation(keyPath: "opacity")
        opacity.fromValue = 0
        opacity.toValue = 1
        opacity.duration = 0.12
        let group = CAAnimationGroup()
        group.animations = [drop, opacity]
        group.duration = drop.duration
        group.beginTime = CACurrentMediaTime() + delay
        group.fillMode = .backwards
        layer.add(group, forKey: "footprint-pin-entry")
    }
}

extension FootprintBrowserViewController {
    func removePlaceAnnotations(_ annotations: [FootprintCityAnnotation]) {
        if !UIAccessibility.isReduceMotionEnabled {
            let clustered = Set(mapView.annotations.compactMap { $0 as? MKClusterAnnotation }
                .flatMap(\.memberAnnotations).compactMap { ($0 as? FootprintCityAnnotation)?.id })
            for annotation in annotations where !clustered.contains(annotation.id) {
                guard let marker = mapView.view(for: annotation), marker.annotation as? FootprintCityAnnotation === annotation,
                      marker.window != nil, !marker.isHidden, !marker.bounds.isEmpty else { continue }
                let presentation = marker.layer.presentation()
                let opacity = CGFloat(presentation?.opacity ?? marker.layer.opacity)
                guard opacity > 0.01 else { continue }
                // MKMarkerAnnotationView's snapshot API re-enters marker layout on iOS 27.
                let bounds = marker.bounds.insetBy(dx: -8, dy: -8)
                let image = UIGraphicsImageRenderer(size: bounds.size).image { context in
                    context.cgContext.translateBy(x: -bounds.minX, y: -bounds.minY)
                    marker.layer.render(in: context.cgContext)
                }
                let snapshot = UIImageView(image: image)
                snapshot.frame = marker.convert(bounds, to: mapView)
                let offset = CGFloat(presentation?.transform.m42 ?? 0)
                snapshot.transform = CGAffineTransform(translationX: 0, y: offset)
                snapshot.alpha = opacity
                snapshot.isUserInteractionEnabled = false
                snapshot.accessibilityElementsHidden = true
                mapView.addSubview(snapshot)
                let timing = UICubicTimingParameters(controlPoint1: CGPoint(x: 0.45, y: 0), controlPoint2: CGPoint(x: 0.8, y: 0.35))
                let animator = UIViewPropertyAnimator(duration: 0.22, timingParameters: timing)
                animator.addAnimations { snapshot.transform = CGAffineTransform(translationX: 0, y: offset - 20) }
                animator.addAnimations({ snapshot.alpha = 0 }, delayFactor: 0.25)
                animator.addCompletion { _ in snapshot.removeFromSuperview() }
                animator.startAnimation()
            }
        }
        // Retire the model immediately; exit snapshots cannot delay clustering or receive touches.
        mapView.removeAnnotations(annotations)
    }
}
