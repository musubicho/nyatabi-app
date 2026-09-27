import CoreLocation
import Foundation
import ImageIO

/// The position where the receipt was photographed, not a confirmed merchant location.
enum ReceiptPhotoMetadata {
    static func usable(_ location: CLLocation, at date: Date) -> Bool {
        CLLocationCoordinate2DIsValid(location.coordinate)
            && location.horizontalAccuracy.isFinite && (0...1_000).contains(location.horizontalAccuracy)
            && abs(location.timestamp.timeIntervalSince(date)) <= 30
    }

    static func captureDate(_ metadata: [String: Any]) -> Date? {
        guard let exif = metadata[kCGImagePropertyExifDictionary as String] as? [String: Any],
              let value = exif[kCGImagePropertyExifDateTimeOriginal as String] as? String else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy:MM:dd HH:mm:ss"
        return formatter.date(from: value)
    }

    static func adding(_ location: CLLocation?, to jpeg: Data, capturedAt: Date) -> Data {
        guard let location, usable(location, at: capturedAt),
              let source = CGImageSourceCreateWithData(jpeg as CFData, nil),
              let type = CGImageSourceGetType(source) else { return jpeg }
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, type, 1, nil) else { return jpeg }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy:MM:dd"
        let day = formatter.string(from: capturedAt)
        formatter.dateFormat = "HH:mm:ss"
        let gps: [String: Any] = [
            kCGImagePropertyGPSLatitude as String: abs(location.coordinate.latitude),
            kCGImagePropertyGPSLatitudeRef as String: location.coordinate.latitude < 0 ? "S" : "N",
            kCGImagePropertyGPSLongitude as String: abs(location.coordinate.longitude),
            kCGImagePropertyGPSLongitudeRef as String: location.coordinate.longitude < 0 ? "W" : "E",
            kCGImagePropertyGPSHPositioningError as String: location.horizontalAccuracy,
            kCGImagePropertyGPSDateStamp as String: day,
            kCGImagePropertyGPSTimeStamp as String: formatter.string(from: capturedAt),
        ]
        CGImageDestinationAddImageFromSource(destination, source, 0, [kCGImagePropertyGPSDictionary: gps] as CFDictionary)
        return CGImageDestinationFinalize(destination) ? output as Data : jpeg
    }

    static func location(in jpeg: Data, occurredAt: Date) -> CLLocation? {
        guard let source = CGImageSourceCreateWithData(jpeg as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any],
              let gps = properties[kCGImagePropertyGPSDictionary as String] as? [String: Any],
              let lat = gps[kCGImagePropertyGPSLatitude as String] as? Double,
              let lon = gps[kCGImagePropertyGPSLongitude as String] as? Double,
              let latRef = gps[kCGImagePropertyGPSLatitudeRef as String] as? String, ["N", "S"].contains(latRef),
              let lonRef = gps[kCGImagePropertyGPSLongitudeRef as String] as? String, ["E", "W"].contains(lonRef),
              let accuracy = gps[kCGImagePropertyGPSHPositioningError as String] as? Double,
              let day = gps[kCGImagePropertyGPSDateStamp as String] as? String,
              let time = gps[kCGImagePropertyGPSTimeStamp as String] as? String else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy:MM:dd HH:mm:ss"
        guard let capturedAt = formatter.date(from: "\(day) \(time)"),
              abs(capturedAt.timeIntervalSince(occurredAt)) <= 24 * 60 * 60 else { return nil }
        let location = CLLocation(coordinate: CLLocationCoordinate2D(latitude: latRef == "S" ? -lat : lat,
                                                                    longitude: lonRef == "W" ? -lon : lon),
                                  altitude: 0, horizontalAccuracy: accuracy, verticalAccuracy: -1, timestamp: capturedAt)
        return usable(location, at: capturedAt) ? location : nil
    }
}
