import Foundation

final class GPXReader: NSObject, XMLParserDelegate {
    private var samples: [FootprintImport.Sample] = []
    private var current: GeoPoint?
    private var text = ""
    private var readingTime = false
    private var time: Date?
    private var segmentID = UUID().uuidString

    static func read(_ data: Data) -> [FootprintImport.Sample] {
        let reader = GPXReader()
        let parser = XMLParser(data: data)
        parser.delegate = reader
        parser.parse()
        return reader.samples
    }

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String] = [:]) {
        switch name {
        case "trkseg":
            segmentID = UUID().uuidString
        case "trkpt":
            current = FootprintImport.number(attributes["lat"]).flatMap { lat in
                FootprintImport.number(attributes["lon"]).flatMap { FootprintImport.valid(GeoPoint(latitude: lat, longitude: $0)) }
            }
            time = nil
        case "time" where current != nil:
            readingTime = true
            text = ""
        default:
            break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if readingTime { text += string }
    }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        switch name {
        case "time" where readingTime:
            readingTime = false
            time = FootprintImport.date(text.trimmingCharacters(in: .whitespacesAndNewlines))
        case "trkpt":
            if let current, let time { samples.append(FootprintImport.Sample(at: time, point: current, segmentID: segmentID)) }
            current = nil
        default:
            break
        }
    }
}

enum GeoJSONReader {
    static func read(_ root: [String: Any]) -> [FootprintImport.Sample] {
        let features = root["type"] as? String == "Feature" ? [root] : root["features"] as? [[String: Any]] ?? []
        return features.flatMap(feature)
    }

    private static func feature(_ feature: [String: Any]) -> [FootprintImport.Sample] {
        guard let geometry = feature["geometry"] as? [String: Any], let properties = feature["properties"] as? [String: Any] else { return [] }
        let lines: [[Any]], times: [[Any]]
        switch geometry["type"] as? String {
        case "LineString":
            lines = [geometry["coordinates"] as? [Any] ?? []]
            times = [properties["coordTimes"] as? [Any] ?? []]
        case "MultiLineString":
            lines = geometry["coordinates"] as? [[Any]] ?? []
            times = properties["coordTimes"] as? [[Any]] ?? []
        default:
            return []
        }
        return zip(lines, times).flatMap { line, stamps in
            zip(line, stamps).compactMap { position, stamp -> FootprintImport.Sample? in
                guard let pair = position as? [Any], pair.count >= 2, let lon = FootprintImport.number(pair[0]), let lat = FootprintImport.number(pair[1]),
                      let point = FootprintImport.valid(GeoPoint(latitude: lat, longitude: lon)), let at = FootprintImport.date(stamp) else { return nil }
                return FootprintImport.Sample(at: at, point: point)
            }
        }
    }
}
