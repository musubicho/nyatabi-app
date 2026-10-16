import LedgerDomain
import MapKit
import SwiftUI
import UIKit

final class FootprintRegionFill: MKPolygon {}

final class FootprintGlowOverlay: NSObject, MKOverlay {
    let points: [MKMapPoint]
    let boundingMapRect: MKMapRect
    var coordinate: CLLocationCoordinate2D { boundingMapRect.isNull ? CLLocationCoordinate2D() : MKMapPoint(x: boundingMapRect.midX, y: boundingMapRect.midY).coordinate }

    init(_ points: [GeoPoint]) {
        self.points = points.map { MKMapPoint(CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude)) }
        boundingMapRect = self.points.reduce(MKMapRect.null) { $0.union(MKMapRect(x: $1.x, y: $1.y, width: 1, height: 1)) }.insetBy(dx: -200_000, dy: -200_000)
    }
}

final class FootprintGlowRenderer: MKOverlayRenderer {
    override func draw(_ mapRect: MKMapRect, zoomScale: MKZoomScale, in context: CGContext) {
        guard let glow = overlay as? FootprintGlowOverlay else { return }
        let radius = 5 / zoomScale, halo = 11 / zoomScale
        let area = mapRect.insetBy(dx: -halo, dy: -halo)
        for point in glow.points where area.contains(point) {
            let center = self.point(for: point)
            context.setFillColor(UIColor.accent.withAlphaComponent(0.22).cgColor)
            context.fillEllipse(in: CGRect(x: center.x - halo, y: center.y - halo, width: halo * 2, height: halo * 2))
            context.setFillColor(UIColor.accent.cgColor)
            context.fillEllipse(in: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
        }
    }
}

extension FootprintBrowserViewController {
    var mapStyle: FootprintMapStyle { FootprintMapStyle.stored.available(pro: BillingModel.shared.isPro) }

    func setUpBaseMap() {
        let item = UIBarButtonItem(image: UIImage(systemName: "square.3.layers.3d"), primaryAction: UIAction { [weak self] _ in self?.presentStyles() })
        item.accessibilityLabel = String(localized: "Map Style")
        item.accessibilityIdentifier = "footprint-map-style"
        navigationItem.rightBarButtonItem = item
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self, _) in self.applyBaseMap() }
        applyBaseMap()
    }

    func applyBaseMap() {
        let style = mapStyle, dark = traitCollection.userInterfaceStyle == .dark
        if let tileOverlay, tileOverlay.style == style, tileOverlay.dark == dark { return }
        if let tileOverlay { mapView.removeOverlay(tileOverlay) }
        tileOverlay = nil
        tileRenderer = nil
        if style.drawsTiles {
            let overlay = FootprintTileOverlay(style: style, dark: dark)
            mapView.insertOverlay(overlay, at: 0, level: .aboveLabels)
            tileOverlay = overlay
        }
        highlightKey = nil
        renderHighlights()
    }

    var mapZoom: Double { FootprintTileMath.zoom(longitudeDelta: mapView.region.span.longitudeDelta, width: Double(mapView.bounds.width)) }

    func updateBaseFade() {
        guard let tileRenderer, let tileOverlay, mapView.bounds.width > 0 else { return }
        let alpha = CGFloat(FootprintTileMath.alpha(zoom: mapZoom, stops: tileOverlay.style.alphaStops))
        if abs(tileRenderer.alpha - alpha) > 0.01 { tileRenderer.alpha = alpha }
    }

    func revealStyle(_ style: FootprintMapStyle) {
        guard style.drawsTiles, mapView.bounds.width > 0 else { return }
        let target = FootprintTileMath.deepestZoom(showing: style.shownAlpha, stops: style.alphaStops)
        guard mapZoom > target + 0.25 else { return }
        let factor = pow(2, mapZoom - target), span = mapView.region.span
        let wider = MKCoordinateSpan(latitudeDelta: min(170, span.latitudeDelta * factor), longitudeDelta: min(360, span.longitudeDelta * factor))
        mapView.setRegion(MKCoordinateRegion(center: mapView.centerCoordinate, span: wider), animated: !UIAccessibility.isReduceMotionEnabled)
    }

    func renderHighlights() {
        let style = mapStyle
        let cities: [LifetimeCity]
        if case .day = scope { cities = [] } else { cities = data.cities(in: rangeInterval) }
        let key = "\(style.rawValue)|\(cities.map(FootprintBrowserData.id).sorted())"
        guard key != highlightKey else { return }
        highlightKey = key
        mapView.removeOverlays(mapView.overlays.filter { $0 is FootprintGlowOverlay || $0 is FootprintRegionFill })
        guard let tileOverlay else { return }
        var overlays: [any MKOverlay] = []
        switch style {
        case .dots where !cities.isEmpty:
            overlays = [FootprintGlowOverlay(cities.map(\.center))]
        case .regions:
            let visited = Set(cities.compactMap { ShareRegions.region(containing: $0.center, in: ShareMapAssets.japan)?.id })
            overlays = ShareMapAssets.japan.filter { visited.contains($0.id) }.flatMap { region in
                region.rings.map { ring in
                    let coordinates = ring.map { CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude) }
                    return FootprintRegionFill(coordinates: coordinates, count: coordinates.count)
                }
            }
        default: break
        }
        for overlay in overlays { mapView.insertOverlay(overlay, above: tileOverlay) }
    }

    func baseRenderer(for overlay: any MKOverlay) -> MKOverlayRenderer? {
        switch overlay {
        case let tiles as FootprintTileOverlay:
            let renderer = MKTileOverlayRenderer(tileOverlay: tiles)
            tileRenderer = renderer
            updateBaseFade()
            return renderer
        case let glow as FootprintGlowOverlay:
            return FootprintGlowRenderer(overlay: glow)
        case let fill as FootprintRegionFill:
            let renderer = MKPolygonRenderer(polygon: fill)
            renderer.fillColor = UIColor.accent.withAlphaComponent(0.22)
            renderer.strokeColor = UIColor.accent.withAlphaComponent(0.5)
            renderer.lineWidth = 0.8
            return renderer
        default:
            return nil
        }
    }

    func presentStyles() {
        let pro = BillingModel.shared.isPro
        let sheet = UIHostingController(rootView: FootprintMapStyleSheet(selected: mapStyle, pro: pro) { [weak self] style in
            guard let self else { return }
            presentedTop.dismiss(animated: true) { [weak self] in
                guard let self else { return }
                if style.isPro && !pro {
                    presentedTop.present(PaywallViewController(context: .mapStyle), animated: true)
                } else {
                    FootprintMapStyle.stored = style
                    applyBaseMap()
                    revealStyle(style)
                }
            }
        })
        sheet.view.backgroundColor = .pageBackground
        sheet.sheetPresentationController?.detents = [.medium()]
        sheet.sheetPresentationController?.prefersGrabberVisible = true
        presentedTop.present(sheet, animated: true)
    }

    var presentedTop: UIViewController {
        var top: UIViewController = self
        while let presented = top.presentedViewController, !presented.isBeingDismissed { top = presented }
        return top
    }
}

struct FootprintMapStyleSheet: View {
    let selected: FootprintMapStyle
    let pro: Bool
    var onPick: (FootprintMapStyle) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.l) {
            Text("Map Style").font(.title3.weight(.bold))
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: Spacing.m), count: 3), spacing: Spacing.l) {
                ForEach(FootprintMapStyle.allCases) { style in
                    Button { onPick(style) } label: { tile(style) }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("footprint-map-style-\(style.rawValue)")
                }
            }
            Text("Zoomed in to a street, the map switches to Apple Maps so street and shop names stay readable.").font(.footnote).foregroundStyle(.secondary)
            Spacer(minLength: 0)
        }
        .padding(Spacing.l)
        .padding(.top, Spacing.s)
        .background(Color.pageBackground)
    }

    private func tile(_ style: FootprintMapStyle) -> some View {
        VStack(spacing: Spacing.s) {
            MusubiIcon(symbol: style.symbol, size: 34)
                .frame(maxWidth: .infinity, minHeight: 72)
                .background(Color.cardBackground, in: RoundedRectangle(cornerRadius: Spacing.radius, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: Spacing.radius, style: .continuous)
                        .strokeBorder(style == selected ? Color.accentColor : Color.clear, lineWidth: 2)
                }
                .overlay(alignment: .topTrailing) {
                    if style.isPro && !pro { Image(musubiGlyph: "lock", side: 12).foregroundStyle(.secondary).padding(Spacing.s) }
                }
            Text(style.title).font(.footnote.weight(style == selected ? .semibold : .regular))
        }
    }
}
