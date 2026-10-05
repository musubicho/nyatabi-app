import Foundation
import LedgerDomain
import Testing

private func place(_ name: String, _ latitude: Double, _ longitude: Double) -> Place {
    Place(id: EntityID(rawValue: 1), ledgerId: EntityID(rawValue: 2), name: name, latitude: latitude, longitude: longitude,
          provider: "apple", createdAt: Date(timeIntervalSince1970: 0), updatedAt: Date(timeIntervalSince1970: 0))
}

private func query(_ url: URL) -> [String: String] {
    let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
    return Dictionary(uniqueKeysWithValues: items.map { ($0.name, $0.value ?? "") })
}

@Test func googleDirectionsToOnePlaceStartFromCurrentLocationAndLeaveTheModeToTheApp() {
    let url = MapsDirections(destination: place("Ichiran", 35.6909, 139.7003)).googleMapsURL
    #expect(url.scheme == "comgooglemaps")
    #expect(query(url) == ["daddr": "35.6909,139.7003"])
}

@Test func googleDirectionsForALegCarryTheOriginAndMode() {
    let directions = MapsDirections(origin: place("Senso-ji", 35.7148, 139.7967), destination: place("Skytree", 35.7101, 139.8107), mode: .transit)
    #expect(query(directions.googleMapsURL) == ["saddr": "35.7148,139.7967", "daddr": "35.7101,139.8107", "directionsmode": "transit"])
    #expect(query(MapsDirections(destination: place("A", 1, 2), mode: .walk).googleMapsURL)["directionsmode"] == "walking")
    #expect(query(MapsDirections(destination: place("A", 1, 2), mode: .car).googleMapsURL)["directionsmode"] == "driving")
}

@Test func amapDirectionsToOnePlaceNameTheDestination() {
    let url = MapsDirections(destination: place("一兰 新宿", 35.6909, 139.7003)).amapURL
    #expect(url.scheme == "iosamap")
    #expect(url.host() == "path")
    #expect(query(url) == ["sourceApplication": "Musubicho", "dlat": "35.6909", "dlon": "139.7003", "dname": "一兰 新宿", "dev": "0"])
    #expect(url.absoluteString.contains("%E4%B8%80"))
}

@Test func amapDirectionsForALegCarryTheOriginAndMode() {
    let directions = MapsDirections(origin: place("浅草寺", 35.7148, 139.7967), destination: place("晴空塔", 35.7101, 139.8107), mode: .walk)
    let items = query(directions.amapURL)
    #expect(items["slat"] == "35.7148")
    #expect(items["slon"] == "139.7967")
    #expect(items["sname"] == "浅草寺")
    #expect(items["t"] == "2")
    #expect(query(MapsDirections(destination: place("A", 1, 2), mode: .transit).amapURL)["t"] == "1")
    #expect(query(MapsDirections(destination: place("A", 1, 2), mode: .car).amapURL)["t"] == "0")
}
