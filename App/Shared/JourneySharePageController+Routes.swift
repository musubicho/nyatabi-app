import LedgerDomain
import MapKit
import UIKit

struct JourneyShareEstimate {
    var mode: String
    var duration: String?
    var symbol: String
    var suggested: Bool
    var label: String { [mode, duration].compactMap { $0 }.joined(separator: " · ") }
}

extension JourneySharePageController {
    func loadEstimates() {
        guard routeLoading == nil else { return }
        let legs = visible.flatMap(\.legs).filter { estimates[$0.to.id] == nil && !unavailableLegs.contains($0.to.id) }
        routeLoading = Task { [weak self] in
            for leg in legs {
                guard !Task.isCancelled, let self else { return }
                let estimate: JourneyShareEstimate?
                if let kind = leg.transport {
                    estimate = JourneyShareEstimate(mode: PlanStyle.label(for: kind), duration: leg.plannedDuration.map(Self.duration),
                                                    symbol: PlanStyle.symbol(for: kind), suggested: false)
                } else { estimate = await suggestion(for: leg) }
                guard !Task.isCancelled else { return }
                if let estimate { estimates[leg.to.id] = estimate } else { unavailableLegs.insert(leg.to.id) }
                if var snapshot = source?.snapshot(), snapshot.itemIdentifiers.contains(.leg(leg.to.id)) {
                    snapshot.reconfigureItems([.leg(leg.to.id)])
                    await source?.apply(snapshot, animatingDifferences: false)
                }
            }
            self?.routeLoading = nil
        }
    }

    private func suggestion(for leg: JourneyMapDay.Leg) async -> JourneyShareEstimate? {
        guard let from = leg.from.place, let to = leg.to.place else { return nil }
        let start = CLLocation(latitude: from.latitude, longitude: from.longitude)
        let end = CLLocation(latitude: to.latitude, longitude: to.longitude)
        var times: [TravelMode: TimeInterval] = [:]
        for mode in TravelLeg.modesToRequest(distance: start.distance(from: end)) {
            guard !Task.isCancelled else { return nil }
            let request = MKDirections.Request()
            request.source = MKMapItem(location: start, address: nil)
            request.destination = MKMapItem(location: end, address: nil)
            request.transportType = mode == .walk ? .walking : mode == .car ? .automobile : .transit
            let directions = MKDirections(request: request)
            self.directions = directions
            if let eta = try? await directions.calculateETA() { times[mode] = eta.expectedTravelTime }
        }
        guard let mode = TravelLeg.pick(times), let time = times[mode] else { return nil }
        let (name, symbol): (String, String) = switch mode {
        case .walk: (String(localized: "Walk"), "figure.walk")
        case .car: (String(localized: "Drive"), "car.fill")
        case .transit: (String(localized: "Transit"), "tram.fill")
        }
        return JourneyShareEstimate(mode: name, duration: Self.duration(time), symbol: symbol, suggested: true)
    }

    private static func duration(_ seconds: TimeInterval) -> String {
        let formatter = DateComponentsFormatter()
        formatter.allowedUnits = [.hour, .minute]
        formatter.unitsStyle = .short
        return formatter.string(from: seconds) ?? ""
    }
}
