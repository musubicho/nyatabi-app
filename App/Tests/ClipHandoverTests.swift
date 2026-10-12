import LedgerDomain
import LedgerSync
import XCTest
@testable import Nyatabi

final class ClipHandoverTests: XCTestCase {
    private var scratch: URL!
    private var clip: ClipContainer!
    private var clipDefaults: UserDefaults!
    private var appDefaults: UserDefaults!
    private var destination: URL!
    private var suites: [String] = []

    override func setUpWithError() throws {
        scratch = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        destination = scratch.appending(path: "AppSupport")
        clipDefaults = try defaults()
        appDefaults = try defaults()
        clip = ClipContainer(root: scratch.appending(path: "Group/Clip"), defaults: clipDefaults)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: scratch)
        for suite in suites { UserDefaults.standard.removePersistentDomain(forName: suite) }
    }

    private func defaults() throws -> UserDefaults {
        let suite = "clip-handover-\(UUID().uuidString)"
        suites.append(suite)
        return try XCTUnwrap(UserDefaults(suiteName: suite))
    }

    private func seedClip(actorId: EntityID, ledgerId: EntityID?) throws {
        try FileManager.default.createDirectory(at: clip.root.appending(path: "Receipts"), withIntermediateDirectories: true)
        try Data("db".utf8).write(to: clip.databaseURL)
        try Data("wal".utf8).write(to: clip.root.appending(path: "ledger.sqlite-wal"))
        clipDefaults.set(actorId.description, forKey: ClipContainer.actorIdKey)
        clipDefaults.set("device-token", forKey: RelayClient.tokenKey)
        if let ledgerId { clipDefaults.set(ledgerId.description, forKey: ClipContainer.lastLedgerKey) }
    }

    func testAFreshAppTakesOverTheClipIdentityAndData() throws {
        let actorId = EntityID(), ledgerId = EntityID()
        try seedClip(actorId: actorId, ledgerId: ledgerId)

        let outcome = ClipHandover.run(from: clip, appDefaults: appDefaults, into: destination)

        XCTAssertEqual(outcome, ClipHandover.Outcome(actorId: actorId, ledgerId: ledgerId))
        XCTAssertEqual(appDefaults.string(forKey: ClipContainer.actorIdKey), actorId.description)
        XCTAssertEqual(appDefaults.string(forKey: RelayClient.tokenKey), "device-token")
        XCTAssertEqual(try Data(contentsOf: destination.appending(path: "ledger.sqlite")), Data("db".utf8))
        XCTAssertTrue(FileManager.default.fileExists(atPath: destination.appending(path: "ledger.sqlite-wal").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: destination.appending(path: "Receipts").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: clip.root.path))
        XCTAssertNil(clipDefaults.string(forKey: ClipContainer.actorIdKey))
        XCTAssertNil(clipDefaults.string(forKey: RelayClient.tokenKey))
    }

    func testAnAppWithItsOwnIdentityLeavesTheClipAlone() throws {
        try seedClip(actorId: EntityID(), ledgerId: nil)
        appDefaults.set(EntityID().description, forKey: ClipContainer.actorIdKey)

        XCTAssertNil(ClipHandover.run(from: clip, appDefaults: appDefaults, into: destination))
        XCTAssertTrue(FileManager.default.fileExists(atPath: clip.databaseURL.path))
        XCTAssertNil(appDefaults.string(forKey: RelayClient.tokenKey))
    }

    func testAnAppWithItsOwnDatabaseLeavesTheClipAlone() throws {
        try seedClip(actorId: EntityID(), ledgerId: nil)
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        try Data("mine".utf8).write(to: destination.appending(path: "ledger.sqlite"))

        XCTAssertNil(ClipHandover.run(from: clip, appDefaults: appDefaults, into: destination))
        XCTAssertEqual(try Data(contentsOf: destination.appending(path: "ledger.sqlite")), Data("mine".utf8))
        XCTAssertNil(appDefaults.string(forKey: ClipContainer.actorIdKey))
    }

    func testNothingHappensWithoutAClip() {
        XCTAssertNil(ClipHandover.run(from: clip, appDefaults: appDefaults, into: destination))
        XCTAssertNil(appDefaults.string(forKey: ClipContainer.actorIdKey))
    }

    func testAFailedMoveRollsBackToAFreshApp() throws {
        try seedClip(actorId: EntityID(), ledgerId: nil)
        try FileManager.default.createDirectory(at: destination.appending(path: "Receipts"), withIntermediateDirectories: true)
        try Data("keep".utf8).write(to: destination.appending(path: "Receipts/existing"))

        XCTAssertNil(ClipHandover.run(from: clip, appDefaults: appDefaults, into: destination))
        XCTAssertNil(appDefaults.string(forKey: ClipContainer.actorIdKey))
        XCTAssertNil(appDefaults.string(forKey: RelayClient.tokenKey))
        XCTAssertFalse(FileManager.default.fileExists(atPath: destination.appending(path: "ledger.sqlite").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: clip.databaseURL.path))
        XCTAssertEqual(clipDefaults.string(forKey: RelayClient.tokenKey), "device-token")
    }

    func testRunningTwiceIsHarmless() throws {
        try seedClip(actorId: EntityID(), ledgerId: nil)
        XCTAssertNotNil(ClipHandover.run(from: clip, appDefaults: appDefaults, into: destination))
        XCTAssertNil(ClipHandover.run(from: clip, appDefaults: appDefaults, into: destination))
        XCTAssertEqual(try Data(contentsOf: destination.appending(path: "ledger.sqlite")), Data("db".utf8))
    }
}
