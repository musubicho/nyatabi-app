import Foundation
import XCTest
@testable import Nyatabi

@MainActor
final class GroupAgentPendingRunsTests: XCTestCase {
    private struct Offline: Error {}

    private var defaults: UserDefaults!
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    override func setUp() {
        super.setUp()
        defaults = UserDefaults(suiteName: "GroupAgentPendingRunsTests")
        defaults.removePersistentDomain(forName: "GroupAgentPendingRunsTests")
    }

    private func run(_ id: String, minutesAgo: Double) -> GroupAgentPendingRun {
        GroupAgentPendingRun(runId: id, ledgerId: "77", participantId: "p1", startedAt: now.addingTimeInterval(-minutesAgo * 60))
    }

    func testALeftoverRunYoungerThanAnHourIsRefundedTypingStopsAndItIsCleared() async {
        let runs = GroupAgentPendingRuns(defaults: defaults)
        runs.begin(run("1", minutesAgo: 10))
        runs.begin(run("2", minutesAgo: 90))
        var refunded: [String] = [], stoppedTyping: [String] = []
        await runs.sweep(now: now, active: [], refund: { refunded.append($0.runId); return true }, typingOff: { stoppedTyping.append($0.runId) })
        XCTAssertEqual(refunded, ["1"], "a run over an hour old is past the server's refund window")
        XCTAssertEqual(Set(stoppedTyping), ["1", "2"])
        XCTAssertTrue(GroupAgentPendingRuns(defaults: defaults).runs.isEmpty, "cleared, and the list survives a relaunch")
    }

    func testAPostedRunIsClearedAndAStillRunningOneIsLeftAlone() async {
        let runs = GroupAgentPendingRuns(defaults: defaults)
        runs.begin(run("1", minutesAgo: 1))
        runs.begin(run("2", minutesAgo: 1))
        runs.end(runId: "1")
        var refunded: [String] = []
        await runs.sweep(now: now, active: ["2"], refund: { refunded.append($0.runId); return true }, typingOff: { _ in })
        XCTAssertEqual(refunded, [])
        XCTAssertEqual(runs.runs.map(\.runId), ["2"])
    }

    func testARefundThatCouldNotReachTheServerIsTriedAgainLater() async {
        let runs = GroupAgentPendingRuns(defaults: defaults)
        runs.begin(run("1", minutesAgo: 5))
        await runs.sweep(now: now, active: [], refund: { _ in throw Offline() }, typingOff: { _ in })
        XCTAssertEqual(runs.runs.map(\.runId), ["1"])
        await runs.sweep(now: now, active: [], refund: { _ in true }, typingOff: { _ in })
        XCTAssertTrue(runs.runs.isEmpty)
    }
}
