import Foundation
import MapKit

struct SearchInput: Decodable {
    let query: String
    let latitude: Double
    let longitude: Double
    let radiusM: Double

    func validate() throws {
        guard !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, query.count <= 120,
              latitude.isFinite, (-90...90).contains(latitude),
              longitude.isFinite, (-180...180).contains(longitude),
              radiusM.isFinite, (100...5_000).contains(radiusM) else {
            throw NSError(domain: "MapKitEval", code: 1, userInfo: [NSLocalizedDescriptionKey: "Invalid search input"])
        }
    }
}

struct SearchPlace: Encodable {
    let id: String
    let name: String
    let address: String?
    let category: String?
    let latitude: Double
    let longitude: Double
    let straightLineDistanceM: Int
    let website: String?
}

struct SearchOutput: Encodable {
    #if os(iOS)
    let source = "Apple MapKit MKLocalSearch (native iOS simulator client)"
    #else
    let source = "Apple MapKit MKLocalSearch (native macOS client)"
    #endif
    let fetchedAt = ISO8601DateFormatter().string(from: Date())
    let distanceKind = "straight-line, not walking distance or duration"
    let unavailableFields = ["rating", "reviews", "openingHours", "openNow", "price", "dietarySafety"]
    let places: [SearchPlace]
}

@main
struct MapKitSearchEval {
    @MainActor
    static func main() async {
        do {
            if CommandLine.arguments.contains("--self-test") {
                try selfTest()
                print("input validation ok")
                return
            }
            let data = CommandLine.arguments.count > 1
                ? Data(CommandLine.arguments[1].utf8) : FileHandle.standardInput.readDataToEndOfFile()
            let input = try JSONDecoder().decode(SearchInput.self, from: data)
            try input.validate()
            let origin = CLLocation(latitude: input.latitude, longitude: input.longitude)
            let request = MKLocalSearch.Request()
            request.naturalLanguageQuery = input.query
            request.region = MKCoordinateRegion(center: origin.coordinate,
                                                latitudinalMeters: input.radiusM * 2,
                                                longitudinalMeters: input.radiusM * 2)
            request.regionPriority = .required
            request.resultTypes = .pointOfInterest
            let search = MKLocalSearch(request: request)
            let timeout = Task {
                do { try await Task.sleep(for: .seconds(20)) } catch { return }
                search.cancel()
            }
            defer { timeout.cancel() }
            let response = try await search.start()
            let places = response.mapItems.compactMap { item -> SearchPlace? in
                guard let name = item.name, !name.isEmpty else { return nil }
                let distance = item.location.distance(from: origin)
                guard distance.isFinite, distance <= input.radiusM else { return nil }
                let coordinate = item.location.coordinate
                return SearchPlace(id: item.identifier?.rawValue ?? "\(coordinate.latitude),\(coordinate.longitude):\(name)",
                                   name: name, address: item.address?.fullAddress,
                                   category: item.pointOfInterestCategory?.rawValue,
                                   latitude: coordinate.latitude, longitude: coordinate.longitude,
                                   straightLineDistanceM: Int(distance.rounded()),
                                   website: item.url.flatMap { ["https", "http"].contains($0.scheme) ? $0.absoluteString : nil })
            }.sorted { $0.straightLineDistanceM < $1.straightLineDistanceM }
            let output = SearchOutput(places: Array(places.prefix(10)))
            FileHandle.standardOutput.write(try JSONEncoder().encode(output))
        } catch {
            let output = ["error": String(describing: error as NSError), "source": "Apple MapKit"]
            if let data = try? JSONEncoder().encode(output) { FileHandle.standardOutput.write(data) }
            exit(1)
        }
    }

    static func selfTest() throws {
        try SearchInput(query: "cafe", latitude: 35, longitude: 135, radiusM: 1_000).validate()
        let invalid = [
            SearchInput(query: " ", latitude: 35, longitude: 135, radiusM: 1_000),
            SearchInput(query: "cafe", latitude: 91, longitude: 135, radiusM: 1_000),
            SearchInput(query: "cafe", latitude: 35, longitude: 181, radiusM: 1_000),
            SearchInput(query: "cafe", latitude: 35, longitude: 135, radiusM: 50_000)
        ]
        for input in invalid {
            do {
                try input.validate()
            } catch { continue }
            fatalError("Invalid input was accepted")
        }
    }
}
