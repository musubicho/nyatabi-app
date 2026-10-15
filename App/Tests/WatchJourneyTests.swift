import Foundation
import LedgerDomain
import LedgerPersistence
import XCTest
@testable import Nyatabi

final class WatchJourneyTests: XCTestCase {
    func testTodayUsesTheJourneyTimeZoneAndIncludesAnOngoingHotel() throws {
        let now = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-10-15T23:30:00Z"))
        let morning = plan(id: "morning", date: "2026-10-16", start: now.addingTimeInterval(3_600))
        let yesterday = plan(id: "yesterday", date: "2026-10-15", start: now.addingTimeInterval(-86_400))
        var hotel = yesterday
        hotel.id = "hotel"
        hotel.kind = .lodging
        hotel.end = now.addingTimeInterval(86_400)
        let journey = WatchJourney(id: "trip", name: "Kyoto", timeZone: "Asia/Tokyo", startsOn: "2026-10-15", endsOn: "2026-10-20",
                                   plans: [yesterday, morning, hotel])
        XCTAssertEqual(journey.today(at: now).map(\.id), ["morning", "hotel"])
        XCTAssertEqual(journey.next(at: now)?.id, "morning")
        XCTAssertTrue(journey.includes(now))
        var untimed = morning
        untimed.start = nil
        untimed.localTime = nil
        var unscheduled = journey
        unscheduled.plans = [untimed]
        XCTAssertEqual(unscheduled.next(at: now)?.id, morning.id)
    }

    func testCachedItinerarySurvivesRelaunchAndAnOlderDeliveryCannotReplaceIt() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let snapshot = WatchJourneySnapshot(updatedAt: Date(timeIntervalSince1970: 200), journeys: [journey()])
        XCTAssertTrue(try WatchJourneyCache.write(snapshot, at: directory))
        XCTAssertEqual(WatchJourneyCache.read(at: directory), snapshot)
        XCTAssertFalse(try WatchJourneyCache.write(.init(updatedAt: Date(timeIntervalSince1970: 100), journeys: []), at: directory))
        XCTAssertEqual(WatchJourneyCache.read(at: directory).journeys.count, 1)
        XCTAssertTrue(try WatchJourneyCache.write(.init(updatedAt: Date(timeIntervalSince1970: 300), journeys: []), at: directory))
        XCTAssertTrue(WatchJourneyCache.read(at: directory).journeys.isEmpty)
    }

    func testRecordingControlsArePersistedAtomicallyAcrossRecreation() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let start = Date(timeIntervalSince1970: 1_000)
        var state = WatchRecordingState(recording: WatchRecording(id: UUID(), startedAt: start), paused: false, count: 0)
        state.setPaused(true, at: start.addingTimeInterval(10))
        try WatchJourneyCache.writeActivity(state, at: directory)
        var restored = try XCTUnwrap(WatchJourneyCache.activity(at: directory))
        XCTAssertTrue(restored.paused)
        XCTAssertEqual(restored.elapsed(at: start.addingTimeInterval(100)), 10)
        restored.finish(at: start.addingTimeInterval(100))
        try WatchJourneyCache.writeActivity(restored, at: directory)
        XCTAssertEqual(WatchJourneyCache.activity(at: directory)?.recording.endedAt, start.addingTimeInterval(100))
    }

    func testSnapshotCarriesUntimedPlansAndBookingDetailsButExcludesProtectedTrips() throws {
        let actor = EntityID()
        let store = try LedgerStore.inMemory(actorId: actor)
        let now = Date(), today = LocalClock.string(Date(), in: .current)
        let (trip, _) = try store.createLedger(name: "Kyoto", currency: "JPY", startsOn: today, endsOn: today, myName: "QA")
        _ = try store.createPlan(PlanDraft(ledgerId: trip.id, kind: .flight, title: "Flight", startDate: today,
                                          startTime: "15:00", confirmation: "QA-123", note: "Terminal 2"))
        _ = try store.createPlan(PlanDraft(ledgerId: trip.id, kind: .sight, title: "Garden", startDate: today))
        let snapshot = try store.writer.read { try WatchJourneySnapshotWriter.build($0, actorID: actor, protected: [], now: now) }
        let cached = try XCTUnwrap(snapshot.journeys.first)
        XCTAssertEqual(Set(cached.plans.map(\.title)), ["Flight", "Garden"])
        XCTAssertEqual(cached.plans.first(where: { $0.title == "Flight" })?.confirmation, "QA-123")
        XCTAssertEqual(cached.plans.first(where: { $0.title == "Flight" })?.note, "Terminal 2")
        let protected = try store.writer.read { try WatchJourneySnapshotWriter.build($0, actorID: actor, protected: [trip.id], now: now) }
        XCTAssertTrue(protected.journeys.isEmpty)
    }

    func testCurrentAndUpcomingJourneysPrecedeUndatedAndPastTrips() throws {
        let actor = EntityID()
        let store = try LedgerStore.inMemory(actorId: actor)
        try store.setBillingAccess(proExpiresAt: .distantFuture)
        let now = Date(), today = LocalClock.string(Date(), in: .current)
        _ = try store.createLedger(name: "Unscheduled", currency: "JPY", myName: "QA")
        let (current, _) = try store.createLedger(name: "Current", currency: "JPY", startsOn: today, endsOn: today, myName: "QA")
        let tomorrow = try XCTUnwrap(LocalClock.adding(days: 1, to: today))
        let (upcoming, _) = try store.createLedger(name: "Upcoming", currency: "JPY", startsOn: tomorrow, endsOn: tomorrow, myName: "QA")
        let yesterday = try XCTUnwrap(LocalClock.adding(days: -1, to: today))
        _ = try store.createLedger(name: "Past", currency: "JPY", startsOn: yesterday, endsOn: yesterday, myName: "QA")
        let snapshot = try store.writer.read { try WatchJourneySnapshotWriter.build($0, actorID: actor, protected: [], now: now) }
        XCTAssertEqual(Array(snapshot.journeys.prefix(2).map(\.id)), [current.id.description, upcoming.id.description])
    }

    func testIndependentRecordingAcceptsDelayedOfflinePointsAndRejectsFutureOrPreStartFixes() {
        let start = Date(timeIntervalSince1970: 1_000)
        let recording = WatchRecording(id: UUID(), journeyID: "trip", startedAt: start, endedAt: start.addingTimeInterval(600))
        func point(_ offset: Double) -> WatchLocationPoint {
            WatchLocationPoint(at: start.addingTimeInterval(offset), latitude: 35, longitude: 135, accuracy: 10)
        }
        XCTAssertTrue(recording.contains(point(30), now: start.addingTimeInterval(7 * 86_400)))
        XCTAssertFalse(recording.contains(point(-1), now: start.addingTimeInterval(900)))
        XCTAssertFalse(recording.contains(point(601), now: start.addingTimeInterval(900)))
        XCTAssertFalse(recording.contains(point(30), now: start))
    }

    func testElapsedRecordingTimeFreezesWhilePausedAndAfterEnding() {
        let start = Date(timeIntervalSince1970: 1_000)
        var state = WatchRecordingState(recording: WatchRecording(id: UUID(), startedAt: start), paused: false, count: 0)
        state.setPaused(true, at: start.addingTimeInterval(10))
        XCTAssertEqual(state.elapsed(at: start.addingTimeInterval(100)), 10)
        state.setPaused(false, at: start.addingTimeInterval(40))
        XCTAssertEqual(state.elapsed(at: start.addingTimeInterval(50)), 20)
        state.setPaused(true, at: start.addingTimeInterval(50))
        state.finish(at: start.addingTimeInterval(80))
        XCTAssertEqual(state.elapsed(at: start.addingTimeInterval(200)), 20)
        XCTAssertEqual(state.recording.endedAt, start.addingTimeInterval(80))
    }

    func testCachedRecordingAccessExpiresOfflineWithoutRemovingSavedItinerary() {
        let expiry = Date(timeIntervalSince1970: 1_000)
        let subscription = WatchRecordingAccess(active: true, expiresAt: expiry)
        XCTAssertTrue(subscription.allowsRecording(at: expiry.addingTimeInterval(-1)))
        XCTAssertFalse(subscription.allowsRecording(at: expiry))
        XCTAssertFalse(WatchRecordingAccess(active: false).allowsRecording(at: expiry))
        XCTAssertTrue(WatchRecordingAccess(active: true).allowsRecording(at: expiry.addingTimeInterval(86_400)))
        let snapshot = WatchJourneySnapshot(updatedAt: expiry, journeys: [journey()], recordingAccess: subscription)
        XCTAssertNotNil(snapshot.journey(id: nil, at: expiry.addingTimeInterval(86_400)))
    }

    func testDistanceIgnoresStationaryJitterDuplicateFixesAndMovementWhilePaused() {
        let start = Date(timeIntervalSince1970: 1_000)
        var state = WatchRecordingState(recording: WatchRecording(id: UUID(), startedAt: start), paused: false, count: 0)
        func point(_ seconds: Double, _ latitude: Double) -> WatchLocationPoint {
            WatchLocationPoint(at: start.addingTimeInterval(seconds), latitude: latitude, longitude: 135, accuracy: 5)
        }
        state.append(point(0, 35))
        state.append(point(1, 35.000001))
        XCTAssertEqual(state.meters ?? 0, 0)
        state.append(point(60, 35.001))
        XCTAssertGreaterThan(state.meters ?? 0, 110)
        XCTAssertLessThan(state.meters ?? 0, 112)
        state.append(point(60, 35.001))
        XCTAssertEqual(state.count, 3)
        state.setPaused(true, at: start.addingTimeInterval(60))
        state.setPaused(false, at: start.addingTimeInterval(120))
        state.append(point(121, 36))
        XCTAssertLessThan(state.meters ?? 0, 112)
    }

    @MainActor func testOfflineRecordingAndCheckInWaitForSeparateDurableAcknowledgements() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let recording = WatchRecording(id: UUID(), journeyID: "42", startedAt: Date(timeIntervalSince1970: 100))
        let point = WatchLocationPoint(at: Date(timeIntervalSince1970: 120), latitude: 35, longitude: 135, accuracy: 10)
        let first = WatchLocationOutbox(directory: directory)
        try first.recover()
        _ = try first.append(point, captureID: recording.id, recording: recording)
        try first.flush()
        let checkIn = WatchLocationCheckIn(id: UUID(), journeyID: "42", name: "Garden", point: point)
        try first.saveCheckIn(checkIn)
        let recovered = WatchLocationOutbox(directory: directory)
        try recovered.recover()
        let queued = try XCTUnwrap(recovered.batches().first)
        let batch = try JSONDecoder().decode(WatchLocationBatch.self, from: queued.data)
        XCTAssertEqual(batch.recording, recording)
        XCTAssertEqual(batch.points, [point])
        XCTAssertEqual(try recovered.checkIns().first?.id, checkIn.id)
        XCTAssertEqual(try recovered.pendingCount(), 2)
        try recovered.acknowledge(queued.id)
        XCTAssertEqual(try recovered.pendingCount(), 1)
        try recovered.acknowledgeCheckIn(checkIn.id)
        XCTAssertEqual(try recovered.pendingCount(), 0)
    }

    @MainActor func testRecoveryKeepsCompletePointsWhenTheLastJournalWriteWasInterrupted() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let batch = WatchLocationBatch(id: UUID(), captureID: UUID(), points: [])
        let point = WatchLocationPoint(at: Date(), latitude: 35, longitude: 135, accuracy: 10)
        var data = try JSONEncoder().encode(batch)
        data.append(10)
        data.append(try JSONEncoder().encode(point))
        data.append(contentsOf: Data("\n{\"at\":".utf8))
        try data.write(to: directory.appending(path: "\(batch.id.uuidString).jsonl"))
        let outbox = WatchLocationOutbox(directory: directory)
        try outbox.recover()
        let recovered = try XCTUnwrap(outbox.batches().first)
        XCTAssertEqual(try JSONDecoder().decode(WatchLocationBatch.self, from: recovered.data).points, [point])
    }

    private func journey() -> WatchJourney {
        WatchJourney(id: "trip", name: "Kyoto", timeZone: "Asia/Tokyo", startsOn: nil, endsOn: nil, plans: [])
    }

    private func plan(id: String, date: String, start: Date) -> WatchJourneyPlan {
        WatchJourneyPlan(id: id, kind: .sight, title: id, localDate: date, start: start, timeZone: "Asia/Tokyo")
    }
}
