import Foundation
import XCTest
@testable import Nyatabi

final class WatchFootprintsTests: XCTestCase {
    func testOnlyPassiveBackgroundFineTracksRequestWatch() {
        XCTAssertTrue(WatchLocationPolicy.requestsWatch(enabled: true, background: true, fine: true, always: true, live: false))
        XCTAssertFalse(WatchLocationPolicy.requestsWatch(enabled: false, background: true, fine: true, always: true, live: false))
        XCTAssertFalse(WatchLocationPolicy.requestsWatch(enabled: true, background: false, fine: true, always: true, live: false))
        XCTAssertFalse(WatchLocationPolicy.requestsWatch(enabled: true, background: true, fine: true, always: true, live: true))
        XCTAssertFalse(WatchLocationPolicy.requestsWatch(enabled: true, background: true, fine: true, always: false, live: false))
        XCTAssertFalse(WatchLocationPolicy.requestsWatch(enabled: true, background: true, fine: false, always: true, live: false))
    }

    func testPhoneKeepsRecordingUntilARecentWatchFixAndResumesAfterStaleness() {
        let now = Date(timeIntervalSince1970: 1_000)
        XCTAssertFalse(WatchLocationPolicy.canHandOff(requested: true, latestFix: nil, now: now))
        XCTAssertTrue(WatchLocationPolicy.canHandOff(requested: true, latestFix: now.addingTimeInterval(-30), now: now))
        XCTAssertFalse(WatchLocationPolicy.canHandOff(requested: false, latestFix: now, now: now))
        XCTAssertFalse(WatchLocationPolicy.canHandOff(requested: true, latestFix: now.addingTimeInterval(-181), now: now))
        XCTAssertFalse(WatchLocationPolicy.canHandOff(requested: true, latestFix: now.addingTimeInterval(30), now: now))
    }

    func testDelayedBatchesAreClippedToThePassiveCaptureWindow() {
        let start = Date(timeIntervalSince1970: 1_000)
        var capture = WatchLocationCapture(id: UUID(), startsAt: start, expiresAt: start.addingTimeInterval(900))
        func point(_ offset: Double) -> WatchLocationPoint {
            WatchLocationPoint(at: start.addingTimeInterval(offset), latitude: 35, longitude: 135, accuracy: 8)
        }
        let now = start.addingTimeInterval(1_000)
        XCTAssertFalse(capture.contains(point(-1), now: now))
        XCTAssertTrue(capture.contains(point(30), now: now))
        XCTAssertFalse(capture.contains(point(900), now: now))
        capture.endsAt = start.addingTimeInterval(60)
        XCTAssertTrue(capture.contains(point(59), now: now))
        XCTAssertFalse(capture.contains(point(60), now: now))
        var invalid = point(30)
        invalid.latitude = 91
        XCTAssertFalse(capture.contains(invalid, now: now))
        invalid = point(30)
        invalid.accuracy = -1
        XCTAssertFalse(capture.contains(invalid, now: now))
        XCTAssertFalse(capture.contains(point(30), now: start))
    }

    func testBackfillCannotReplaceANewerPhoneFixOrFeedLiveSharing() {
        let now = Date(timeIntervalSince1970: 1_000)
        let phone = now.addingTimeInterval(-30)
        XCTAssertTrue(WatchLocationPolicy.canReport(currentCapture: true, background: true, live: false, watchFix: now, phoneFix: phone, now: now))
        XCTAssertFalse(WatchLocationPolicy.canReport(currentCapture: true, background: true, live: false, watchFix: phone.addingTimeInterval(-1), phoneFix: phone, now: now))
        XCTAssertFalse(WatchLocationPolicy.canReport(currentCapture: false, background: true, live: false, watchFix: now, phoneFix: phone, now: now))
        XCTAssertFalse(WatchLocationPolicy.canReport(currentCapture: true, background: false, live: false, watchFix: now, phoneFix: phone, now: now))
        XCTAssertFalse(WatchLocationPolicy.canReport(currentCapture: true, background: true, live: true, watchFix: now, phoneFix: phone, now: now))
    }

    @MainActor func testUnqueuedPointsSurviveRecorderRecreationAndWaitForAcknowledgement() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let capture = UUID()
        let point = WatchLocationPoint(at: Date(), latitude: 35, longitude: 135, accuracy: 8)
        var first: WatchLocationOutbox? = WatchLocationOutbox(directory: directory)
        try first?.recover()
        _ = try first?.append(point, captureID: capture)
        first = nil
        let recovered = WatchLocationOutbox(directory: directory)
        try recovered.recover()
        let queued = try XCTUnwrap(recovered.batches().first)
        let batch = try JSONDecoder().decode(WatchLocationBatch.self, from: queued.data)
        XCTAssertEqual(batch.captureID, capture)
        XCTAssertEqual(batch.points, [point])
        let again = WatchLocationOutbox(directory: directory)
        try again.recover()
        XCTAssertEqual(try again.batches().map(\.id), [batch.id])
        try again.acknowledge(batch.id)
        try again.acknowledge(batch.id)
        XCTAssertTrue(try again.batches().isEmpty)
    }
}
