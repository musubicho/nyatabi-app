import AppDiagnostics
import CoreLocation
import LedgerDomain
import LedgerPersistence
import MapKit

enum PlanRouteLoader {
    enum Outcome: Sendable {
        case time(TimeInterval)
        case noRoute
        case failed
    }

    static func load(_ cached: PlanRoute?, items: [PlanProposal.Item], ledger: Ledger, skip: Set<Int> = [],
                     onUpdate: @MainActor (_ route: PlanRoute, _ save: Bool) -> Void) async {
        var route = cached ?? PlanRoute()
        await onUpdate(route, false)
        let pending = route.pendingItems(items).filter { !skip.contains($0) }
        if !pending.isEmpty {
            let found = await resolve(pending.compactMap { index in items[index].place.map { (index, $0) } }, ledgerId: ledger.id)
            route.resolve(found)
            // PlaceSearch returns [] both offline and for a miss; an all-miss batch is likely offline, so it stays unsaved and retries.
            await onUpdate(route, found.contains { $0.place != nil })
        }

        let places = places(for: route)
        let order = PlanRoute.order(items, resolved: Array(places.keys))
        let previous = Dictionary(route.legs.map { ([$0.from, $0.to], $0) }, uniquingKeysWith: { first, _ in first })
        route.legs = PlanRoute.legsBetween(items, order: order).map { previous[[$0.from, $0.to]] ?? $0 }
        await onUpdate(route, false)

        let zone = ledger.timeZone ?? TimeZone.current.identifier
        for index in route.legs.indices {
            let leg = route.legs[index]
            guard let start = places[leg.from], let end = places[leg.to] else { continue }
            let from = CLLocation(latitude: start.latitude, longitude: start.longitude)
            let to = CLLocation(latitude: end.latitude, longitude: end.longitude)
            let missing = TravelLeg.modesToRequest(distance: from.distance(from: to)).filter { leg.times[$0] == nil && !leg.noRoute.contains($0) }
            guard !missing.isEmpty else { continue }
            let arrival = LocalClock.instant(items[leg.to].startDate, items[leg.to].startTime, zone).flatMap { $0 > .now ? $0 : nil }
            let outcomes = await withTaskGroup(of: (TravelMode, Outcome).self) { group in
                for mode in missing { group.addTask { (mode, await eta(mode, from: from, to: to, arrival: arrival)) } }
                return await group.reduce(into: []) { $0.append($1) }
            }
            for (mode, outcome) in outcomes {
                switch outcome {
                case .time(let seconds): route.legs[index].times[mode] = seconds
                case .noRoute: route.legs[index].noRoute.insert(mode)
                case .failed: break
                }
            }
            await onUpdate(route, true)
        }
    }

    static func places(for route: PlanRoute) -> [Int: Candidate] {
        Dictionary(route.stops.compactMap { stop in stop.place.map { (stop.item, $0) } }, uniquingKeysWith: { first, _ in first })
    }

    nonisolated(unsafe) static var debugPlaces: [String: Candidate]?
    #if DEBUG
    nonisolated(unsafe) static var debugETA: (@MainActor (TravelMode, CLLocationDistance) async -> TimeInterval)?
    #endif

    private static func resolve(_ hints: [(Int, PlanProposal.Place)], ledgerId: EntityID) async -> [PlanRoute.Stop] {
        if let fixed = debugPlaces {
            try? await Task.sleep(for: .milliseconds(600))
            return hints.map { PlanRoute.Stop(item: $0.0, place: fixed[$0.1.name]) }
        }
        return await withTaskGroup(of: PlanRoute.Stop.self) { group in
            for (item, place) in hints {
                group.addTask {
                    let found = await PlaceSearch.search(hint: PlaceHint(name: place.name, area: place.area), ledgerId: ledgerId, occurredAt: Date())
                    return PlanRoute.Stop(item: item, place: PlaceMatching.confident(found))
                }
            }
            return await group.reduce(into: []) { $0.append($1) }.sorted { $0.item < $1.item }
        }
    }

    @MainActor static func eta(_ mode: TravelMode, from: CLLocation, to: CLLocation, arrival: Date?) async -> Outcome {
        guard !Task.isCancelled else { return .failed }
        #if DEBUG
        if let debugETA { return .time(await debugETA(mode, from.distance(from: to))) }
        #endif
        let request = MKDirections.Request()
        request.source = MKMapItem(location: from, address: nil)
        request.destination = MKMapItem(location: to, address: nil)
        request.transportType = switch mode {
        case .walk: .walking
        case .transit: .transit
        case .car: .automobile
        }
        if let arrival { request.arrivalDate = arrival }
        let pending = ETARequest(request: request)
        let trace = NetworkDiagnostics.Request("maps.route")
        await NetworkDiagnostics.shared.record(trace, phase: "started")
        do {
            let time = try await withTaskCancellationHandler {
                try await pending.time()
            } onCancel: {
                Task { @MainActor in pending.cancel() }
            }
            await NetworkDiagnostics.shared.record(trace, phase: "completed")
            return .time(time)
        } catch let error as MKError where error.code == .directionsNotFound || error.code == .placemarkNotFound {
            await NetworkDiagnostics.shared.record(trace, phase: "failed", error: error)
            return .noRoute
        } catch {
            await NetworkDiagnostics.shared.record(trace, phase: "failed", error: error)
            return .failed
        }
    }
}

// MapKit requests are not Sendable. Keep their creation, execution and
// cancellation on the main actor, including cancellation from a task group.
@MainActor private final class ETARequest {
    private let directions: MKDirections
    init(request: MKDirections.Request) { directions = MKDirections(request: request) }
    func cancel() { directions.cancel() }
    func time() async throws -> TimeInterval {
        try Task.checkCancellation()
        return try await withCheckedThrowingContinuation { continuation in
            directions.calculateETA { response, error in
                if let response { continuation.resume(returning: response.expectedTravelTime) }
                else { continuation.resume(throwing: error ?? URLError(.unknown)) }
            }
        }
    }
}
