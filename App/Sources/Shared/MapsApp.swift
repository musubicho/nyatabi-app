import LedgerDomain
import MapKit
import SwiftUI
import UIKit

enum MapsApp: CaseIterable, Hashable {
    case apple, google, amap

    var name: String {
        switch self {
        case .apple: String(localized: "Apple Maps")
        case .google: String(localized: "Google Maps")
        case .amap: String(localized: "Amap")
        }
    }

    @MainActor static var installed: [MapsApp] {
        allCases.filter { app in
            switch app {
            case .apple: true
            case .google: UIApplication.shared.canOpenURL(URL(string: "comgooglemaps://")!)
            case .amap: UIApplication.shared.canOpenURL(URL(string: "iosamap://")!)
            }
        }
    }

    @MainActor func open(_ directions: MapsDirections) {
        switch self {
        case .apple:
            let options = [MKLaunchOptionsDirectionsModeKey: Self.appleMode(directions.mode)]
            let destination = Self.mapItem(directions.destination)
            if let origin = directions.origin {
                MKMapItem.openMaps(with: [Self.mapItem(origin), destination], launchOptions: options)
            } else {
                destination.openInMaps(launchOptions: options)
            }
        case .google: UIApplication.shared.open(directions.googleMapsURL)
        case .amap: UIApplication.shared.open(directions.amapURL)
        }
    }

    @MainActor static func actions(_ directions: MapsDirections) -> [UIAction] {
        installed.map { app in UIAction(title: app.name) { _ in app.open(directions) } }
    }

    private static func mapItem(_ place: Place) -> MKMapItem {
        let item = MKMapItem(location: CLLocation(latitude: place.latitude, longitude: place.longitude), address: nil)
        item.name = place.name
        return item
    }

    private static func appleMode(_ mode: TravelMode?) -> String {
        switch mode {
        case .walk: MKLaunchOptionsDirectionsModeWalking
        case .transit: MKLaunchOptionsDirectionsModeTransit
        case .car: MKLaunchOptionsDirectionsModeDriving
        case nil: MKLaunchOptionsDirectionsModeDefault
        }
    }
}

struct DirectionsMenu<Label: View>: View {
    var directions: MapsDirections
    @ViewBuilder var label: () -> Label

    var body: some View {
        let apps = MapsApp.installed
        if apps.count == 1 {
            Button { apps[0].open(directions) } label: { label() }
        } else {
            Menu {
                ForEach(apps, id: \.self) { app in
                    Button(app.name) { app.open(directions) }
                }
            } label: { label() }
        }
    }
}

extension UIButton {
    func showDirections(_ directions: @escaping () -> MapsDirections?) {
        showsMenuAsPrimaryAction = MapsApp.installed.count > 1
        menu = UIMenu(children: [UIDeferredMenuElement.uncached { completion in
            completion(directions().map(MapsApp.actions) ?? [])
        }])
        addAction(UIAction(identifier: UIAction.Identifier("directions")) { [weak self] _ in
            guard self?.showsMenuAsPrimaryAction == false, let directions = directions() else { return }
            MapsApp.apple.open(directions)
        }, for: .primaryActionTriggered)
    }
}
