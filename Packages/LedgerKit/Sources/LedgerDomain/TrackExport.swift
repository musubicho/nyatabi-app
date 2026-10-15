import Foundation

public enum TrackExportFormat: String, CaseIterable, Sendable {
    case gpx, csv, geojson, kml

    public var fileExtension: String { rawValue }
    public var carriesWaypoints: Bool { self != .csv }
}

public struct TrackWaypoint: Hashable, Sendable {
    public enum Kind: String, Sendable { case checkIn = "check-in", expense }

    public var kind: Kind
    public var name: String
    public var at: Date
    public var latitude: Double
    public var longitude: Double

    public init(kind: Kind, name: String, at: Date, latitude: Double, longitude: Double) {
        self.kind = kind
        self.name = name
        self.at = at
        self.latitude = latitude
        self.longitude = longitude
    }
}

public struct TrackExportInput: Sendable {
    public var name: String
    public var points: [TrackPoint]
    public var waypoints: [TrackWaypoint]
    public var timeZone: TimeZone
    public var reducedPrecision: Bool
    public var exportedAt: Date
    public var breaks: Set<Int>

    public init(name: String, points: [TrackPoint], waypoints: [TrackWaypoint] = [], timeZone: TimeZone, reducedPrecision: Bool = false,
                exportedAt: Date = Date(), breaks: Set<Int> = []) {
        self.name = name
        self.points = points
        self.waypoints = waypoints
        self.timeZone = timeZone
        self.reducedPrecision = reducedPrecision
        self.exportedAt = exportedAt
        self.breaks = breaks
    }
}

public enum TrackExport {
    public static func string(_ format: TrackExportFormat, _ input: TrackExportInput) -> String {
        var output = ""
        write(format, input) { output += $0 }
        return output
    }

    public static func write(_ format: TrackExportFormat, _ input: TrackExportInput, to url: URL) throws {
        FileManager.default.createFile(atPath: url.path, contents: nil)
        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }
        var buffer = ""
        var failure: Error?
        func flush() {
            guard failure == nil, !buffer.isEmpty else { return }
            do { try handle.write(contentsOf: Data(buffer.utf8)) } catch { failure = error }
            buffer = ""
        }
        write(format, input) { chunk in
            buffer += chunk
            if buffer.utf8.count > 64 * 1024 { flush() }
        }
        flush()
        if let failure { throw failure }
    }

    public static func write(_ format: TrackExportFormat, _ input: TrackExportInput, into sink: (String) -> Void) {
        withoutActuallyEscaping(sink) { sink in
            let writer = Writer(input: input, sink: sink)
            switch format {
            case .gpx: writer.gpx()
            case .csv: writer.csv()
            case .geojson: writer.geojson()
            case .kml: writer.kml()
            }
        }
    }
}

private struct Writer {
    let input: TrackExportInput
    let sink: (String) -> Void
    private let iso = ISO8601DateFormatter()
    private let local: DateFormatter

    init(input: TrackExportInput, sink: @escaping (String) -> Void) {
        self.input = input
        self.sink = sink
        local = DateFormatter()
        local.locale = Locale(identifier: "en_US_POSIX")
        local.timeZone = input.timeZone
        local.dateFormat = "yyyy-MM-dd HH:mm:ss"
    }

    private var days: [TrailDay] { TrailRecap.days(input.points, in: input.timeZone) }

    private func coordinate(_ value: Double) -> String {
        String(format: input.reducedPrecision ? "%.3f" : "%.6f", value)
    }

    private func segments(_ range: Range<Int>) -> [Range<Int>] {
        TrailRecap.segments(input.points, in: range).flatMap { segment in
            let cuts = input.breaks.filter { segment.lowerBound < $0 && $0 < segment.upperBound }.sorted()
            return zip([segment.lowerBound] + cuts, cuts + [segment.upperBound]).map { $0..<$1 }
        }
    }

    private func dayName(_ index: Int, _ day: TrailDay) -> String { "Day \(index + 1) · \(day.date)" }

    func gpx() {
        sink("""
        <?xml version="1.0" encoding="UTF-8"?>
        <gpx version="1.1" creator="Nyatabi" xmlns="http://www.topografix.com/GPX/1/1" xmlns:nyatabi="https://nyatabi.app/xmlschemas/gpx/1">
        <metadata><name>\(xml(input.name))</name><time>\(iso.string(from: input.exportedAt))</time></metadata>\n
        """)
        for waypoint in input.waypoints {
            sink("<wpt lat=\"\(coordinate(waypoint.latitude))\" lon=\"\(coordinate(waypoint.longitude))\"><time>\(iso.string(from: waypoint.at))</time>"
                 + "<name>\(xml(waypoint.name))</name><type>\(waypoint.kind.rawValue)</type></wpt>\n")
        }
        for (index, day) in days.enumerated() {
            sink("<trk><name>\(xml(dayName(index, day)))</name>\n")
            for segment in segments(day.points) {
                sink("<trkseg>\n")
                for point in input.points[segment] {
                    sink("<trkpt lat=\"\(coordinate(point.latitude))\" lon=\"\(coordinate(point.longitude))\"><time>\(iso.string(from: point.at))</time>"
                         + "<extensions><nyatabi:accuracy>\(Int(point.accuracy.rounded()))</nyatabi:accuracy><nyatabi:source>\(point.source.rawValue)</nyatabi:source></extensions></trkpt>\n")
                }
                sink("</trkseg>\n")
            }
            sink("</trk>\n")
        }
        sink("</gpx>\n")
    }

    func csv() {
        sink("\u{FEFF}time_utc,local_time,timezone,day,segment,lat,lon,accuracy_m,source\r\n")
        var segmentNumber = 0
        for (index, day) in days.enumerated() {
            for segment in segments(day.points) {
                segmentNumber += 1
                for point in input.points[segment] {
                    sink([iso.string(from: point.at), local.string(from: point.at), input.timeZone.identifier, "\(index + 1)", "\(segmentNumber)",
                          coordinate(point.latitude), coordinate(point.longitude), "\(Int(point.accuracy.rounded()))", point.source.rawValue].joined(separator: ",") + "\r\n")
                }
            }
        }
    }

    func geojson() {
        sink("{\"type\":\"FeatureCollection\",\"name\":\(json(input.name)),\"features\":[\n")
        var first = true
        func feature(_ body: String) {
            sink((first ? "" : ",\n") + body)
            first = false
        }
        for (index, day) in days.enumerated() {
            let segments = segments(day.points)
            let lines = segments.map { segment in
                "[" + input.points[segment].map { "[\(coordinate($0.longitude)),\(coordinate($0.latitude))]" }.joined(separator: ",") + "]"
            }
            let times = segments.map { segment in "[" + input.points[segment].map { "\"\(iso.string(from: $0.at))\"" }.joined(separator: ",") + "]" }
            feature("{\"type\":\"Feature\",\"properties\":{\"kind\":\"track\",\"name\":\(json(dayName(index, day))),\"day\":\(index + 1),\"date\":\"\(day.date)\",\"coordTimes\":[\(times.joined(separator: ","))]},"
                    + "\"geometry\":{\"type\":\"MultiLineString\",\"coordinates\":[\(lines.joined(separator: ","))]}}")
        }
        for waypoint in input.waypoints {
            feature("{\"type\":\"Feature\",\"properties\":{\"kind\":\"\(waypoint.kind.rawValue)\",\"name\":\(json(waypoint.name)),\"time\":\"\(iso.string(from: waypoint.at))\"},"
                    + "\"geometry\":{\"type\":\"Point\",\"coordinates\":[\(coordinate(waypoint.longitude)),\(coordinate(waypoint.latitude))]}}")
        }
        sink("\n]}\n")
    }

    func kml() {
        sink("""
        <?xml version="1.0" encoding="UTF-8"?>
        <kml xmlns="http://www.opengis.net/kml/2.2"><Document><name>\(xml(input.name))</name>
        <Style id="track"><LineStyle><color>ff00628a</color><width>4</width></LineStyle></Style>\n
        """)
        for (index, day) in days.enumerated() {
            sink("<Placemark><name>\(xml(dayName(index, day)))</name><styleUrl>#track</styleUrl><MultiGeometry>\n")
            for segment in segments(day.points) {
                let coordinates = input.points[segment].map { "\(coordinate($0.longitude)),\(coordinate($0.latitude))" }.joined(separator: " ")
                sink("<LineString><tessellate>1</tessellate><coordinates>\(coordinates)</coordinates></LineString>\n")
            }
            sink("</MultiGeometry></Placemark>\n")
        }
        for waypoint in input.waypoints {
            sink("<Placemark><name>\(xml(waypoint.name))</name><description>\(waypoint.kind.rawValue)</description><TimeStamp><when>\(iso.string(from: waypoint.at))</when></TimeStamp>"
                 + "<Point><coordinates>\(coordinate(waypoint.longitude)),\(coordinate(waypoint.latitude))</coordinates></Point></Placemark>\n")
        }
        sink("</Document></kml>\n")
    }

    private func xml(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }

    private func json(_ text: String) -> String {
        (try? JSONSerialization.data(withJSONObject: text, options: .fragmentsAllowed)).flatMap { String(data: $0, encoding: .utf8) } ?? "\"\""
    }
}
