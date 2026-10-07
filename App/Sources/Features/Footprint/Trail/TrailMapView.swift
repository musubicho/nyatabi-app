import MapKit
import SwiftUI
import UIKit

final class TrailMapUIView: UIView, MKMapViewDelegate {
    let mapView = MKMapView()
    private let canvas = UIView()
    private var layers: [CAShapeLayer] = []
    private var fittedKey: String?
    private var fittedSize = CGSize.zero
    private var following = false

    var trip: TrailTrip? { didSet { redraw() } }
    var frameInput = TrailFrame() { didSet { if frameInput != oldValue { followHead(); redraw() } } }
    var follows = false { didSet { if follows != oldValue { followChanged() } } }
    var fitRange: Range<Int>?
    var fitKey = "" { didSet { setNeedsLayout() } }
    var insets = UIEdgeInsets(top: 48, left: 32, bottom: 48, right: 32)

    init(interactive: Bool) {
        super.init(frame: .zero)
        mapView.delegate = self
        mapView.preferredConfiguration = MKStandardMapConfiguration(elevationStyle: .flat, emphasisStyle: .muted)
        mapView.pointOfInterestFilter = .excludingAll
        mapView.showsCompass = false
        mapView.isScrollEnabled = interactive
        mapView.isZoomEnabled = interactive
        mapView.isRotateEnabled = false
        mapView.isPitchEnabled = false
        canvas.isUserInteractionEnabled = false
        addSubview(mapView)
        addSubview(canvas)
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: TrailMapUIView, _) in view.redraw() }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func layoutSubviews() {
        super.layoutSubviews()
        mapView.frame = bounds
        canvas.frame = bounds
        if bounds.width > 0, bounds.height > 0, fittedKey != fitKey || fittedSize != bounds.size {
            let animated = fittedKey != nil && fittedSize == bounds.size
            fittedKey = fitKey
            fittedSize = bounds.size
            if following { followHead() } else { fit(animated: animated) }
        }
        redraw()
    }

    func fit(animated: Bool) {
        guard let trip, !trip.points.isEmpty else { return }
        let wanted = fitRange ?? trip.points.indices
        let main = trip.segments.filter { $0.count >= 5 }.flatMap { Array($0.clamped(to: wanted)) }
        let indices = main.isEmpty ? Array(wanted) : main
        var rect = MKMapRect.null
        for index in indices {
            let point = MKMapPoint(trip.coordinate(index))
            rect = rect.union(MKMapRect(origin: point, size: MKMapSize(width: 1, height: 1)))
        }
        mapView.setVisibleMapRect(rect, edgePadding: insets, animated: animated)
    }

    private func followChanged() {
        following = follows
        if following, let head = headCoordinate {
            mapView.setCamera(MKMapCamera(lookingAtCenter: head, fromDistance: 2_400, pitch: 0, heading: 0), animated: true)
        } else {
            fit(animated: true)
        }
    }

    private var headCoordinate: CLLocationCoordinate2D? {
        guard let trip, let head = frameInput.head, !trip.points.isEmpty else { return nil }
        let lower = Int(head.rounded(.down)), upper = min(lower + 1, trip.points.count - 1)
        let t = head - Double(lower)
        let a = trip.points[lower], b = trip.points[upper]
        return CLLocationCoordinate2D(latitude: a.latitude + (b.latitude - a.latitude) * t, longitude: a.longitude + (b.longitude - a.longitude) * t)
    }

    private func followHead() {
        guard following, let head = headCoordinate else { return }
        mapView.setCenter(head, animated: false)
    }

    func mapViewDidChangeVisibleRegion(_ mapView: MKMapView) {
        redraw()
    }

    private func redraw() {
        guard let trip, canvas.bounds.width > 0 else { return }
        let screen = trip.points.indices.map { mapView.convert(trip.coordinate($0), toPointTo: canvas) }
        let strokes = TrailPainter(trip: trip, screen: screen, frame: frameInput).paint()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        while layers.count < strokes.count {
            let layer = CAShapeLayer()
            layer.lineCap = .round
            layer.lineJoin = .round
            canvas.layer.addSublayer(layer)
            layers.append(layer)
        }
        for (index, layer) in layers.enumerated() {
            guard index < strokes.count else {
                layer.isHidden = true
                continue
            }
            let stroke = strokes[index]
            let color = stroke.color.resolvedColor(with: traitCollection).cgColor
            layer.isHidden = false
            layer.path = stroke.path
            layer.fillColor = stroke.filled ? color : nil
            layer.strokeColor = stroke.filled ? nil : color
            layer.lineWidth = stroke.width
            layer.lineDashPattern = stroke.dash
        }
        CATransaction.commit()
    }
}

struct TrailMap: UIViewRepresentable {
    var trip: TrailTrip
    var frame = TrailFrame()
    var follows = false
    var interactive = true
    var fitRange: Range<Int>?
    var fitKey = "all"
    var insets = UIEdgeInsets(top: 48, left: 32, bottom: 48, right: 32)

    func makeUIView(context: Context) -> TrailMapUIView {
        let view = TrailMapUIView(interactive: interactive)
        view.trip = trip
        return view
    }

    func updateUIView(_ view: TrailMapUIView, context: Context) {
        view.insets = insets
        view.fitRange = fitRange
        view.fitKey = fitKey
        view.frameInput = frame
        view.follows = follows
    }
}

// Kept apart so the 60 fps playhead redraws only these views; re-rendering the panel resets the segmented control mid-tap.
struct TrailPlaybackMap: View {
    let playback: TrailPlayback
    var style: TrailLineStyle
    var showsRemaining = true
    var follows = false
    var interactive = true
    var insets: UIEdgeInsets

    var body: some View {
        TrailMap(trip: playback.trip, frame: playback.frame(style: style, showsRemaining: showsRemaining), follows: follows,
                 interactive: interactive, insets: insets)
    }
}
