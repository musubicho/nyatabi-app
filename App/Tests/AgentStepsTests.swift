import AgentClient
import XCTest
@testable import Nyatabi

@MainActor
final class AgentStepsTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_000)
    private let script = AgentValue.object(["code": .string("""
        const rows = tools.read_expenses({});
        const split = tools.calculate({ expression: '1+1' });
        tools.propose_repayment({ from: 'Bob', to: 'Alice', amount: '10', currency: 'JPY' });
        """)])

    func testCallsInsideAScriptBecomeStepsUnderIt() {
        var steps = AgentSteps()
        steps.started(id: "c1", name: "repl", arguments: script, at: start)
        steps.started(id: "c1:1", name: "read_expenses", arguments: nil, at: start)
        XCTAssertEqual(steps.status, .working(String(localized: "Reading expenses…"),
                                              progress: AgentProgress(steps: [AgentStep(name: "read_expenses", state: .running, count: nil)], planned: 3, startedAt: start)))
        steps.ended(id: "c1:1", isError: false, count: 128)
        steps.started(id: "c1:2", name: "calculate", arguments: nil, at: start)
        steps.ended(id: "c1:2", isError: true, count: nil)
        XCTAssertEqual(steps.status?.progress?.steps, [
            AgentStep(name: "read_expenses", state: .done, count: 128),
            AgentStep(name: "calculate", state: .failed, count: nil),
        ])
        // Between calls the script is still running: it is the step shown, not thinking.
        XCTAssertEqual(steps.status?.title, String(localized: "Running code…"))
    }

    func testPollKeepsTheScriptsStepsAndANewToolStartsOver() {
        var steps = AgentSteps()
        steps.started(id: "c1", name: "repl", arguments: script, at: start)
        steps.started(id: "c1:1", name: "read_expenses", arguments: nil, at: start)
        steps.ended(id: "c1", isError: false, count: nil)
        XCTAssertNil(steps.status)
        steps.started(id: "c2", name: "poll", arguments: .object(["id": .string("1")]), at: start.addingTimeInterval(12))
        steps.started(id: "c1:2", name: "calculate", arguments: nil, at: start)
        XCTAssertEqual(steps.status?.progress?.steps.count, 2)
        XCTAssertEqual(steps.status?.progress?.startedAt, start)
        steps.started(id: "c3", name: "query_expenses", arguments: nil, at: start.addingTimeInterval(40))
        XCTAssertEqual(steps.status, .working(String(localized: "Searching expenses…")))
    }

    func testOnlyTheEndOfTheScriptOrOfACardCallEndsTheDraftCard() {
        var steps = AgentSteps()
        steps.started(id: "c1", name: "repl", arguments: script, at: start)
        steps.started(id: "c1:1", name: "read_expenses", arguments: nil, at: start)
        XCTAssertNil(steps.ended(id: "c1:1", isError: false, count: 3), "a read inside the script keeps the card being written")
        steps.started(id: "c1:2", name: "propose_repayment", arguments: nil, at: start)
        XCTAssertNil(steps.ended(id: "c1:2", isError: false, count: nil), "the stored card takes over the draft")
        XCTAssertEqual(steps.ended(id: "c1", isError: false, count: nil), .end)
    }

    func testAFailedCardCallDropsOnlyItsOwnCard() {
        var steps = AgentSteps()
        steps.started(id: "c1", name: "repl", arguments: script, at: start)
        steps.started(id: "c1:1", name: "propose_expense", arguments: nil, at: start)
        steps.started(id: "c1:2", name: "read_expenses", arguments: nil, at: start)
        steps.started(id: "c1:3", name: "propose_expense", arguments: nil, at: start)
        XCTAssertNil(steps.ended(id: "c1:2", isError: true, count: nil), "a failed read has no card")
        XCTAssertEqual(steps.ended(id: "c1:3", isError: true, count: nil), .drop(index: 1), "the second card call is the second card")
        XCTAssertEqual(steps.ended(id: "c1:1", isError: true, count: nil), .drop(index: 0))
    }

    func testACardTheScriptCreatedReadsAsCreated() {
        XCTAssertEqual(AgentStep(name: "propose_repayment", state: .done).title, String(localized: "Card created"))
        XCTAssertEqual(AgentStep(name: "propose_repayment", state: .running).title, String(localized: "Preparing the repayment…"))
    }

    func testToolsWithoutTheirOwnWordingSayWorkingNotExpense() {
        XCTAssertEqual(AgentStatus.tool("propose_action").title, String(localized: "Preparing an action…"))
        XCTAssertEqual(AgentStatus.tool("read_file").title, String(localized: "Reading the file…"))
        XCTAssertEqual(AgentStatus.tool("something_new").title, String(localized: "Working…"))
        XCTAssertEqual(AgentStatus.tool("propose_expense").title, String(localized: "Preparing the expense…"))
        XCTAssertEqual(AgentStatus.writing("repl").title, String(localized: "Writing a script…"))
    }
}
