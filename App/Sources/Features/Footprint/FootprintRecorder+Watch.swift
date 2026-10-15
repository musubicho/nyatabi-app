import Foundation
import LedgerDomain

extension FootprintRecorder {
    func recordWatch(_ batch: WatchLocationBatch, recording: WatchRecording) throws {
        let points = batch.points.filter { recording.contains($0, now: Date()) }.map {
            TrackPoint(at: $0.at, latitude: $0.latitude, longitude: $0.longitude, accuracy: $0.accuracy, source: .watch)
        }
        try persistWatchImport { store in
            try store.appendWatchRecording(points, batchID: batch.id.uuidString, recordingID: recording.id.uuidString,
                                           ledgerID: recording.journeyID.flatMap(EntityID.init), startedAt: recording.startedAt)
        }
    }

    func recordWatchCheckIn(_ checkIn: WatchLocationCheckIn) throws {
        try persistWatchImport { store in
            let point = checkIn.point
            return try store.appendWatchCheckIn(id: checkIn.id.uuidString, ledgerID: checkIn.journeyID.flatMap(EntityID.init), name: checkIn.name,
                                               point: TrackPoint(at: point.at, latitude: point.latitude, longitude: point.longitude, accuracy: point.accuracy, source: .watch))
        }
    }
}
