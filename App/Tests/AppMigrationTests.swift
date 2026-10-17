import Foundation
import LedgerSync
import Synchronization
import XCTest
@testable import Nyatabi

private final class Counter: Sendable {
    private let value = Mutex([String: Int]())
    func add(_ key: String) { value.withLock { $0[key, default: 0] += 1 } }
    func count(_ key: String) -> Int { value.withLock { $0[key] ?? 0 } }
}

private struct Steps: AppMigration {
    let id: String
    var scopeKeys = ["device"]
    var steps = 2
    let counter: Counter
    var failure: (@Sendable (Int) throws -> Void)?
    var reopen: @Sendable (String) -> Bool = { _ in false }

    func scopes() async throws -> [String] { scopeKeys }

    func reopens(_ scope: String) async -> Bool { reopen(scope) }

    func run(_ step: AppMigrationStep) async throws -> AppMigrationOutcome {
        let done = try step.checkpoint(Int.self) ?? 0
        try failure?(done)
        counter.add("\(id)/\(step.scopeKey)")
        try step.save(checkpoint: done + 1, stage: "step", completed: done + 1, total: steps)
        return done + 1 >= steps ? .completed : .progressed
    }
}

private struct Boom: LocalizedError { var errorDescription: String? { "boom" } }

@MainActor
final class AppMigrationTests: XCTestCase {
    private var root: URL!

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: root)
    }

    private var announced: [String] = []

    private func coordinator(_ migrations: [any AppMigration], canRun: @escaping @MainActor () -> Bool = { true }) -> AppMigrationCoordinator {
        AppMigrationCoordinator(store: AppMigrationStore(root: root), migrations: migrations, canRun: canRun) { [weak self] in
            self?.announced.append($0.key)
        }
    }

    func testCompletedMigrationDoesNotRunAgainInALaterLaunch() async throws {
        let counter = Counter()
        await coordinator([Steps(id: "a", counter: counter)]).resume().value
        await coordinator([Steps(id: "a", counter: counter)]).resume().value
        XCTAssertEqual(counter.count("a/device"), 2)
        XCTAssertEqual(try AppMigrationStore(root: root).state(id: "a", scope: "device")?.phase, .completed)
    }

    func testInterruptedMigrationContinuesFromItsCheckpoint() async throws {
        let counter = Counter()
        let interrupted = Steps(id: "a", steps: 3, counter: counter) { done in if done == 1 { throw CancellationError() } }
        await coordinator([interrupted]).resume().value
        XCTAssertEqual(try AppMigrationStore(root: root).state(id: "a", scope: "device")?.phase, .pending)
        await coordinator([Steps(id: "a", steps: 3, counter: counter)]).resume().value
        XCTAssertEqual(counter.count("a/device"), 3)
        XCTAssertEqual(try AppMigrationStore(root: root).state(id: "a", scope: "device")?.completed, 3)
    }

    func testServerUpgradePreservesProgressAndLetsLocalMigrationsContinue() async throws {
        let counter = Counter()
        let blocked = Mutex(true)
        let server = Steps(id: "server", counter: counter) { done in
            if done == 1, blocked.withLock({ $0 }) { throw RelayError.upgradeRequired }
        }
        let subject = coordinator([server, Steps(id: "local", counter: counter)])
        await subject.resume().value
        let state = try XCTUnwrap(try AppMigrationStore(root: root).state(id: "server", scope: "device"))
        XCTAssertEqual(state.phase, .pending)
        XCTAssertEqual(state.completed, 1)
        XCTAssertEqual(counter.count("local/device"), 2)
        XCTAssertTrue(announced.isEmpty)
        blocked.withLock { $0 = false }
        await subject.resume().value
        XCTAssertEqual(counter.count("server/device"), 2)
        XCTAssertEqual(try AppMigrationStore(root: root).state(id: "server", scope: "device")?.phase, .completed)
    }

    func testWaitingMigrationLetsOthersRunAndBacksOff() async throws {
        let counter = Counter()
        let waiting = Steps(id: "a", counter: counter) { _ in throw AppMigrationWait(reason: .network) }
        let subject = coordinator([waiting, Steps(id: "b", counter: counter)])
        await subject.resume().value
        let state = try XCTUnwrap(try AppMigrationStore(root: root).state(id: "a", scope: "device"))
        XCTAssertEqual(state.phase, .waiting)
        XCTAssertEqual(state.waitReason, .network)
        XCTAssertGreaterThan(try XCTUnwrap(state.nextAttempt), Date())
        XCTAssertEqual(counter.count("b/device"), 2)
        await subject.resume().value
        XCTAssertEqual(try AppMigrationStore(root: root).state(id: "a", scope: "device")?.attempts, 1)
    }

    func testProgressStartsTheBackoffOver() async throws {
        let counter = Counter()
        let waits = Mutex([0])
        let flaky = Steps(id: "a", steps: 3, counter: counter) { done in
            if waits.withLock({ $0.contains(done) }) { throw AppMigrationWait(reason: .iCloud) }
        }
        let store = AppMigrationStore(root: root)
        await coordinator([flaky]).resume().value
        var state = try XCTUnwrap(try store.state(id: "a", scope: "device"))
        state.nextAttempt = .distantPast
        try store.save(state)
        waits.withLock { $0 = [1] }
        await coordinator([flaky]).resume().value
        XCTAssertEqual(try store.state(id: "a", scope: "device")?.attempts, 1)
    }

    func testACompletedScopeOpensAgainWhenItHasNewWork() async throws {
        let counter = Counter()
        await coordinator([Steps(id: "a", counter: counter)]).resume().value
        await coordinator([Steps(id: "a", counter: counter, reopen: { _ in true })]).resume().value
        XCTAssertEqual(counter.count("a/device"), 3)
        XCTAssertEqual(try AppMigrationStore(root: root).state(id: "a", scope: "device")?.phase, .completed)
    }

    func testFailureKeepsTheErrorUntilRetried() async throws {
        let counter = Counter()
        let failing = Mutex(true)
        let flaky = Steps(id: "a", counter: counter) { _ in if failing.withLock({ $0 }) { throw Boom() } }
        let subject = coordinator([flaky])
        await subject.resume().value
        await subject.resume().value
        let failed = try XCTUnwrap(try AppMigrationStore(root: root).state(id: "a", scope: "device"))
        XCTAssertEqual(failed.phase, .failed)
        XCTAssertEqual(failed.message, "boom")
        XCTAssertEqual(counter.count("a/device"), 0)
        failing.withLock { $0 = false }
        await subject.retry(id: "a", scope: "device").value
        XCTAssertEqual(try AppMigrationStore(root: root).state(id: "a", scope: "device")?.phase, .completed)
    }

    func testOverlappingResumesRunEachStepOnce() async throws {
        let counter = Counter()
        let subject = coordinator([Steps(id: "a", steps: 4, counter: counter)])
        let first = subject.resume(), second = subject.resume()
        await first.value
        await second.value
        XCTAssertEqual(counter.count("a/device"), 4)
    }

    func testNothingRunsOrCompletesWhileTheGateIsClosed() async throws {
        let counter = Counter()
        await coordinator([Steps(id: "a", counter: counter)], canRun: { false }).resume().value
        XCTAssertEqual(counter.count("a/device"), 0)
        XCTAssertNil(try AppMigrationStore(root: root).state(id: "a", scope: "device"))
    }

    func testEachScopeCompletesSeparately() async throws {
        let counter = Counter()
        await coordinator([Steps(id: "a", scopeKeys: ["one"], counter: counter)]).resume().value
        await coordinator([Steps(id: "a", scopeKeys: ["one", "two"], counter: counter)]).resume().value
        XCTAssertEqual(counter.count("a/one"), 2)
        XCTAssertEqual(counter.count("a/two"), 2)
    }

    func testUnreadableStateFailsInsteadOfStartingOver() async throws {
        let counter = Counter()
        let store = AppMigrationStore(root: root)
        try store.save(AppMigrationState(id: "a", scope: "device"))
        try Data("not json".utf8).write(to: store.url(id: "a", scope: "device"))
        let subject = coordinator([Steps(id: "a", counter: counter)])
        await subject.resume().value
        XCTAssertEqual(counter.count("a/device"), 0)
        XCTAssertThrowsError(try store.state(id: "a", scope: "device"))
        XCTAssertEqual(subject.states.first { $0.id == "a" }?.phase, .failed)
    }

    func testAProblemThatNeedsTheUserIsAnnouncedOncePerReason() async throws {
        let counter = Counter()
        let error = Mutex<Error>(Boom())
        let failing = Steps(id: "a", counter: counter) { _ in throw error.withLock { $0 } }
        await coordinator([failing]).resume().value
        await coordinator([failing]).resume().value
        XCTAssertEqual(announced, ["a/device"])
        await coordinator([failing]).retry(id: "a", scope: "device").value
        XCTAssertEqual(announced.count, 1)
        error.withLock { $0 = AppMigrationWait(reason: .space) }
        await coordinator([failing]).retry(id: "a", scope: "device").value
        XCTAssertEqual(announced.count, 2)
    }

    func testWaitingForTheNetworkIsNotAnnounced() async throws {
        let counter = Counter()
        await coordinator([Steps(id: "a", counter: counter) { _ in throw AppMigrationWait(reason: .network) }]).resume().value
        XCTAssertEqual(announced, [])
    }
}
