import AppDiagnostics
import CoreLocation
import Foundation
import LedgerDomain
import LedgerPersistence
import MapKit

// recall_footprint on the device: stays from the local footprint, and for the newest few an area name and nearby Apple Maps places.
// Only stay times, centres and place candidates leave here; the track itself never does.
enum FootprintRecall {
    static let lookups = 6
    private static let radius: CLLocationDistance = 150

    struct Place: Codable, Sendable {
        var placeId: String
        var name: String
        var address: String?
        var latitude: Double
        var longitude: Double
        // A CategoryPresets id guessed from the Apple Maps point-of-interest kind.
        var category: String?
    }

    struct Recorded: Codable, Sendable {
        var start: Double
        var end: Double
        var merchant: String
        var amount: String
        var currency: String
    }

    struct Stay: Codable, Sendable {
        var start: Double
        var end: Double
        var latitude: Double
        var longitude: Double
        var area: String?
        var places: [Place]?
    }

    private struct Reply: Encodable {
        var status = "ok"
        var stays: [Stay]
        var more: Bool
        var recorded: [Recorded]?
    }

    static func live(_ arguments: Data) async throws -> Data {
        guard let args = try JSONSerialization.jsonObject(with: arguments) as? [Any], let request = args.first as? [String: Any],
              let from = request["fromMs"] as? Double, let to = request["toMs"] as? Double, to > from else { throw URLError(.cannotParseResponse) }
        let store = await MainActor.run { FootprintRecorder.shared.store }
        let window = DateInterval(start: Date(timeIntervalSince1970: from / 1000), end: Date(timeIntervalSince1970: to / 1000))
        if request["need"] as? String == "backfill" { return try await backfill(request, store: store, window: window) }
        let recall: (stays: [FootprintSegment], more: Bool)
        do {
            guard try store.stats().points > 0 else { return status("off") }
            recall = FootprintTimeline.recall(try store.assessments(in: window), in: window)
        } catch {
            return status("failed")
        }
        var stays = recall.stays.map { stay in
            Stay(start: (stay.range.start.timeIntervalSince1970 * 1000).rounded(), end: (stay.range.end.timeIntervalSince1970 * 1000).rounded(),
                 latitude: stay.center.latitude, longitude: stay.center.longitude)
        }
        let lookup = request["need"] as? String != "list"
        let centers = recall.stays.prefix(lookups).map { CLLocationCoordinate2D(latitude: $0.center.latitude, longitude: $0.center.longitude) }
        let found = await withTaskGroup(of: (Int, String?, [Place]).self) { group in
            for (index, center) in centers.enumerated() {
                group.addTask { (index, await area(center), lookup ? await places(near: center) : []) }
            }
            return await group.reduce(into: [(Int, String?, [Place])]()) { $0.append($1) }
        }
        for (index, area, places) in found {
            stays[index].area = area
            if lookup { stays[index].places = places }
        }
        return try JSONEncoder().encode(Reply(stays: stays, more: recall.more))
    }

    private static func status(_ value: String) -> Data { Data(#"{"status":"\#(value)"}"#.utf8) }

    private static func millis(_ date: Date) -> Double { (date.timeIntervalSince1970 * 1000).rounded() }

    // Stays in the window with no spend near them, each with nearby places; plus the ones already recorded, for the card's folded line.
    private static func backfill(_ request: [String: Any], store: FootprintStore, window: DateInterval) async throws -> Data {
        guard let ledgerId = (request["ledgerId"] as? String).flatMap(EntityID.init) else { throw URLError(.cannotParseResponse) }
        let stays: [FootprintSegment]
        do {
            guard try store.stats().points > 0 else { return status("off") }
            stays = FootprintTimeline.recall(try store.assessments(in: window), in: window, limit: 60).stays
        } catch {
            return status("failed")
        }
        let ledgers = await MainActor.run { AppServices.store }
        let spends = (try? ledgers.recordedSpends(ledgerId: ledgerId, in: window)) ?? []
        let split = FootprintBackfill.split(stays, spends: spends.map { FootprintBackfill.Spend(at: $0.occurredAt, point: $0.point) }, timeZone: .current)
        let centers = split.open.map { CLLocationCoordinate2D(latitude: $0.center.latitude, longitude: $0.center.longitude) }
        let found = await withTaskGroup(of: (Int, String?, [Place]).self) { group in
            for (index, center) in centers.enumerated() {
                group.addTask { (index, await area(center), await places(near: center)) }
            }
            return await group.reduce(into: [Int: (String?, [Place])]()) { $0[$1.0] = ($1.1, $1.2) }
        }
        let open = split.open.enumerated().map { index, stay in
            Stay(start: millis(stay.range.start), end: millis(stay.range.end), latitude: stay.center.latitude, longitude: stay.center.longitude,
                 area: found[index]?.0, places: found[index]?.1 ?? [])
        }
        let recorded = split.recorded.map { item in
            let spend = spends[item.expenseIndex]
            return Recorded(start: millis(item.stay.range.start), end: millis(item.stay.range.end), merchant: spend.merchant,
                            amount: "\(spend.total.decimal)", currency: spend.total.currency)
        }
        return try JSONEncoder().encode(Reply(stays: open, more: false, recorded: recorded))
    }

    @MainActor private static func area(_ center: CLLocationCoordinate2D) async -> String? {
        guard let request = MKReverseGeocodingRequest(location: CLLocation(latitude: center.latitude, longitude: center.longitude)) else { return nil }
        let name = try? await withTimeout { () -> String? in
            let item = try await NetworkDiagnostics.measure("maps.reverseGeocode", { try await request.mapItems.first })
            return (item?.name ?? item?.addressRepresentations?.cityName)?.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return (name ?? nil).flatMap { $0.isEmpty ? nil : String($0.prefix(200)) }
    }

    @MainActor private static func places(near center: CLLocationCoordinate2D) async -> [Place] {
        let request = MKLocalPointsOfInterestRequest(center: center, radius: radius)
        let here = CLLocation(latitude: center.latitude, longitude: center.longitude)
        let found = try? await withTimeout { () -> [Place] in
            let items = try await NetworkDiagnostics.measure("maps.nearby", { try await MKLocalSearch(request: request).start().mapItems })
            return items.sorted { $0.location.distance(from: here) < $1.location.distance(from: here) }.prefix(5).compactMap { item in
                guard let name = item.name?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty else { return nil }
                let coordinate = item.location.coordinate
                let address = item.address?.fullAddress.trimmingCharacters(in: .whitespacesAndNewlines)
                return Place(placeId: item.identifier?.rawValue ?? "\(coordinate.latitude),\(coordinate.longitude)", name: String(name.prefix(200)),
                             address: address.flatMap { $0.isEmpty ? nil : String($0.prefix(500)) }, latitude: coordinate.latitude, longitude: coordinate.longitude,
                             category: item.pointOfInterestCategory.flatMap(category))
            }
        }
        return found ?? []
    }

    private static func category(_ kind: MKPointOfInterestCategory) -> String? {
        switch kind {
        case .restaurant: "food"
        case .cafe: "drinks"
        case .bakery: "desserts"
        case .nightlife, .brewery, .winery, .distillery: "alcohol"
        case .foodMarket: "groceries"
        case .store: "shopping"
        case .hotel: "lodging"
        case .museum, .amusementPark, .aquarium, .zoo, .nationalPark, .castle, .landmark: "tickets"
        case .movieTheater, .theater, .spa: "entertainment"
        case .pharmacy, .hospital: "medical"
        case .gasStation, .parking, .evCharger: "driving"
        case .publicTransport, .airport: "transit"
        default: nil
        }
    }

    @MainActor private static func withTimeout<T: Sendable>(_ work: @escaping @MainActor () async throws -> T) async throws -> T {
        try await withThrowingTaskGroup(of: T.self) { group in
            group.addTask { try await work() }
            group.addTask {
                try await Task.sleep(for: .seconds(3))
                throw CancellationError()
            }
            defer { group.cancelAll() }
            guard let first = try await group.next() else { throw CancellationError() }
            return first
        }
    }
}
