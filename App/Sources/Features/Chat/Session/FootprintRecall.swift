import AppDiagnostics
import CoreLocation
import Foundation
import LedgerDomain
import LedgerPersistence
import MapKit

// The footprint reads behind code mode's read_footprint and footprint_places, and propose_backfill.
// track hands the raw points to the script sandbox on this phone; the model sees only what the script returns.
enum FootprintRecall {
    // Kept in step with MAX_POINTS and MAX_SPOTS in Harness modes/code/footprint.ts.
    private static let maxPoints = 50_000
    private static let maxSpots = 6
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
        var recorded: [Recorded]?
    }

    private struct Point: Encodable {
        var t: Double
        var latitude: Double
        var longitude: Double
        var accuracy: Double
    }

    private struct Visit: Encodable {
        var start: Double
        var end: Double
        var latitude: Double
        var longitude: Double
    }

    private struct Track: Encodable {
        var status = "ok"
        var points: [Point]
        var visits: [Visit]
    }

    static func live(_ arguments: Data) async throws -> Data {
        guard let args = try JSONSerialization.jsonObject(with: arguments) as? [Any], let request = args.first as? [String: Any] else {
            throw URLError(.cannotParseResponse)
        }
        let store = await MainActor.run { FootprintRecorder.shared.store }
        switch request["need"] as? String {
        case "track": return try track(window(request), store: store)
        case "places": return try await places(request)
        case "backfill": return try await backfill(request, store: store, window: window(request))
        default: throw URLError(.cannotParseResponse)
        }
    }

    private static func window(_ request: [String: Any]) throws -> DateInterval {
        guard let from = request["fromMs"] as? Double, let to = request["toMs"] as? Double, to > from else { throw URLError(.cannotParseResponse) }
        return DateInterval(start: Date(timeIntervalSince1970: from / 1000), end: Date(timeIntervalSince1970: to / 1000))
    }

    // Every recorded point in the window and the system visits overlapping it; no stop detection, so nothing depends on classification.
    private static func track(_ window: DateInterval, store: FootprintStore) throws -> Data {
        let points: [TrackPoint], visits: [LedgerDomain.Stay]
        do {
            guard try store.stats().points > 0 else { return status("off") }
            points = try store.points(in: [window])
            visits = try store.stays(since: window.start).filter { $0.arrivedAt < window.end }
        } catch {
            return status("failed")
        }
        guard points.count <= maxPoints else { return status("too_many") }
        return try JSONEncoder().encode(Track(
            points: points.map { Point(t: millis($0.at), latitude: $0.latitude, longitude: $0.longitude, accuracy: $0.accuracy) },
            visits: visits.map { Visit(start: millis($0.arrivedAt), end: millis($0.departedAt), latitude: $0.center.latitude, longitude: $0.center.longitude) }))
    }

    // An area name and nearby places for each stop the script found.
    private static func places(_ request: [String: Any]) async throws -> Data {
        guard let spots = request["spots"] as? [[String: Any]], (1...maxSpots).contains(spots.count) else { throw URLError(.cannotParseResponse) }
        let stays = try spots.map { spot in
            guard let start = spot["fromMs"] as? Double, let end = spot["toMs"] as? Double, end >= start,
                  let latitude = spot["latitude"] as? Double, let longitude = spot["longitude"] as? Double,
                  CLLocationCoordinate2DIsValid(CLLocationCoordinate2D(latitude: latitude, longitude: longitude)) else { throw URLError(.cannotParseResponse) }
            return Stay(start: start, end: end, latitude: latitude, longitude: longitude)
        }
        let found = await lookUp(stays.map { CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude) })
        let named = stays.enumerated().map { index, stay in
            Stay(start: stay.start, end: stay.end, latitude: stay.latitude, longitude: stay.longitude, area: found[index]?.0, places: found[index]?.1 ?? [])
        }
        return try JSONEncoder().encode(Reply(stays: named))
    }

    private static func lookUp(_ centers: [CLLocationCoordinate2D]) async -> [Int: (String?, [Place])] {
        await withTaskGroup(of: (Int, String?, [Place]).self) { group in
            for (index, center) in centers.enumerated() {
                group.addTask { (index, await area(center), await places(near: center)) }
            }
            return await group.reduce(into: [Int: (String?, [Place])]()) { $0[$1.0] = ($1.1, $1.2) }
        }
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
        let found = await lookUp(split.open.map { CLLocationCoordinate2D(latitude: $0.center.latitude, longitude: $0.center.longitude) })
        let open = split.open.enumerated().map { index, stay in
            Stay(start: millis(stay.range.start), end: millis(stay.range.end), latitude: stay.center.latitude, longitude: stay.center.longitude,
                 area: found[index]?.0, places: found[index]?.1 ?? [])
        }
        let recorded = split.recorded.map { item in
            let spend = spends[item.expenseIndex]
            return Recorded(start: millis(item.stay.range.start), end: millis(item.stay.range.end), merchant: spend.merchant,
                            amount: "\(spend.total.decimal)", currency: spend.total.currency)
        }
        return try JSONEncoder().encode(Reply(stays: open, recorded: recorded))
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
        case .surfing, .skiing, .kayaking, .rockClimbing, .golf: "activities"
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
