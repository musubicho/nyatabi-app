import MapKit
import UIKit

final class TrackEndpointAnnotation: NSObject, MKAnnotation {
    enum Kind { case start, end }

    let kind: Kind
    let coordinate: CLLocationCoordinate2D
    let color: UIColor

    init(kind: Kind, sample: TrackSample, coloring: TrackColoring) {
        self.kind = kind
        coordinate = sample.coordinate
        color = coloring.color(sample.at)
    }

    static func pair(_ pieces: [[TrackSample]], coloring: TrackColoring) -> [TrackEndpointAnnotation] {
        let samples = pieces.filter { $0.count > 1 }
        guard let first = samples.first?.first, let last = samples.last?.last else { return [] }
        return [TrackEndpointAnnotation(kind: .start, sample: first, coloring: coloring), TrackEndpointAnnotation(kind: .end, sample: last, coloring: coloring)]
    }
}

final class TrackEndpointView: MKAnnotationView {
    static let reuseIdentifier = "track-endpoint"

    override init(annotation: (any MKAnnotation)?, reuseIdentifier: String?) {
        super.init(annotation: annotation, reuseIdentifier: reuseIdentifier)
        frame.size = CGSize(width: 14, height: 14)
        layer.cornerRadius = 7
        layer.shadowOpacity = 0.2
        layer.shadowRadius = 2
        layer.shadowOffset = CGSize(width: 0, height: 1)
        canShowCallout = false
        isEnabled = false
        displayPriority = .required
        zPriority = .defaultSelected
        isAccessibilityElement = true
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: TrackEndpointView, _) in view.configure() }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override var annotation: (any MKAnnotation)? {
        didSet { configure() }
    }

    private func configure() {
        guard let end = annotation as? TrackEndpointAnnotation else { return }
        let color = end.color.resolvedColor(with: traitCollection)
        let paper = UIColor.cardBackground.resolvedColor(with: traitCollection)
        switch end.kind {
        case .start:
            backgroundColor = paper
            layer.borderColor = color.cgColor
            layer.borderWidth = 3.5
            accessibilityLabel = String(localized: "Track start")
            accessibilityIdentifier = "track-start"
        case .end:
            backgroundColor = color
            layer.borderColor = paper.cgColor
            layer.borderWidth = 2.5
            accessibilityLabel = String(localized: "Track end")
            accessibilityIdentifier = "track-end"
        }
    }
}
