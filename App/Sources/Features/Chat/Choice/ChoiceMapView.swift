import AppDiagnostics
import MapKit
import UIKit

// A still map with numbered pins: chat rows cannot host a live MKMapView without fighting the list's scrolling.
final class ChoiceMapView: UIView {
    struct Pin: Equatable {
        let ref: Int
        let latitude: Double
        let longitude: Double
    }

    var onTap: ((Int) -> Void)?
    private let image = UIImageView()
    private var pins: [Pin] = []
    private var user: CLLocationCoordinate2D?
    private var selected: Int?
    private var sealed = false
    private var buttons: [UIButton] = []
    private let dot = UIView()
    private let ring = CAShapeLayer()
    private var rendered: (key: String, snapshot: MKMapSnapshotter.Snapshot)?
    private var loading: Task<Void, Never>?

    private static let cache: NSCache<NSString, MKMapSnapshotter.Snapshot> = {
        let cache = NSCache<NSString, MKMapSnapshotter.Snapshot>()
        cache.countLimit = 40
        return cache
    }()

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = UIColor.iconInk.withAlphaComponent(0.06)
        layer.cornerRadius = Spacing.m
        layer.cornerCurve = .continuous
        clipsToBounds = true
        image.contentMode = .scaleAspectFill
        image.frame = bounds
        image.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        addSubview(image)
        dot.bounds = CGRect(x: 0, y: 0, width: 14, height: 14)
        dot.layer.cornerRadius = 7
        dot.layer.borderWidth = 2.5
        dot.layer.borderColor = UIColor.white.cgColor
        dot.backgroundColor = .systemBlue
        dot.isHidden = true
        addSubview(dot)
        ring.fillColor = UIColor.clear.cgColor
        ring.lineWidth = 2
        ring.lineDashPattern = [5, 4]
        layer.addSublayer(ring)
        isAccessibilityElement = false
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self, _) in self.setNeedsLayout() }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    func show(pins: [Pin], user: CLLocationCoordinate2D?, selected: Int?, sealed: Bool) {
        let changed = pins != self.pins || user?.latitude != self.user?.latitude || user?.longitude != self.user?.longitude
        self.pins = pins
        self.user = user
        self.selected = selected
        self.sealed = sealed
        if changed {
            buttons.forEach { $0.removeFromSuperview() }
            buttons = pins.map(makeButton)
            rendered = nil
        }
        setNeedsLayout()
    }

    private func makeButton(_ pin: Pin) -> UIButton {
        let button = UIButton(primaryAction: UIAction { [weak self] _ in self?.onTap?(pin.ref) })
        button.bounds = CGRect(x: 0, y: 0, width: 26, height: 26)
        button.layer.cornerRadius = 13
        button.layer.borderWidth = 1.5
        button.titleLabel?.font = .monospacedDigitSystemFont(ofSize: 13, weight: .bold)
        // A place picked on the full map has no number on the card; its pin is a plain dot.
        button.setTitle(pin.ref > 0 ? "\(pin.ref)" : nil, for: .normal)
        button.accessibilityLabel = pin.ref > 0 ? String(localized: "Place \(pin.ref)") : nil
        if pin.ref <= 0 { button.bounds = CGRect(x: 0, y: 0, width: 16, height: 16); button.layer.cornerRadius = 8 }
        button.isHidden = true
        addSubview(button)
        return button
    }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        // Pins are small on a small map; take the nearest one within a finger's reach.
        guard bounds.contains(point), onTap != nil else { return nil }
        let nearest = buttons.filter { !$0.isHidden }.min { $0.center.distance(to: point) < $1.center.distance(to: point) }
        return nearest.flatMap { $0.center.distance(to: point) < 30 ? $0 : nil } ?? super.hitTest(point, with: event)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width > 0, bounds.height > 0, !pins.isEmpty else { return }
        let dark = traitCollection.userInterfaceStyle == .dark
        let key = cacheKey(dark: dark)
        if let rendered, rendered.key == key { return place(rendered.snapshot) }
        if let cached = Self.cache.object(forKey: key as NSString) {
            rendered = (key, cached)
            image.image = cached.image
            return place(cached)
        }
        // The pins sit on the old image until the new one arrives; hide them rather than show them in the wrong place.
        buttons.forEach { $0.isHidden = true }
        dot.isHidden = true
        ring.isHidden = true
        loading?.cancel()
        let options = snapshotOptions(dark: dark)
        loading = Task { [weak self] in
            guard let snapshot = try? await NetworkDiagnostics.measure("maps.snapshot", { try await MKMapSnapshotter(options: options).start() }),
                  !Task.isCancelled, let self else { return }
            Self.cache.setObject(snapshot, forKey: key as NSString)
            guard cacheKey(dark: traitCollection.userInterfaceStyle == .dark) == key else { return }
            rendered = (key, snapshot)
            UIView.transition(with: image, duration: 0.2, options: .transitionCrossDissolve) { self.image.image = snapshot.image }
            place(snapshot)
        }
    }

    private func place(_ snapshot: MKMapSnapshotter.Snapshot) {
        for (pin, button) in zip(pins, buttons) {
            button.center = snapshot.point(for: CLLocationCoordinate2D(latitude: pin.latitude, longitude: pin.longitude))
            button.isHidden = false
            let on = pin.ref == selected
            button.backgroundColor = on ? .tintColor : .cardBackground
            button.setTitleColor(on ? .onAccent : .label, for: .normal)
            button.layer.borderColor = (on ? UIColor.cardBackground : UIColor.iconInk.withAlphaComponent(0.35)).cgColor
            button.layer.zPosition = on ? 2 : 1
        }
        dot.isHidden = user == nil
        if let user { dot.center = snapshot.point(for: user) }
        let sealedPin = sealed ? zip(pins, buttons).first { $0.0.ref == selected }?.1 : nil
        ring.isHidden = sealedPin == nil
        if let sealedPin {
            ring.strokeColor = UIColor.tintColor.cgColor
            ring.path = UIBezierPath(ovalIn: CGRect(x: sealedPin.center.x - 22, y: sealedPin.center.y - 22, width: 44, height: 44)).cgPath
            ring.zPosition = 3
        }
    }

    private var region: MKCoordinateRegion {
        let points = pins.map { CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude) } + [user].compactMap { $0 }
        let lats = points.map(\.latitude), lngs = points.map(\.longitude)
        let center = CLLocationCoordinate2D(latitude: ((lats.min() ?? 0) + (lats.max() ?? 0)) / 2, longitude: ((lngs.min() ?? 0) + (lngs.max() ?? 0)) / 2)
        let aspect = Double(bounds.width / max(1, bounds.height))
        let latSpan = max(((lats.max() ?? 0) - (lats.min() ?? 0)) * 1.7, 0.0025)
        let lngSpan = max(((lngs.max() ?? 0) - (lngs.min() ?? 0)) * 1.4, latSpan * aspect)
        return MKCoordinateRegion(center: center, span: MKCoordinateSpan(latitudeDelta: max(latSpan, lngSpan / aspect), longitudeDelta: lngSpan))
    }

    private func snapshotOptions(dark: Bool) -> MKMapSnapshotter.Options {
        let options = MKMapSnapshotter.Options()
        options.region = region
        options.size = bounds.size
        options.traitCollection = UITraitCollection(traitsFrom: [UITraitCollection(userInterfaceStyle: dark ? .dark : .light),
                                                                 UITraitCollection(displayScale: traitCollection.displayScale)])
        options.pointOfInterestFilter = .excludingAll
        return options
    }

    private func cacheKey(dark: Bool) -> String {
        let coordinates = (pins.map { String(format: "%.5f,%.5f", $0.latitude, $0.longitude) } + [user.map { String(format: "%.5f,%.5f", $0.latitude, $0.longitude) } ?? "-"])
        return coordinates.joined(separator: ";") + String(format: "|%.0fx%.0f@%.0f", bounds.width, bounds.height, traitCollection.displayScale) + (dark ? "d" : "")
    }
}

private extension CGPoint {
    func distance(to other: CGPoint) -> CGFloat { hypot(x - other.x, y - other.y) }
}
