import AppDiagnostics
import Foundation
import LedgerDomain
import LedgerPersistence
import MapKit

enum AppleMapsLink {
    struct Place: Equatable {
        var name: String?
        var address: String?
        var latitude: Double?
        var longitude: Double?
        var identifier: String?
    }

    enum Parsed: Equatable { case shortLink, place(Place) }

    enum Failure: LocalizedError {
        case unsupported, unavailable

        var errorDescription: String? {
            switch self {
            case .unsupported: String(localized: "This Maps link doesn't point to a single place.")
            case .unavailable: String(localized: "Couldn't load this place. Try again or choose it on the map.")
            }
        }
    }

    static func accepts(_ url: URL) -> Bool {
        ["http", "https"].contains(url.scheme?.lowercased() ?? "")
            && ["maps.apple.com", "maps.apple"].contains(url.host?.lowercased() ?? "")
            && url.user == nil && url.password == nil && (url.port == nil || url.port == 443)
            && url.absoluteString.count <= 8192
    }

    static func links(in text: String) -> [(url: URL, range: NSRange)] {
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return [] }
        return detector.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { match in
            guard let url = match.url, accepts(url) else { return nil }
            return (url, match.range)
        }
    }

    static func parse(_ url: URL) throws -> Parsed {
        guard accepts(url), var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { throw Failure.unsupported }
        components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%20")
        if components.host?.lowercased() == "maps.apple" {
            guard components.scheme == "https", components.path.hasPrefix("/p/"), components.path.count > 3 else { throw Failure.unsupported }
            return .shortLink
        }
        guard ["", "/", "/place"].contains(components.path) else { throw Failure.unsupported }
        let items = components.queryItems ?? []
        guard !items.contains(where: { ["saddr", "daddr", "source", "destination"].contains($0.name) }) else { throw Failure.unsupported }
        func value(_ key: String) throws -> String? {
            let values = items.filter { $0.name == key }.compactMap(\.value)
            guard values.count <= 1 else { throw Failure.unsupported }
            guard let value = values.first?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else { return nil }
            return value
        }
        let name = try value(components.path == "/place" ? "name" : "q")
        let address = try value("address")
        let identifier = try value("place-id")
        guard identifier != "my-location" else { throw Failure.unsupported }
        let coordinate = try value(components.path == "/place" ? "coordinate" : "ll")
        var place = Place(name: name, address: address, identifier: identifier)
        if let coordinate {
            // Legacy ll without a label is a map viewport, not a selected place.
            guard components.path == "/place" || name != nil || address != nil else { throw Failure.unsupported }
            let pair = coordinate.split(separator: ",", omittingEmptySubsequences: false)
            guard pair.count == 2, let latitude = Double(pair[0].trimmingCharacters(in: .whitespaces)),
                  let longitude = Double(pair[1].trimmingCharacters(in: .whitespaces)),
                  latitude.isFinite, longitude.isFinite, (-90...90).contains(latitude), (-180...180).contains(longitude) else { throw Failure.unsupported }
            place.latitude = latitude
            place.longitude = longitude
        }
        guard place.latitude != nil || address != nil || identifier != nil else { throw Failure.unsupported }
        guard (name?.count ?? 0) <= 256, (address?.count ?? 0) <= 2048, (identifier?.count ?? 0) <= 256 else { throw Failure.unsupported }
        return .place(place)
    }

    static func resolve(_ url: URL) async throws -> [Candidate] {
        let parsed = try parse(url)
        let place: Place
        switch parsed {
        case .shortLink:
            let configuration = URLSessionConfiguration.ephemeral
            configuration.timeoutIntervalForRequest = 12
            configuration.timeoutIntervalForResource = 12
            let session = URLSession(configuration: configuration, delegate: MapsRedirectStopper(), delegateQueue: nil)
            defer { session.invalidateAndCancel() }
            let (_, response) = try await NetworkDiagnostics.data(for: URLRequest(url: url), session: session, operation: "maps.resolveLink")
            guard let response = response as? HTTPURLResponse, [301, 302, 303, 307, 308].contains(response.statusCode),
                  let location = response.value(forHTTPHeaderField: "Location"), let expanded = URL(string: location, relativeTo: url)?.absoluteURL,
                  case .place(let result) = try parse(expanded) else { throw Failure.unavailable }
            place = result
        case .place(let result): place = result
        }
        try Task.checkCancellation()
        if let latitude = place.latitude, let longitude = place.longitude {
            var name = place.name
            var address = place.address
            if name == nil {
                let item = try? await NetworkDiagnostics.measure("maps.reverseGeocode", { try await MKReverseGeocodingRequest(location: CLLocation(latitude: latitude, longitude: longitude))?.mapItems.first })
                name = item?.name
                address = address ?? item?.address?.fullAddress
            }
            let candidate = Candidate(name: name ?? String(localized: "Pinned spot"), address: address, latitude: latitude, longitude: longitude,
                                      providerId: place.identifier)
            _ = try MessageAttachments(places: [candidate])
            return [candidate]
        }
        let items: [MKMapItem]
        if let raw = place.identifier, let identifier = MKMapItem.Identifier(rawValue: raw) {
            items = [try await MKMapItemRequest(mapItemIdentifier: identifier).mapItem]
        } else if let address = place.address, let request = MKGeocodingRequest(addressString: address) {
            items = try await NetworkDiagnostics.measure("maps.geocode") { try await request.mapItems }
        } else {
            throw Failure.unavailable
        }
        try Task.checkCancellation()
        let candidates = items.compactMap(PlaceSearch.makeCandidate).filter { (try? MessageAttachments(places: [$0])) != nil }
        guard !candidates.isEmpty else { throw Failure.unavailable }
        return candidates
    }
}

private final class MapsRedirectStopper: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        // Read the first Location header; following it can end on Maps' unsupported-browser page.
        completionHandler(nil)
    }
}
