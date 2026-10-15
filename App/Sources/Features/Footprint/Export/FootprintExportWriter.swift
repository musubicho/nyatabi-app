import Foundation
import LedgerDomain

struct FootprintExportOptions: Sendable {
    var name: String
    var format: TrackExportFormat
    var split: FootprintExportGroups.Split
    var cities: Bool
    var reduced: Bool
    var zones: [PrivacyZone]
    var timeZone: TimeZone
}

enum FootprintExportWriter {
    static func write(_ points: [TrackPoint], archive: FootprintArchive, options: FootprintExportOptions) throws -> URL {
        let trips = archive.trips.map { FootprintExportGroups.Trip(interval: $0.interval, name: $0.name) }
        let groups = FootprintExportGroups.make(points, split: options.split, trips: trips, timeZone: options.timeZone, name: options.name,
                                                everyday: String(localized: "Everyday"))
        let waypoints = options.cities && options.format.carriesWaypoints
            ? archive.cities.map { TrackWaypoint(kind: .checkIn, name: $0.city, at: $0.firstAt, latitude: $0.center.latitude, longitude: $0.center.longitude) }
            : []
        let folder = try ExportFiles.folder("footprint-export")
        let files = options.split == .one ? folder : folder.appendingPathComponent(ExportFiles.safeName(options.name), isDirectory: true)
        try FileManager.default.createDirectory(at: files, withIntermediateDirectories: true)
        for group in groups {
            guard let first = group.points.first?.at, let last = group.points.last?.at else { continue }
            let masked = PrivacyZone.mask(group.points, waypoints: waypoints.filter { first <= $0.at && $0.at <= last }, zones: options.zones)
            let input = TrackExportInput(name: group.name, points: masked.points, waypoints: masked.waypoints, timeZone: options.timeZone,
                                         reducedPrecision: options.reduced, breaks: masked.breaks)
            let url = files.appendingPathComponent(ExportFiles.safeName(group.name)).appendingPathExtension(options.format.fileExtension)
            try TrackExport.write(options.format, input, to: url)
        }
        guard options.split != .one else {
            return files.appendingPathComponent(ExportFiles.safeName(options.name)).appendingPathExtension(options.format.fileExtension)
        }
        return try zip(files, into: folder)
    }

    private static func zip(_ directory: URL, into folder: URL) throws -> URL {
        let target = folder.appendingPathComponent(directory.lastPathComponent).appendingPathExtension("zip")
        var coordinatorError: NSError?
        var copyError: Error?
        NSFileCoordinator().coordinate(readingItemAt: directory, options: .forUploading, error: &coordinatorError) { zipped in
            do { try FileManager.default.copyItem(at: zipped, to: target) } catch { copyError = error }
        }
        if let error = coordinatorError ?? copyError { throw error }
        try FileManager.default.removeItem(at: directory)
        return target
    }
}
