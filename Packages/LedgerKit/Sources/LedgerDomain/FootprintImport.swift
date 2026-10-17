import Foundation

public enum FootprintImport {
    public enum Failure: Error, Equatable, CustomNSError {
        // Codes reach exported diagnostics. Append new reasons; never renumber.
        public enum Reason: Int, Sendable { case unreadable = 1, noPoints, notObject, unknownFormat }

        case unrecognized(Reason)

        public static var errorDomain: String { "LedgerDomain.FootprintImport.Failure" }

        public var errorCode: Int {
            switch self {
            case .unrecognized(let reason): 1000 + reason.rawValue
            }
        }
    }

    public struct Plan: Sendable {
        public var importedPoints: [TrackPoint]
        public var newKeys: Set<String>
        public var points: [TrackPoint]
        public var days: Int
        public var skippedPoints: Int
        public var addedPoints: Int
        public var updatedPoints: Int { points.count - addedPoints }

        public func batches(atLeast size: Int, timeZone: TimeZone) -> [[TrackPoint]] {
            var batches: [[TrackPoint]] = [], current: [TrackPoint] = []
            for point in points {
                if current.count >= size, let last = current.last, LocalClock.string(last.at, in: timeZone) != LocalClock.string(point.at, in: timeZone) {
                    batches.append(current)
                    current = []
                }
                current.append(point)
            }
            if !current.isEmpty { batches.append(current) }
            return batches
        }
    }

    static let defaultAccuracy: Double = -1

    public static func parse(_ data: Data, fileName: String, progress: @Sendable (Double) -> Void = { _ in }) throws -> [TrackPoint] {
        let samples: [Sample]
        if fileName.lowercased().hasSuffix(".gpx") || data.prefix(64).contains(UInt8(ascii: "<")) {
            samples = withoutActuallyEscaping(progress) { GPXReader.read(data, progress: $0) }
        } else if let json = try? JSONSerialization.jsonObject(with: data) {
            samples = try read(json)
        } else {
            throw Failure.unrecognized(.unreadable)
        }
        progress(1)
        var seen: Set<Fix> = []
        let points = samples.sorted { $0.at < $1.at }.filter { seen.insert(Fix(at: $0.at, point: $0.point)).inserted }.map {
            TrackPoint(at: $0.at, latitude: $0.point.latitude, longitude: $0.point.longitude, accuracy: $0.accuracy ?? defaultAccuracy, source: .imported, segmentID: $0.segmentID)
        }
        guard !points.isEmpty else { throw Failure.unrecognized(.noPoints) }
        return points
    }

    public static func plan(_ points: [TrackPoint], existingPoints: [TrackPoint], timeZone: TimeZone) -> Plan {
        let existing = Dictionary(existingPoints.map { (Fix(at: $0.at, point: $0.point), $0) }, uniquingKeysWith: { first, _ in first })
        var kept: [TrackPoint] = [], days: Set<String> = [], added = 0
        for point in points {
            let day = LocalClock.string(point.at, in: timeZone)
            let previous = existing[Fix(at: point.at, point: point.point)]
            guard previous == nil || (previous?.source == .imported && previous?.segmentID == nil && point.segmentID != nil) else { continue }
            if previous == nil { added += 1; days.insert(day) }
            kept.append(point)
        }
        let newKeys = Set(kept.filter { existing[Fix(at: $0.at, point: $0.point)] == nil }.map { FootprintFix($0).key })
        return Plan(importedPoints: points, newKeys: newKeys, points: kept, days: days.count, skippedPoints: points.count - kept.count, addedPoints: added)
    }

    struct Sample {
        var at: Date
        var point: GeoPoint
        var accuracy: Double? = nil
        var segmentID: String? = nil
    }

    private struct Fix: Hashable {
        var at: Date
        var point: GeoPoint
    }

    private static func read(_ json: Any) throws -> [Sample] {
        if let segments = json as? [[String: Any]] { return segments.flatMap(appleSegment) }
        guard let root = json as? [String: Any] else { throw Failure.unrecognized(.notObject) }
        if root["semanticSegments"] != nil || root["rawSignals"] != nil {
            let segments = (root["semanticSegments"] as? [[String: Any]] ?? []).flatMap(phoneSegment)
            let signals = (root["rawSignals"] as? [[String: Any]] ?? []).compactMap { signal -> Sample? in
                guard let position = signal["position"] as? [String: Any], let point = coordinate(position["LatLng"]),
                      let at = date(position["timestamp"]) else { return nil }
                return Sample(at: at, point: point, accuracy: number(position["accuracyMeters"]))
            }
            return signals + segments
        }
        if let locations = root["locations"] as? [[String: Any]] {
            return locations.compactMap { location in
                guard let point = e7(location, "latitudeE7", "longitudeE7"), let at = date(location["timestamp"]) ?? date(location["timestampMs"], milliseconds: true)
                else { return nil }
                return Sample(at: at, point: point, accuracy: number(location["accuracy"]))
            }
        }
        if let objects = root["timelineObjects"] as? [[String: Any]] { return objects.flatMap(semanticObject) }
        if root["type"] as? String == "FeatureCollection" || root["type"] as? String == "Feature" { return GeoJSONReader.read(root) }
        throw Failure.unrecognized(.unknownFormat)
    }

    private static func phoneSegment(_ segment: [String: Any]) -> [Sample] {
        let start = date(segment["startTime"]), end = date(segment["endTime"])
        var samples = (segment["timelinePath"] as? [[String: Any]] ?? []).compactMap { step -> Sample? in
            guard let point = coordinate(step["point"]), let at = date(step["time"]) else { return nil }
            return Sample(at: at, point: point)
        }
        if let visit = segment["visit"] as? [String: Any], let candidate = visit["topCandidate"] as? [String: Any],
           let location = candidate["placeLocation"] as? [String: Any], let point = coordinate(location["latLng"]) {
            samples += [start, end].compactMap { $0.map { Sample(at: $0, point: point) } }
        }
        if let activity = segment["activity"] as? [String: Any] {
            samples += ends(start, (activity["start"] as? [String: Any])?["latLng"], end, (activity["end"] as? [String: Any])?["latLng"])
        }
        return samples
    }

    private static func appleSegment(_ segment: [String: Any]) -> [Sample] {
        let start = date(segment["startTime"]), end = date(segment["endTime"])
        var samples = (segment["timelinePath"] as? [[String: Any]] ?? []).compactMap { step -> Sample? in
            guard let start, let point = coordinate(step["point"]), let minutes = number(step["durationMinutesOffsetFromStartTime"]) else { return nil }
            return Sample(at: start.addingTimeInterval(minutes * 60), point: point)
        }
        if let visit = segment["visit"] as? [String: Any], let candidate = visit["topCandidate"] as? [String: Any],
           let point = coordinate(candidate["placeLocation"]) {
            samples += [start, end].compactMap { $0.map { Sample(at: $0, point: point) } }
        }
        if let activity = segment["activity"] as? [String: Any] {
            samples += ends(start, activity["start"], end, activity["end"])
        }
        return samples
    }

    private static func semanticObject(_ object: [String: Any]) -> [Sample] {
        if let visit = object["placeVisit"] as? [String: Any], let location = visit["location"] as? [String: Any],
           let point = e7(location, "latitudeE7", "longitudeE7") {
            let (start, end) = span(visit["duration"])
            return [start, end].compactMap { $0.map { Sample(at: $0, point: point) } }
        }
        if let activity = object["activitySegment"] as? [String: Any] {
            let (start, end) = span(activity["duration"])
            let from = (activity["startLocation"] as? [String: Any]).flatMap { e7($0, "latitudeE7", "longitudeE7") }
            let to = (activity["endLocation"] as? [String: Any]).flatMap { e7($0, "latitudeE7", "longitudeE7") }
            return [(start, from), (end, to)].compactMap { at, point in at.flatMap { at in point.map { Sample(at: at, point: $0) } } }
        }
        return []
    }

    private static func ends(_ start: Date?, _ from: Any?, _ end: Date?, _ to: Any?) -> [Sample] {
        [(start, coordinate(from)), (end, coordinate(to))].compactMap { at, point in at.flatMap { at in point.map { Sample(at: at, point: $0) } } }
    }

    private static func span(_ value: Any?) -> (Date?, Date?) {
        guard let duration = value as? [String: Any] else { return (nil, nil) }
        return (date(duration["startTimestamp"]) ?? date(duration["startTimestampMs"], milliseconds: true),
                date(duration["endTimestamp"]) ?? date(duration["endTimestampMs"], milliseconds: true))
    }

    private static func e7(_ object: [String: Any], _ latitude: String, _ longitude: String) -> GeoPoint? {
        guard let lat = number(object[latitude]), let lon = number(object[longitude]) else { return nil }
        return valid(GeoPoint(latitude: lat / 10_000_000, longitude: lon / 10_000_000))
    }

    static func coordinate(_ value: Any?) -> GeoPoint? {
        guard var text = value as? String else { return nil }
        if text.hasPrefix("geo:") { text.removeFirst(4) }
        let parts = text.replacingOccurrences(of: "°", with: "").split(separator: ",").map { Double($0.trimmingCharacters(in: .whitespaces)) }
        guard parts.count == 2, let lat = parts[0], let lon = parts[1] else { return nil }
        return valid(GeoPoint(latitude: lat, longitude: lon))
    }

    static func valid(_ point: GeoPoint) -> GeoPoint? {
        abs(point.latitude) <= 90 && abs(point.longitude) <= 180 ? point : nil
    }

    static func number(_ value: Any?) -> Double? {
        if let number = value as? NSNumber { return number.doubleValue }
        return (value as? String).flatMap(Double.init)
    }

    static func date(_ value: Any?, milliseconds: Bool = false) -> Date? {
        if milliseconds { return number(value).map { Date(timeIntervalSince1970: $0 / 1_000) } }
        guard let text = value as? String else { return nil }
        return fractionalISO.date(from: text) ?? plainISO.date(from: text) ?? number(text).map(epoch)
    }

    private static func epoch(_ value: Double) -> Date {
        Date(timeIntervalSince1970: value > 100_000_000_000 ? value / 1_000 : value)
    }

    nonisolated(unsafe) private static let fractionalISO: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()
    nonisolated(unsafe) private static let plainISO = ISO8601DateFormatter()
}
