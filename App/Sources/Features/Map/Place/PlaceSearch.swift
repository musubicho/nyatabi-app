import AppDiagnostics
import Foundation
import GRDB
import LedgerDomain
import LedgerPersistence
import MapKit
import os

enum PlaceSearch {
    private static let logger = Logger(subsystem: "dev.innei.musubicho", category: "PlaceSearch")

    static func search(hint given: PlaceHint, ledgerId: EntityID, occurredAt: Date, runId: EntityID? = nil, receiptId: EntityID? = nil, expenseId: EntityID? = nil) async -> [Candidate] {
        let trip = tripContext(ledgerId: ledgerId, occurredAt: occurredAt)
        var hint = given
        if hint.area?.isEmpty != false { hint.area = trip.area }
        let tripArea = given.area?.isEmpty != false && trip.area != nil
        var query = given.address.flatMap { $0.isEmpty ? nil : $0 } ?? [given.name, given.branch, given.area].compactMap { $0 }.joined(separator: " ")
        guard !query.trimmingCharacters(in: .whitespaces).isEmpty else { return [] }

        let capture = captureLocation(runId: runId, receiptId: receiptId, expenseId: expenseId, occurredAt: occurredAt)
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
            if tripArea {
                region = MKCoordinateRegion(center: item.location.coordinate, latitudinalMeters: 30_000, longitudinalMeters: 30_000)
            } else {
                anchor = item
                region = Self.region(around: item)
            }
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

        let trace = NetworkDiagnostics.Request("maps.search")
        await NetworkDiagnostics.shared.record(trace, phase: "started")
        do {
            let response = try await MKLocalSearch(request: request).start()
            await NetworkDiagnostics.shared.record(trace, phase: "completed")
            // A trip abroad never matches a same-named shop in another time zone (usually the phone's home city).
            let local = response.mapItems.filter { item in
                guard let zone = trip.timeZone, let itemZone = item.timeZone else { return true }
                return itemZone.secondsFromGMT(for: occurredAt) == zone.secondsFromGMT(for: occurredAt)
            }
            let candidates = local.compactMap(makeCandidate)
            let center = region.map { (latitude: $0.center.latitude, longitude: $0.center.longitude) }
            let ranked = PlaceMatching.rank(candidates: candidates, hint: hint, center: center)
            logger.debug("search query=\(query, privacy: .private) mapItems=\(response.mapItems.count) ranked=\(ranked.count)")
            if !ranked.isEmpty { return ranked }
        } catch let error as MKError where error.code == .placemarkNotFound {
            await NetworkDiagnostics.shared.record(trace, phase: "failed", error: error)
            logger.info("search no results query=\(query, privacy: .private) error=\(error.code.rawValue, privacy: .public)")
        } catch {
            await NetworkDiagnostics.shared.record(trace, phase: "failed", error: error)
            logger.error("search failed query=\(query, privacy: .private) error=\((error as NSError).domain, privacy: .public) \((error as NSError).code, privacy: .public)")
            return []
        }
        if let anchor { return [addressCandidate(anchor, hint: hint)] }
        return captured == nil ? await openStreetMap(hint) : []
    }

    // The place the agent attached by ref, as a candidate: an Apple place as it is; a Google place (only its id and the search centre are kept)
    // is matched by name around where that search ran.
    static func attached(_ place: ResolvedPlace?, name: String) async -> Candidate? {
        guard let place else { return nil }
        if let candidate = place.candidate { return candidate }
        guard place.googleId != nil, let near = place.near else { return nil }
        return await search(named: name, near: CLLocationCoordinate2D(latitude: near.latitude, longitude: near.longitude), within: 2_000).first
    }

    static func search(named name: String, near coordinate: CLLocationCoordinate2D, within meters: CLLocationDistance = 200) async -> [Candidate] {
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = name
        request.resultTypes = [.pointOfInterest]
        request.region = MKCoordinateRegion(center: coordinate, latitudinalMeters: meters * 5, longitudinalMeters: meters * 5)
        request.regionPriority = .required
        let trace = NetworkDiagnostics.Request("maps.search")
        await NetworkDiagnostics.shared.record(trace, phase: "started")
        do {
            let response = try await MKLocalSearch(request: request).start()
            await NetworkDiagnostics.shared.record(trace, phase: "completed")
            let center = CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude)
            let close = response.mapItems.compactMap(makeCandidate).filter {
                CLLocation(latitude: $0.latitude, longitude: $0.longitude).distance(from: center) <= meters
            }
            return Array(PlaceMatching.rank(candidates: close, hint: PlaceHint(name: name), center: (coordinate.latitude, coordinate.longitude)).prefix(1))
        } catch {
            await NetworkDiagnostics.shared.record(trace, phase: "failed", error: error)
            return []
        }
    }

    struct Suggestions {
        var title: String
        var trip: [PlaceSuggestion]
        var recent: [Place]
    }

    @MainActor static func suggestions(ledgerId: EntityID?) -> Suggestions {
        let locked = LedgerAccess.shared.lockedIds
        let open = ledgerId.flatMap { locked.contains($0) ? nil : $0 }
        return (try? AppServices.store.writer.read { db -> Suggestions in
            let ledger = try open.flatMap { try Ledger.fetchOne(db, key: $0.description) }
            let zone = ledger?.timeZone.flatMap(TimeZone.init(identifier:)) ?? .current
            let trip = try ledger.map { try LedgerStore.fetchTripPlaceSuggestions(db, ledgerId: $0.id, timeZone: zone) } ?? []
            let recent = try LedgerStore.fetchRecentPlaces(db, excluding: locked.union([ledgerId].compactMap { $0 }), limit: 5)
            let title = ledger?.isTrip == false ? String(localized: "In this ledger") : String(localized: "In this trip")
            return Suggestions(title: title, trip: trip, recent: recent)
        }) ?? Suggestions(title: "", trip: [], recent: [])
    }

    static func destinationRegion(ledgerId: EntityID, date: Date) async -> MKCoordinateRegion? {
        if let region = biasRegion(ledgerId: ledgerId, occurredAt: date) { return region }
        guard let area = tripContext(ledgerId: ledgerId, occurredAt: date).area else { return nil }
        if let item = await geocode(area) {
            return MKCoordinateRegion(center: item.location.coordinate, latitudinalMeters: 20_000, longitudinalMeters: 20_000)
        }
        guard let place = await openStreetMap(PlaceHint(name: area, area: area)).first else { return nil }
        return MKCoordinateRegion(center: CLLocationCoordinate2D(latitude: place.latitude, longitude: place.longitude),
                                  latitudinalMeters: 20_000, longitudinalMeters: 20_000)
    }

    private static func tripContext(ledgerId: EntityID, occurredAt: Date) -> (area: String?, timeZone: TimeZone?) {
        (try? AppServices.store.writer.read { db -> (String?, TimeZone?) in
            guard let ledger = try Ledger.fetchOne(db, key: ledgerId.description), ledger.isTrip else { return (nil, nil) }
            let zone = ledger.timeZone.flatMap(TimeZone.init(identifier:))
            let day = LocalClock.string(occurredAt, in: zone ?? .current)
            let stays = try LedgerStore.fetchPlans(db, ledgerId: ledgerId)
                .filter { $0.kind == .lodging && $0.deletedAt == nil && $0.canceledAt == nil }
            let stay = stays.first { ($0.startDate ?? "") <= day && day <= ($0.endDate ?? $0.startDate ?? "") } ?? stays.first
            return (stay?.title, zone)
        }) ?? (nil, nil)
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
        let trace = NetworkDiagnostics.Request("maps.geocode")
        await NetworkDiagnostics.shared.record(trace, phase: "started")
        do {
            let result = try await request.mapItems.first
            await NetworkDiagnostics.shared.record(trace, phase: "completed")
            return result
        } catch {
            await NetworkDiagnostics.shared.record(trace, phase: "failed", error: error)
            return nil
        }
    }

    private static func addressCandidate(_ item: MKMapItem, hint: PlaceHint) -> Candidate {
        let coordinate = item.location.coordinate
        return Candidate(name: hint.name, address: item.address?.fullAddress ?? hint.address, phone: hint.phone,
                         latitude: coordinate.latitude, longitude: coordinate.longitude)
    }

    private static func captureLocation(runId: EntityID?, receiptId: EntityID?, expenseId: EntityID?, occurredAt: Date) -> CLLocation? {
        let store = AppServices.store
        let receipts = [receiptId].compactMap { $0 } + ((try? expenseId.map { try store.expenseReceipts(expenseId: $0).map(\.id) }) ?? [])
        let captured = receipts.lazy.flatMap { (try? store.receiptImages(id: $0, original: false)) ?? [] }
            .compactMap { ReceiptPhotoMetadata.location(in: $0, occurredAt: occurredAt) }.first
        if let captured { return captured }
        guard runId != nil || expenseId != nil else { return nil }
        let ids = try? AppServices.store.writer.read { db in
            try EntityID.fetchAll(db, sql: """
                SELECT DISTINCT i.id FROM messageImage i
                JOIN agentRun r ON r.userMessageId = i.messageId
                JOIN message m ON m.agentRunId = r.id
                WHERE r.id = ? OR m.expenseId = ?
                """, arguments: [runId?.description, expenseId?.description])
        }
        let photo = ids?.lazy.compactMap { try? AppServices.store.messageImageData(id: $0) }
            .compactMap { ReceiptPhotoMetadata.location(in: $0, occurredAt: occurredAt) }.first
        if let photo { return photo }
        // No photo says where: the phone's position when the message was sent, if what it records happened within two hours of that.
        guard let runId, let sent = try? store.runLocation(runId: runId), sent.applies(to: occurredAt) else { return nil }
        return CLLocation(coordinate: CLLocationCoordinate2D(latitude: sent.latitude, longitude: sent.longitude), altitude: 0,
                          horizontalAccuracy: sent.accuracyM, verticalAccuracy: -1, timestamp: sent.capturedAt)
    }

    static func biasRegion(ledgerId: EntityID, occurredAt: Date) -> MKCoordinateRegion? {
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
        let lats = places.map(\.latitude)
        let lons = places.map(\.longitude)
        guard let minLat = lats.min(), let maxLat = lats.max(), let minLon = lons.min(), let maxLon = lons.max() else { return nil }
        let center = CLLocationCoordinate2D(latitude: (minLat + maxLat) / 2, longitude: (minLon + maxLon) / 2)
        let minSpan = 0.05
        let span = MKCoordinateSpan(
            latitudeDelta: max(maxLat - minLat, minSpan) * 1.5,
            longitudeDelta: max(maxLon - minLon, minSpan) * 1.5
        )
        return MKCoordinateRegion(center: center, span: span)
    }

    nonisolated static func makeCandidate(_ item: MKMapItem) -> Candidate? {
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

    nonisolated private static func categoryLabel(_ category: MKPointOfInterestCategory) -> String? {
        switch category {
        case .restaurant, .foodMarket: "food"
        case .cafe, .bakery, .brewery, .winery: "food"
        case .hotel, .campground: "lodging"
        case .airport, .publicTransport, .parking, .gasStation, .carRental: "transit"
        case .store: "shopping"
        case .museum, .aquarium, .amusementPark, .zoo, .theater, .movieTheater: "tickets"
        case .surfing, .skiing, .kayaking, .rockClimbing, .golf: "activities"
        default: nil
        }
    }
}
