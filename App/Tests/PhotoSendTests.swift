import GRDB
import LedgerDomain
import LedgerPersistence
import Synchronization
import XCTest
@testable import Nyatabi

@MainActor final class PhotoSendTests: XCTestCase {
    private let receipt = AgentImage(mimeType: "image/jpeg", data: Data([0xFF, 0xD8, 0xFF, 0x01]))
    private let ramen = AgentImage(mimeType: "image/jpeg", data: Data([0xFF, 0xD8, 0xFF, 0x02]))

    private func runner(_ store: LedgerStore, upload: @escaping DeviceRunner.PhotoUploader) throws -> DeviceRunner {
        try DeviceRunner(scope: .home, defaultTargetId: nil, store: store, cloud: CloudAgent(store: store),
                         requestLocation: { .init(status: .unavailable) }, report: { _ in }, photoUploader: upload)
    }

    private func runs(_ store: LedgerStore) throws -> [EntityID] {
        try store.writer.read { try EntityID.fetchAll($0, sql: "SELECT userMessageId FROM agentRun") }
    }

    private func idle(_ runner: DeviceRunner) async {
        for _ in 0..<200 where runner.isRunning { try? await Task.sleep(for: .milliseconds(10)) }
    }

    // Marks every photo the way ChatPhotoUploader would, without a relay.
    private nonisolated static func uploader(_ store: LedgerStore, failing: @escaping @Sendable () -> Set<Int> = { [] }) -> DeviceRunner.PhotoUploader {
        { messageId, progress in
            let failing = failing()
            var all = true
            for (index, photo) in ((try? store.photoUploads(messageId: messageId)) ?? []).enumerated() {
                if failing.contains(index) {
                    try? store.markPhotoFailed(imageId: photo.id, reason: "offline")
                    all = false
                } else {
                    try? store.markPhotoUploaded(imageId: photo.id)
                    progress(photo.id, 1)
                }
            }
            return all
        }
    }

    func testGoingToTheBackgroundDuringAnUploadStopsItAndStartsNoReply() async throws {
        let store = try LedgerStore.inMemory()
        let cancelled = Mutex(false)
        let runner = try runner(store) { messageId, _ in
            while !Task.isCancelled { try? await Task.sleep(for: .milliseconds(10)) }
            cancelled.withLock { $0 = true }
            for photo in (try? store.photoUploads(messageId: messageId)) ?? [] { try? store.markPhotoFailed(imageId: photo.id, reason: "cancelled") }
            return false
        }
        let message = try runner.send("这张", images: [receipt])
        try await Task.sleep(for: .milliseconds(50))
        runner.enterBackground()
        await idle(runner)
        XCTAssertTrue(cancelled.withLock { $0 })
        XCTAssertEqual(try runs(store), [])
        XCTAssertEqual(try store.messagePhotos(messageId: message).map(\.upload), [.failed("cancelled")])
        await runner.shutdown()
    }

    func testAFailedPhotoUploadStartsNoReply() async throws {
        let store = try LedgerStore.inMemory()
        let runner = try runner(store, upload: Self.uploader(store, failing: { [0] }))
        let message = try runner.send("晚上那家拉面的小票", images: [receipt])
        await idle(runner)
        XCTAssertEqual(try runs(store), [])
        XCTAssertEqual(try store.messagePhotos(messageId: message).map(\.upload), [.failed("offline")])
        await runner.shutdown()
    }

    func testTheReplyStartsOnceEveryPhotoIsUploaded() async throws {
        let store = try LedgerStore.inMemory()
        let runner = try runner(store, upload: Self.uploader(store))
        let message = try runner.send("晚上那家拉面的小票", images: [receipt, ramen])
        await idle(runner)
        XCTAssertEqual(try runs(store), [message])
        await runner.shutdown()
    }

    func testRetryUploadsTheFailedPhotoAgainThenReplies() async throws {
        let store = try LedgerStore.inMemory()
        let attempts = Mutex(0)
        let failing = Mutex<Set<Int>>([1])
        let upload = Self.uploader(store, failing: { failing.withLock { $0 } })
        let runner = try runner(store) { messageId, progress in
            attempts.withLock { $0 += 1 }
            return await upload(messageId, progress)
        }
        let message = try runner.send("两张", images: [receipt, ramen])
        await idle(runner)
        XCTAssertEqual(try store.photoUploads(messageId: message).count, 1)
        failing.withLock { $0 = [] }
        try runner.retryPhotos(messageId: message)
        await idle(runner)
        XCTAssertEqual(attempts.withLock { $0 }, 2)
        XCTAssertEqual(try runs(store), [message])
        await runner.shutdown()
    }

    func testSendingWithoutTheFailedPhotoRepliesToTheRest() async throws {
        let store = try LedgerStore.inMemory()
        let runner = try runner(store, upload: Self.uploader(store, failing: { [1] }))
        let message = try runner.send("两张", images: [receipt, ramen])
        await idle(runner)
        try runner.sendWithoutFailedPhotos(messageId: message)
        await idle(runner)
        XCTAssertEqual(try runs(store), [message])
        XCTAssertEqual(try store.messagePhotos(messageId: message).map(\.removed), [false, true])
        await runner.shutdown()
    }

    func testAnUnsentPhotoMessageCanBeDeleted() async throws {
        let store = try LedgerStore.inMemory()
        let runner = try runner(store, upload: Self.uploader(store, failing: { [0] }))
        let message = try runner.send("", images: [receipt])
        await idle(runner)
        try runner.deleteUnsent(messageId: message)
        let gone = try await store.writer.read { try Message.fetchOne($0, key: message.description) }
        XCTAssertNil(gone)
        await runner.shutdown()
    }

    func testWithoutCloudPhotosGoStraightToTheReply() async throws {
        let store = try LedgerStore.inMemory()
        let called = Mutex(false)
        let runner = try DeviceRunner(scope: .home, defaultTargetId: nil, store: store, requestLocation: { .init(status: .unavailable) }, report: { _ in },
                                      photoUploader: { _, _ in called.withLock { $0 = true }; return true })
        let message = try runner.send("", images: [receipt])
        XCTAssertEqual(try runs(store), [message])
        XCTAssertFalse(called.withLock { $0 })
        await runner.shutdown()
    }
}
