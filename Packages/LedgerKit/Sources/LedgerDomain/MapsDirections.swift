import Foundation

public struct MapsDirections: Hashable, Sendable {
    public var origin: Place?
    public var destination: Place
    public var mode: TravelMode?

    public init(origin: Place? = nil, destination: Place, mode: TravelMode? = nil) {
        self.origin = origin
        self.destination = destination
        self.mode = mode
    }

    public var googleMapsURL: URL {
        var items: [URLQueryItem] = []
        if let origin { items.append(URLQueryItem(name: "saddr", value: Self.coordinate(origin))) }
        items.append(URLQueryItem(name: "daddr", value: Self.coordinate(destination)))
        if let mode {
            let value = switch mode {
            case .walk: "walking"
            case .transit: "transit"
            case .car: "driving"
            }
            items.append(URLQueryItem(name: "directionsmode", value: value))
        }
        return Self.url("comgooglemaps://", items)
    }

    // ponytail: dev=0 passes coordinates as stored; mainland-China places from OSM or photo GPS (WGS-84) land a few hundred metres off until we pick dev per provider.
    public var amapURL: URL {
        var items = [URLQueryItem(name: "sourceApplication", value: "Nyatabi")]
        if let origin {
            items += [URLQueryItem(name: "slat", value: "\(origin.latitude)"), URLQueryItem(name: "slon", value: "\(origin.longitude)"),
                      URLQueryItem(name: "sname", value: origin.name)]
        }
        items += [URLQueryItem(name: "dlat", value: "\(destination.latitude)"), URLQueryItem(name: "dlon", value: "\(destination.longitude)"),
                  URLQueryItem(name: "dname", value: destination.name), URLQueryItem(name: "dev", value: "0")]
        if let mode {
            let value = switch mode {
            case .car: "0"
            case .transit: "1"
            case .walk: "2"
            }
            items.append(URLQueryItem(name: "t", value: value))
        }
        return Self.url("iosamap://path", items)
    }

    private static func coordinate(_ place: Place) -> String { "\(place.latitude),\(place.longitude)" }

    private static func url(_ base: String, _ items: [URLQueryItem]) -> URL {
        guard var components = URLComponents(string: base) else { preconditionFailure("invalid directions base \(base)") }
        components.queryItems = items
        guard let url = components.url else { preconditionFailure("invalid directions query for \(base)") }
        return url
    }
}
