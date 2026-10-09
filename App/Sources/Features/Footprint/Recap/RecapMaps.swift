import AppDiagnostics
import LedgerDomain
import MapKit
import UIKit

struct RecapSnapshot {
    var image: UIImage
    var frame: CGRect
}

struct RecapChapterMap {
    var rect: MKMapRect
    var overview: RecapSnapshot?
    var detail: RecapSnapshot?

    func unit(_ coordinate: CLLocationCoordinate2D) -> CGPoint {
        let point = MKMapPoint(coordinate)
        return CGPoint(x: (point.x - rect.minX) / rect.width, y: (point.y - rect.minY) / rect.height)
    }
}

enum RecapMaps {
    static let followZoom: CGFloat = 2.2
    private static let minimumSpan: Double = 1_500

    static func rect(_ trip: TrailTrip, points: Range<Int>, area: CGSize, insets: UIEdgeInsets) -> MKMapRect {
        let main = trip.segments.filter { $0.count >= 5 }.flatMap { Array($0.clamped(to: points)) }
        var bounds = MKMapRect.null
        for index in main.isEmpty ? Array(points) : main {
            bounds = bounds.union(MKMapRect(origin: MKMapPoint(trip.coordinate(index)), size: MKMapSize(width: 1, height: 1)))
        }
        let span = minimumSpan * MKMapPointsPerMeterAtLatitude(bounds.origin.coordinate.latitude)
        let inner = CGSize(width: area.width - insets.left - insets.right, height: area.height - insets.top - insets.bottom)
        let perPoint = max(max(bounds.width, span) / inner.width, max(bounds.height, span) / inner.height)
        return MKMapRect(x: bounds.midX - (inner.width / 2 + insets.left) * perPoint, y: bounds.midY - (inner.height / 2 + insets.top) * perPoint,
                         width: area.width * perPoint, height: area.height * perPoint)
    }

    static func chapter(_ rect: MKMapRect, area: CGSize) async -> RecapChapterMap {
        async let overview = snapshot(rect, size: area)
        async let detail = snapshot(rect, size: CGSize(width: area.width * followZoom, height: area.height * followZoom))
        return await RecapChapterMap(rect: rect, overview: overview, detail: detail)
    }

    // The snapshotter may widen the requested rect, so each image is placed by where it actually drew the rect's corners.
    private static func snapshot(_ rect: MKMapRect, size: CGSize) async -> RecapSnapshot? {
        let options = MKMapSnapshotter.Options()
        options.mapRect = rect
        options.size = size
        options.scale = RecapVideo.scale
        options.traitCollection = UITraitCollection(userInterfaceStyle: .light)
        options.preferredConfiguration = MKStandardMapConfiguration(elevationStyle: .flat, emphasisStyle: .muted)
        options.pointOfInterestFilter = .excludingAll
        guard let snapshot = try? await NetworkDiagnostics.measure("maps.snapshot", { try await MKMapSnapshotter(options: options).start() }) else { return nil }
        let a = snapshot.point(for: MKMapPoint(x: rect.minX, y: rect.minY).coordinate)
        let b = snapshot.point(for: MKMapPoint(x: rect.maxX, y: rect.maxY).coordinate)
        let span = CGSize(width: b.x - a.x, height: b.y - a.y)
        guard span.width > 0, span.height > 0 else { return nil }
        return RecapSnapshot(image: snapshot.image, frame: CGRect(x: -a.x / span.width, y: -a.y / span.height,
                                                                  width: size.width / span.width, height: size.height / span.height))
    }
}
