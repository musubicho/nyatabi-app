import Foundation

enum WatchJourneyCache {
    static let group = "group.dev.innei.musubicho"
    static let widgetKind = "dev.innei.musubicho.watch.journey"

    static var directory: URL {
        (FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group) ?? URL.applicationSupportDirectory)
            .appending(path: "WatchJourney", directoryHint: .isDirectory)
    }

    static func read(at directory: URL = directory) -> WatchJourneySnapshot {
        guard let data = try? Data(contentsOf: directory.appending(path: "snapshot.json")),
              let snapshot = try? JSONDecoder().decode(WatchJourneySnapshot.self, from: data) else { return .empty }
        return snapshot
    }

    @discardableResult
    static func write(_ snapshot: WatchJourneySnapshot, at directory: URL = directory) throws -> Bool {
        guard snapshot.updatedAt >= read(at: directory).updatedAt else { return false }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try JSONEncoder().encode(snapshot).write(to: directory.appending(path: "snapshot.json"),
                                                options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        return true
    }

    static func activity(at directory: URL = directory) -> WatchRecordingState? {
        guard let data = try? Data(contentsOf: directory.appending(path: "activity.json")) else { return nil }
        return try? JSONDecoder().decode(WatchRecordingState.self, from: data)
    }

    static func writeActivity(_ activity: WatchRecordingState?, at directory: URL = directory) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try JSONEncoder().encode(activity).write(to: directory.appending(path: "activity.json"),
                                                options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
}
