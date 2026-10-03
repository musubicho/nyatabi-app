import Foundation
import GRDB
import LedgerDomain
import LedgerPersistence
import MapKit
import os

enum PlaceSearch {
    private static let logger = Logger(subsystem: "dev.innei.musubicho", category: "PlaceSearch")

    static func search(hint: PlaceHint, ledgerId: EntityID, occurredAt: Date, receiptRunId: EntityID? = nil, expenseId: EntityID? = nil) async -> [Candidate] {
        var query = hint.address?.isEmpty == false ? hint.address! : [hint.name, hint.branch, hint.area].compactMap { $0 }.joined(separator: " ")
        guard !query.trimmingCharacters(in: .whitespaces).isEmpty else { return [] }

        let capture = captureLocation(runId: receiptRunId, expenseId: expenseId, occurredAt: occurredAt)
        let captured = capture.map {
            MKCoordinateRegion(center: $0.coordinate, latitudinalMeters: max(2_000, $0.horizontalAccuracy * 4),
                               longitudinalMeters: max(2_000, $0.horizontalAccuracy * 4))
        }
        // An explicit address beats the ledger's other places, and without any hint MapKit falls back to the phone's own location, matching a same-named place at home.
        var anchor = captured == nil ? await geocode(hint.address) : nil
        // China-region MapKit (AutoNavi) cannot resolve most places abroad; searching the raw address then lands on a same-numbered street at home.
        if captured == nil, anchor == nil, hint.address?.isEmpty == false { return await openStreetMap(hint) }
        var region = captured ?? anchor.map(Self.region(around:)) ?? biasRegion(ledgerId: ledgerId, occurredAt: occurredAt)
        if region == nil, let item = await geocode(hint.area) {
            anchor = item
            region = Self.region(around: item)
        }
        if anchor != nil { query = [hint.name, hint.branch].compactMap { $0 }.joined(separator: " ") }

        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = query
        request.resultTypes = [.pointOfInterest, .address]
        if let region {
            request.region = region
            request.regionPriority = anchor == nil ? .default : .required
        }
        logger.debug("search query=\(query, privacy: .private) region=\(region.map { "\($0.center.latitude),\($0.center.longitude) span=\($0.span.latitudeDelta)x\($0.span.longitudeDelta)" } ?? "none", privacy: .private)")

        do {
            let response = try await MKLocalSearch(request: request).start()
            let candidates = response.mapItems.compactMap(makeCandidate)
            let center = region.map { (latitude: $0.center.latitude, longitude: $0.center.longitude) }
            let ranked = PlaceMatching.rank(candidates: candidates, hint: hint, center: center)
            logger.debug("search query=\(query, privacy: .public) mapItems=\(response.mapItems.count) ranked=\(ranked.count)")
            if !ranked.isEmpty { return ranked }
        } catch let error as MKError where error.code == .placemarkNotFound {
            logger.info("search no results query=\(query, privacy: .public) error=\(error as NSError, privacy: .public)")
        } catch {
            logger.error("search failed query=\(query, privacy: .public) error=\(error as NSError, privacy: .public)")
            return []
        }
        if let anchor { return [addressCandidate(anchor, hint: hint)] }
        return captured == nil ? await openStreetMap(hint) : []
    }

    private static func openStreetMap(_ hint: PlaceHint) async -> [Candidate] {
        guard hint.address?.isEmpty == false || hint.area?.isEmpty == false else { return [] }
        do {
            let result = try await AppServices.relay.geocode(name: hint.name, address: hint.address, area: hint.area)
            logger.debug("osm exact=\(result.exact) places=\(result.places.count)")
            if result.exact {
                return result.places.map {
                    Candidate(name: $0.name, address: $0.address, latitude: $0.latitude, longitude: $0.longitude, providerId: $0.id, provider: "osm")
                }
            }
            return result.places.prefix(1).map {
                Candidate(name: hint.name, address: hint.address ?? $0.address, phone: hint.phone,
                          latitude: $0.latitude, longitude: $0.longitude, provider: "osm")
            }
        } catch {
            logger.error("osm geocode failed error=\(error as NSError, privacy: .public)")
            return []
        }
    }

    private static func region(around item: MKMapItem) -> MKCoordinateRegion {
        MKCoordinateRegion(center: item.location.coordinate, latitudinalMeters: 3_000, longitudinalMeters: 3_000)
    }

    private static func geocode(_ text: String?) async -> MKMapItem? {
        guard let text, !text.trimmingCharacters(in: .whitespaces).isEmpty, let request = MKGeocodingRequest(addressString: text) else { return nil }
        return try? await request.mapItems.first
    }

    private static func addressCandidate(_ item: MKMapItem, hint: PlaceHint) -> Candidate {
        let coordinate = item.location.coordinate
        return Candidate(name: hint.name, address: item.address?.fullAddress ?? hint.address, phone: hint.phone,
                         latitude: coordinate.latitude, longitude: coordinate.longitude)
    }

    private static func captureLocation(runId: EntityID?, expenseId: EntityID?, occurredAt: Date) -> CLLocation? {
        guard runId != nil || expenseId != nil else { return nil }
        let ids = try? AppServices.store.writer.read { db in
            try EntityID.fetchAll(db, sql: """
                SELECT DISTINCT i.id FROM messageImage i
                JOIN agentRun r ON r.userMessageId = i.messageId
                JOIN message m ON m.agentRunId = r.id
                WHERE r.id = ? OR m.expenseId = ?
                """, arguments: [runId?.description, expenseId?.description])
        }
        return ids?.lazy.compactMap { try? AppServices.store.messageImageData(id: $0) }
            .compactMap { ReceiptPhotoMetadata.location(in: $0, occurredAt: occurredAt) }.first
    }

    private static func biasRegion(ledgerId: EntityID, occurredAt: Date) -> MKCoordinateRegion? {
        try? AppServices.store.writer.read { db -> MKCoordinateRegion? in
            let dayStart = Calendar.current.startOfDay(for: occurredAt)
            let dayEnd = Calendar.current.date(byAdding: .day, value: 1, to: dayStart) ?? occurredAt
            let sameDay = try Place.fetchAll(db, sql: """
                    SELECT DISTINCT p.* FROM place p
                    JOIN expense e ON e.placeId = p.id AND e.deletedAt IS NULL
                    WHERE p.ledgerId = ? AND e.occurredAt >= ? AND e.occurredAt < ?
                    """, arguments: [ledgerId.description, dayStart, dayEnd])
            if let region = region(for: sameDay) { return region }

            let lodging = try LedgerStore.fetchLodgingPlaces(db, ledgerId: ledgerId).map(\.place)
            if let region = region(for: lodging) { return region }

            return try region(for: LedgerStore.fetchPlaces(db, ledgerId: ledgerId))
        }
    }

    private static func region(for places: [Place]) -> MKCoordinateRegion? {
        guard !places.isEmpty else { return nil }
        let lats = places.map(\.latitude)
        let lons = places.map(\.longitude)
        let center = CLLocationCoordinate2D(
            latitude: (lats.min()! + lats.max()!) / 2,
            longitude: (lons.min()! + lons.max()!) / 2
        )
        let minSpan = 0.05
        let span = MKCoordinateSpan(
            latitudeDelta: max(lats.max()! - lats.min()!, minSpan) * 1.5,
            longitudeDelta: max(lons.max()! - lons.min()!, minSpan) * 1.5
        )
        return MKCoordinateRegion(center: center, span: span)
    }

    private static func makeCandidate(_ item: MKMapItem) -> Candidate? {
        guard let name = item.name, !name.isEmpty else { return nil }
        let coordinate = item.location.coordinate
        return Candidate(
            name: name,
            address: item.address?.fullAddress,
            phone: item.phoneNumber,
            latitude: coordinate.latitude,
            longitude: coordinate.longitude,
            providerId: item.identifier?.rawValue,
            category: item.pointOfInterestCategory.flatMap(categoryLabel)
        )
    }

    private static func categoryLabel(_ category: MKPointOfInterestCategory) -> String? {
        switch category {
        case .restaurant, .foodMarket: "food"
        case .cafe, .bakery, .brewery, .winery: "food"
        case .hotel, .campground: "lodging"
        case .airport, .publicTransport, .parking, .gasStation, .carRental: "transit"
        case .store: "shopping"
        case .museum, .aquarium, .amusementPark, .zoo, .theater, .movieTheater: "tickets"
        default: nil
        }
    }
}
