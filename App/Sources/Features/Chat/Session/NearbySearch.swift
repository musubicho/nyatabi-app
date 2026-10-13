import AppDiagnostics
import CoreLocation
import Foundation
import LedgerSync
import MapKit

enum NearbySearch {
    struct Lookup: Sendable, Equatable {
        let query: String
        let latitude: Double
        let longitude: Double
        let radiusM: Double
    }

    static func run(_ arguments: Data, conversationId: String, runId: String, token: String?,
                    relay: (String, Data) async throws -> Data,
                    mapKit: (Lookup) async throws -> Data) async throws -> Data {
        guard let args = try JSONSerialization.jsonObject(with: arguments) as? [Any], let request = args.first as? [String: Any],
              let toolCallId = args.dropFirst().first as? String else { throw URLError(.cannotParseResponse) }
        if request["backend"] as? String == "mapkit" {
            guard let query = request["query"] as? String, let latitude = request["latitude"] as? Double, let longitude = request["longitude"] as? Double else {
                return status("failed")
            }
            return try await mapKit(Lookup(query: query, latitude: latitude, longitude: longitude, radiusM: request["radiusM"] as? Double ?? 1_000))
        }
        guard let token else { return status("unavailable") }
        let body = try JSONSerialization.data(withJSONObject: ["conversationId": conversationId, "runId": runId, "toolCallId": toolCallId, "request": request])
        do {
            return try await relay(token, body)
        } catch {
            try Task.checkCancellation()
            return status("failed")
        }
    }

    static func live(_ arguments: Data, conversationId: String, runId: String) async throws -> Data {
        try await run(arguments, conversationId: conversationId, runId: runId, token: AISource.sessionToken,
                      relay: { try await AppServices.relay.nearbySearch(sessionToken: $0, body: $1) }, mapKit: appleMaps)
    }

    private static func status(_ value: String) -> Data { Data(#"{"status":"\#(value)"}"#.utf8) }

    @MainActor private static func appleMaps(_ lookup: Lookup) async throws -> Data {
        let radius = lookup.radiusM
        let center = CLLocationCoordinate2D(latitude: lookup.latitude, longitude: lookup.longitude)
        let search = MKLocalSearch.Request()
        search.naturalLanguageQuery = lookup.query
        search.region = MKCoordinateRegion(center: center, latitudinalMeters: radius * 2, longitudinalMeters: radius * 2)
        search.regionPriority = .required
        search.resultTypes = .pointOfInterest
        let local = MKLocalSearch(request: search)
        let timeout = Task {
            do { try await Task.sleep(for: .seconds(3)) } catch { return }
            local.cancel()
        }
        defer { timeout.cancel() }
        let trace = NetworkDiagnostics.Request("maps.nearbySearch")
        await NetworkDiagnostics.shared.record(trace, phase: "started")
        do {
            let items = try await local.start().mapItems
            await NetworkDiagnostics.shared.record(trace, phase: "completed")
            let candidates: [[String: Any]] = items.prefix(10).compactMap { item in
                guard let name = item.name?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty else { return nil }
                let coordinate = item.location.coordinate
                var place: [String: Any] = ["placeId": item.identifier?.rawValue ?? "\(coordinate.latitude),\(coordinate.longitude)",
                                            "name": String(name.prefix(200)), "latitude": coordinate.latitude, "longitude": coordinate.longitude]
                if let address = item.address?.fullAddress.trimmingCharacters(in: .whitespacesAndNewlines), !address.isEmpty { place["address"] = String(address.prefix(500)) }
                return place
            }
            return try JSONSerialization.data(withJSONObject: ["status": "ok", "backend": "mapkit", "fetchedAt": (Date().timeIntervalSince1970 * 1000).rounded(),
                                                               "candidates": candidates])
        } catch {
            await NetworkDiagnostics.shared.record(trace, phase: "failed", error: error)
            try Task.checkCancellation()
            return status("failed")
        }
    }
}
