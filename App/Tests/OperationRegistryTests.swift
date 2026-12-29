import GRDB
import LedgerDomain
import LedgerPersistence
@testable import Nyatabi
import XCTest

// tools.run reaches the app through OperationRegistry; Packages/Harness/src/app/catalog.json says which operations it runs.
@MainActor
final class OperationRegistryTests: XCTestCase {
    private struct Catalog: Decodable {
        struct Operation: Decodable {
            let id: String
            let risk: String
            let card: String?
        }
        let operations: [Operation]
    }

    func testTheAppRunsExactlyTheCatalogsDirectAndGenericOperations() throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "Packages/Harness/src/app/catalog.json")
        let catalog = try JSONDecoder().decode(Catalog.self, from: Data(contentsOf: url))
        let ran = Set(catalog.operations.filter { $0.risk == "direct" || ($0.risk == "confirm" && $0.card == "generic") }.map(\.id))
        XCTAssertEqual(OperationRegistry.ids.subtracting(ran).sorted(), [], "run by the app but not a direct or generic operation in catalog.json")
        XCTAssertEqual(ran.subtracting(OperationRegistry.ids).sorted(), [], "in catalog.json but the app cannot run it")
    }

    // The synchronous read: in an async test, writer.read picks its async overload.
    private func read<T>(_ store: LedgerStore, _ body: (Database) throws -> T) throws -> T { try store.writer.read(body) }

    private func committed(_ store: LedgerStore, _ ledgerId: EntityID, _ outcome: OperationOutcome) throws -> EntityID {
        let conversation = try store.openConversation(ledgerId: ledgerId).id
        let run = try store.beginAgentRun(conversationId: conversation, text: "Mark it done").run
        let source = run.id.description + ":1"
        let call: [String: Any] = ["role": "assistant", "api": "openai-completions", "provider": "openai", "model": "fixture", "stopReason": "toolUse", "timestamp": 1,
                                   "content": [["type": "toolCall", "id": "call-0", "name": "repl", "arguments": ["code": "tools.run('ledger.markDone')"]]],
                                   "usage": ["input": 0, "output": 0, "cacheRead": 0, "cacheWrite": 0, "totalTokens": 0,
                                             "cost": ["input": 0, "output": 0, "cacheRead": 0, "cacheWrite": 0, "total": 0]]]
        try store.checkpointAgentMessage(conversationId: conversation, runId: run.id, id: source,
                                         payload: String(decoding: try JSONSerialization.data(withJSONObject: call), as: UTF8.self))
        let payload: [String: Any] = ["v": 1, "id": "ledger.markDone", "args": [:] as [String: Any], "summary": outcome.summary, "line": outcome.line,
                                      "result": outcome.result, "undo": outcome.undo ?? NSNull()]
        _ = try store.harnessCommitInnerCall([
            "conversationId": conversation.description, "runId": run.id.description, "assistantMessageId": source, "toolCallId": "call-0",
            "innerId": "call-0:1", "name": "run", "arguments": #"{"id":"ledger.markDone"}"#,
            "outcome": ["kind": "operationDone", "targetLedgerId": ledgerId.description,
                        "payload": String(decoding: try JSONSerialization.data(withJSONObject: payload), as: UTF8.self)],
        ])
        let made = try read(store) { try Message.filter(Column("conversationId") == conversation.description && Column("kind") == "operationDone").fetchOne($0) }
        return try XCTUnwrap(made).id
    }

    func testMarkDoneRunsOnTheStoreAndItsUndoReopensTheLedger() async throws {
        let store = try LedgerStore.inMemory()
        let ledger = try store.createLedger(name: "Kyoto", currency: "JPY", myName: "me").ledger
        let context = OperationContext(store: store, ledgerId: ledger.id, presenter: nil)
        let outcome = try await OperationRegistry.run("ledger.markDone", args: [:], context: context)
        XCTAssertNotNil(try context.ledger().archivedAt)
        XCTAssertEqual(outcome.summary, "Marked Kyoto as done")
        let message = try committed(store, ledger.id, outcome)
        try await OperationRegistry.undo(messageId: message, store: store, ledgerId: ledger.id, presenter: nil)
        XCTAssertNil(try context.ledger().archivedAt)
        do {
            try await OperationRegistry.undo(messageId: message, store: store, ledgerId: ledger.id, presenter: nil)
            XCTFail("an undo runs once")
        } catch {}
    }

    func testUndoLeavesALedgerThatChangedSince() async throws {
        let store = try LedgerStore.inMemory()
        let ledger = try store.createLedger(name: "Kyoto", currency: "JPY", myName: "me").ledger
        let context = OperationContext(store: store, ledgerId: ledger.id, presenter: nil)
        let outcome = try await OperationRegistry.run("ledger.markDone", args: [:], context: context)
        let message = try committed(store, ledger.id, outcome)
        try store.unarchiveLedger(id: ledger.id)
        try store.archiveLedger(id: ledger.id)
        do {
            try await OperationRegistry.undo(messageId: message, store: store, ledgerId: ledger.id, presenter: nil)
            XCTFail("the ledger changed since")
        } catch {
            XCTAssertEqual(error as? OperationError, .changedSince)
        }
        XCTAssertNotNil(try context.ledger().archivedAt, "left as it is")
        XCTAssertEqual(try read(store) { try Message.fetchOne($0, key: message.description)?.proposalState }, .accepted, "the record stays done, with why the undo did not run")
    }

    func testThePortAnswersARefusalAsTextForTheScript() async throws {
        let store = try LedgerStore.inMemory()
        let ledger = try store.createLedger(name: "Kyoto", currency: "JPY", myName: "me").ledger
        try store.archiveLedger(id: ledger.id)
        let request = try JSONSerialization.data(withJSONObject: [["id": "ledger.markDone", "args": [:] as [String: Any], "ledgerId": ledger.id.description], "call-0:1"])
        let answer = await OperationRegistry.port(request, store: store, excludedLedgerIds: [], presenter: nil)
        let reply = try XCTUnwrap(try JSONSerialization.jsonObject(with: answer) as? [String: Any])
        XCTAssertNotNil(reply["error"] as? String)
        let hidden = try JSONSerialization.data(withJSONObject: [["id": "ledger.reopen", "args": [:] as [String: Any], "ledgerId": ledger.id.description], "call-0:2"])
        let refusal = await OperationRegistry.port(hidden, store: store, excludedLedgerIds: [ledger.id.description], presenter: nil)
        let refused = try XCTUnwrap(try JSONSerialization.jsonObject(with: refusal) as? [String: Any])
        XCTAssertNotNil(refused["error"], "a ledger kept from the assistant is not one it can change")
        XCTAssertNotNil(try read(store) { try Ledger.fetchOne($0, key: ledger.id.description)?.archivedAt })
    }

    func testMemberAddAddsAPersonWithNoUndoBecauseTheAppHasNoRemove() async throws {
        let store = try LedgerStore.inMemory()
        let ledger = try store.createLedger(name: "Kyoto", currency: "JPY", myName: "me").ledger
        let outcome = try await OperationRegistry.run("member.add", args: ["name": " Mika "], context: OperationContext(store: store, ledgerId: ledger.id, presenter: nil))
        XCTAssertNil(outcome.undo)
        let names = try read(store) { try Participant.filter(Column("ledgerId") == ledger.id.description).fetchAll($0).map(\.name) }
        XCTAssertEqual(Set(names), ["me", "Mika"])
        do {
            _ = try await OperationRegistry.run("member.add", args: ["name": "mika"], context: OperationContext(store: store, ledgerId: ledger.id, presenter: nil))
            XCTFail("one person per name")
        } catch {}
    }

    func testMakeCompanionFindsTheGuestByName() async throws {
        let store = try LedgerStore.inMemory()
        let ledger = try store.createLedger(name: "Kyoto", currency: "JPY", myName: "me").ledger
        let guest = try store.addParticipant(ledgerId: ledger.id, name: "小林", isGuest: true)
        _ = try await OperationRegistry.run("member.makeCompanion", args: ["name": "小林"], context: OperationContext(store: store, ledgerId: ledger.id, presenter: nil))
        XCTAssertEqual(try read(store) { try Participant.fetchOne($0, key: guest.id.description)?.isGuest }, false)
    }

    func testDeleteThenUndoRestoresTheLedger() async throws {
        let store = try LedgerStore.inMemory()
        let ledger = try store.createLedger(name: "Kyoto", currency: "JPY", myName: "me").ledger
        let context = OperationContext(store: store, ledgerId: ledger.id, presenter: nil)
        let outcome = try await OperationRegistry.run("ledger.delete", args: [:], context: context)
        XCTAssertNotNil(try read(store) { try Ledger.fetchOne($0, key: ledger.id.description)?.deletedAt })
        try await OperationRegistry.revert("ledger.delete", record: try XCTUnwrap(outcome.undo), context: context)
        XCTAssertNil(try read(store) { try Ledger.fetchOne($0, key: ledger.id.description)?.deletedAt })
    }

    func testSettingsChangeWritesAndItsUndoPutsTheOldValueBackUnlessChangedSince() async throws {
        let store = try LedgerStore.inMemory()
        let ledger = try store.createLedger(name: "Kyoto", currency: "JPY", myName: "me").ledger
        let context = OperationContext(store: store, ledgerId: ledger.id, presenter: nil)
        let rename: [String: Any] = ["changes": [["id": "ledger.name", "value": "Kyoto 2027"]]]
        let outcome = try await OperationRegistry.run("settings.change", args: rename, context: context)
        XCTAssertEqual(try context.ledger().name, "Kyoto 2027")
        try await OperationRegistry.revert("settings.change", record: try XCTUnwrap(outcome.undo), context: context)
        XCTAssertEqual(try context.ledger().name, "Kyoto")

        let again = try await OperationRegistry.run("settings.change", args: rename, context: context)
        try store.setLedgerName(id: ledger.id, name: "Kyoto, renamed by hand")
        do {
            try await OperationRegistry.revert("settings.change", record: try XCTUnwrap(again.undo), context: context)
            XCTFail("changed since")
        } catch {
            XCTAssertEqual(error as? OperationError, .changedSince)
        }
        XCTAssertEqual(try context.ledger().name, "Kyoto, renamed by hand")
    }

    func testSettingsChangeRefusesWhatOnlyTheUserCanChange() async throws {
        let store = try LedgerStore.inMemory()
        let ledger = try store.createLedger(name: "Kyoto", currency: "JPY", myName: "me").ledger
        let locked: [String: Any] = ["changes": [["id": "ledger.locked", "value": "true"]]]
        do {
            _ = try await OperationRegistry.run("settings.change", args: locked, context: OperationContext(store: store, ledgerId: ledger.id, presenter: nil))
            XCTFail("ledger.locked is open-only")
        } catch {}
    }

    func testCancelingAPlanIsUndoneUnlessItChangedSince() async throws {
        let store = try LedgerStore.inMemory()
        let ledger = try store.createLedger(name: "Kyoto", currency: "JPY", startsOn: "2027-01-12", endsOn: "2027-01-16", myName: "me").ledger
        let plan = try store.savePlan(id: nil, PlanDraft(ledgerId: ledger.id, kind: .sight, title: "Fushimi Inari", startDate: "2027-01-13"), place: nil, endPlace: nil)
        let context = OperationContext(store: store, ledgerId: ledger.id, presenter: nil)
        let canceled = try await OperationRegistry.run("plan.cancel", args: ["plan": plan.id.description], context: context)
        XCTAssertNotNil(try read(store) { try Plan.fetchOne($0, key: plan.id.description)?.canceledAt })
        try await OperationRegistry.revert("plan.cancel", record: try XCTUnwrap(canceled.undo), context: context)
        XCTAssertNil(try read(store) { try Plan.fetchOne($0, key: plan.id.description)?.canceledAt })
        let again = try await OperationRegistry.run("plan.cancel", args: ["plan": plan.id.description], context: context)
        try store.setPlanCanceled(id: plan.id, false)
        try store.setPlanCanceled(id: plan.id, true)
        do {
            try await OperationRegistry.revert("plan.cancel", record: try XCTUnwrap(again.undo), context: context)
            XCTFail("changed since")
        } catch {}
    }

    // A recovered turn reruns its script: the same call answers from its record and does not run again.
    func testTheSameCallAnswersFromItsRecordInsteadOfRunningTwice() async throws {
        let store = try LedgerStore.inMemory()
        let ledger = try store.createLedger(name: "Kyoto", currency: "JPY", myName: "me").ledger
        let request = try JSONSerialization.data(withJSONObject: [["id": "ledger.markDone", "args": [:] as [String: Any], "ledgerId": ledger.id.description,
                                                                    "call": "R1:call-0:1"], "call-0:1"])
        let firstReply = await OperationRegistry.port(request, store: store, excludedLedgerIds: [], presenter: nil)
        let againReply = await OperationRegistry.port(request, store: store, excludedLedgerIds: [], presenter: nil)
        let first = try XCTUnwrap(try JSONSerialization.jsonObject(with: firstReply) as? [String: Any])
        let again = try XCTUnwrap(try JSONSerialization.jsonObject(with: againReply) as? [String: Any])
        XCTAssertNil(again["error"], "running it again would say it is already done")
        XCTAssertEqual(again["summary"] as? String, first["summary"] as? String)
    }

    func testASettingThatHadNoValueGetsNoUndo() async throws {
        let store = try LedgerStore.inMemory()
        let ledger = try store.createLedger(name: "Kyoto", currency: "JPY", myName: "me").ledger
        let dates: [String: Any] = ["changes": [["id": "ledger.dates", "value": "2027-01-12..2027-01-16"]]]
        let outcome = try await OperationRegistry.run("settings.change", args: dates, context: OperationContext(store: store, ledgerId: ledger.id, presenter: nil))
        XCTAssertNil(outcome.undo, "undo could not put “no dates” back, so the row offers none")
    }

    func testPermissionSettingsWaitForTheChatOnScreen() async throws {
        let store = try LedgerStore.inMemory()
        let distance: [String: Any] = ["changes": [["id": "liveActivity.liveDistance", "value": "true"]]]
        do {
            _ = try await OperationRegistry.run("settings.change", args: distance, context: OperationContext(store: store, ledgerId: nil, presenter: nil))
            XCTFail("turning on live distance may ask for location")
        } catch {
            XCTAssertTrue((error as? OperationError)?.english.contains("may ask for a permission") == true, "\(error)")
        }
    }
}
