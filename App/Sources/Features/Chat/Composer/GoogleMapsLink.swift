import AppDiagnostics
import CoreLocation
import Foundation
import LedgerDomain
import LedgerPersistence

enum GoogleMapsLink {
    struct Place: Equatable {
        var name: String?
        var latitude: Double?
        var longitude: Double?
    }

    static func parse(_ url: URL) -> Place? {
        guard ShareInbox.mapProvider(url) == .google, !["maps.app.goo.gl", "goo.gl"].contains(url.host?.lowercased() ?? "") else { return nil }
        let parts = url.pathComponents
        guard !parts.contains("dir") else { return nil }
        var place = Place()
        if let index = parts.firstIndex(of: "place"), index + 1 < parts.count, !parts[index + 1].hasPrefix("@") {
            place.name = parts[index + 1].replacingOccurrences(of: "+", with: " ")
        }
        if place.name == nil {
            let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { ["q", "query"].contains($0.name) }?.value
            place.name = query?.replacingOccurrences(of: "+", with: " ").trimmingCharacters(in: .whitespaces)
        }
        let raw = url.absoluteString
        if let pin = raw.firstMatch(of: /!3d(-?\d+(?:\.\d+)?)!4d(-?\d+(?:\.\d+)?)/) ?? raw.firstMatch(of: /@(-?\d+(?:\.\d+)?),(-?\d+(?:\.\d+)?)/),
           let latitude = Double(pin.output.1), let longitude = Double(pin.output.2),
           (-90...90).contains(latitude), (-180...180).contains(longitude) {
            place.latitude = latitude
            place.longitude = longitude
        }
        guard place.name?.isEmpty == false || place.latitude != nil else { return nil }
        return place
    }

    @MainActor
    static func resolve(_ url: URL, ledgerId: EntityID) async throws -> Candidate {
        guard let place = try await expand(url) else { throw AppleMapsLink.Failure.unsupported }
        if let name = place.name {
            let found = await PlaceSearch.search(hint: PlaceHint(name: name), ledgerId: ledgerId, occurredAt: Date())
            if let latitude = place.latitude, let longitude = place.longitude {
                let pin = CLLocation(latitude: latitude, longitude: longitude)
                if let near = found.first(where: { pin.distance(from: CLLocation(latitude: $0.latitude, longitude: $0.longitude)) < 300 }) { return near }
                return Candidate(name: name, latitude: latitude, longitude: longitude)
            }
            if let first = found.first { return first }
        }
        throw AppleMapsLink.Failure.unavailable
    }

    private static func expand(_ url: URL) async throws -> Place? {
        var current = url
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 8
        configuration.timeoutIntervalForResource = 8
        let session = URLSession(configuration: configuration, delegate: RedirectStopper(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        for _ in 0..<4 {
            if let place = parse(current) { return place }
            let (_, response) = try await NetworkDiagnostics.data(for: URLRequest(url: current), session: session, operation: "maps.resolveGoogleLink")
            guard let http = response as? HTTPURLResponse, (300..<400).contains(http.statusCode),
                  let location = http.value(forHTTPHeaderField: "Location"), let next = URL(string: location, relativeTo: current)?.absoluteURL else { return nil }
            current = next
        }
        return parse(current)
    }
}

private final class RedirectStopper: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}
