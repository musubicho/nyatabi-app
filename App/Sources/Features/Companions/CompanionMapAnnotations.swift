import LedgerDomain
import LedgerSync
import MapKit
import SwiftUI

final class CompanionAnnotation: NSObject, MKAnnotation {
    let deviceId: EntityID
    @objc dynamic var coordinate: CLLocationCoordinate2D
    var companion: CompanionLocations.Companion

    init(_ companion: CompanionLocations.Companion, fix: CompanionFix) {
        deviceId = companion.id
        self.companion = companion
        coordinate = CLLocationCoordinate2D(latitude: fix.latitude, longitude: fix.longitude)
    }

    var title: String? { companion.name }
    var subtitle: String? { CompanionTime.ago(companion.fix) }
}

final class CompanionPinView: MKAnnotationView {
    static let reuseIdentifier = "companion-pin"
    private let host = UIHostingController(rootView: CompanionPin(companion: nil, locating: false))
    let locateButton = UIButton(configuration: .borderedProminent())
    let directionsButton = UIButton(configuration: .bordered())

    override init(annotation: MKAnnotation?, reuseIdentifier: String?) {
        super.init(annotation: annotation, reuseIdentifier: reuseIdentifier)
        host.view.backgroundColor = .clear
        host.sizingOptions = .intrinsicContentSize
        addSubview(host.view)
        canShowCallout = true
        displayPriority = .required
        zPriority = .max
        locateButton.configuration?.title = String(localized: "Locate")
        locateButton.configuration?.cornerStyle = .capsule
        locateButton.configuration?.buttonSize = .small
        locateButton.accessibilityIdentifier = "companion-locate"
        directionsButton.configuration?.image = MusubiIcon.glyph(for: "arrow.triangle.turn.up.right.diamond", side: 16)
        directionsButton.configuration?.cornerStyle = .capsule
        directionsButton.configuration?.buttonSize = .small
        directionsButton.accessibilityLabel = String(localized: "Directions")
        locateButton.sizeToFit()
        directionsButton.sizeToFit()
        rightCalloutAccessoryView = locateButton
        leftCalloutAccessoryView = directionsButton
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    func configure(_ companion: CompanionLocations.Companion, locating: Bool) {
        host.rootView = CompanionPin(companion: companion, locating: locating)
        let size = host.view.intrinsicContentSize
        bounds = CGRect(origin: .zero, size: size)
        host.view.frame = bounds
        centerOffset = CGPoint(x: 0, y: -size.height / 2 + 22)
        accessibilityLabel = "\(companion.name), \(CompanionTime.ago(companion.fix))"
        accessibilityIdentifier = "companion-pin-\(companion.id)"
    }
}

private struct CompanionPin: View {
    let companion: CompanionLocations.Companion?
    let locating: Bool

    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { _ in pin }
    }

    @ViewBuilder private var pin: some View {
        if let companion {
            VStack(spacing: 3) {
                AvatarView(name: companion.name, avatar: companion.avatar, size: 40)
                    .overlay(Circle().strokeBorder(.white, lineWidth: 3))
                    .overlay {
                        if locating { ProgressView().controlSize(.small).tint(.white).frame(width: 40, height: 40).background(.black.opacity(0.35), in: Circle()) }
                    }
                    .shadow(color: .black.opacity(0.2), radius: 4, y: 2)
                Text(verbatim: CompanionTime.ago(companion.fix))
                    .font(.caption2.weight(.semibold))
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(Color.cardBackground, in: Capsule())
            }
            .opacity(CompanionTime.isStale(companion.fix) && !locating ? 0.55 : 1)
            .fixedSize()
        }
    }
}
