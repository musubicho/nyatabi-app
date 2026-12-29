import LedgerDomain
import LedgerPersistence
@testable import Nyatabi
import XCTest

// The record line of a direct operation offers Undo only while it can still run, and says how an undo ended.
@MainActor
final class OperationCardTests: XCTestCase {
    private func row(_ state: ProposalState, failed: String? = nil, undoable: Bool = true) -> OperationDoneConfiguration {
        OperationDoneConfiguration(line: "Marked “Kyoto” as done", state: state, undoFailed: failed, undoable: undoable, running: false, onUndo: {})
    }

    func testUndoShowsOnlyUntilTheChatMovesOn() {
        XCTAssertTrue(row(.pending).canUndo)
        XCTAssertFalse(row(.accepted).canUndo)
        XCTAssertFalse(row(.dismissed).canUndo)
        XCTAssertFalse(row(.pending, undoable: false).canUndo, "an operation with nothing to undo (adding a person) shows no Undo")
        XCTAssertNil(row(.pending).note)
        XCTAssertNotNil(row(.dismissed).note, "an undone operation says so")
        XCTAssertTrue(row(.accepted, failed: "It changed").note?.contains("It changed") == true)
    }

    // Undoing "mark done" is what reopens a done ledger, so its row takes taps there.
    func testOperationsTakeTapsInADoneLedger() {
        XCTAssertTrue(ChatViewController.takesTaps(.operationDone, pending: true, readOnly: true))
        XCTAssertTrue(ChatViewController.takesTaps(.operationProposal, pending: true, readOnly: true))
        XCTAssertFalse(ChatViewController.takesTaps(.proposal, pending: true, readOnly: true))
    }

    func testARecordReadsWhatTheStoreKept() {
        let record = OperationRecord(#"{"id":"ledger.markDone","summary":"Marked Kyoto as done","line":"已将“Kyoto”标为已完成","undoFailed":"changed"}"#)
        XCTAssertEqual(record.id, "ledger.markDone")
        XCTAssertEqual(record.line, "已将“Kyoto”标为已完成", "the user's language, not the model's summary")
        XCTAssertEqual(record.undoFailed, "changed")
        XCTAssertFalse(record.hasUndo)
        XCTAssertTrue(OperationRecord(#"{"id":"ledger.markDone","undo":{"ledger":"L1","version":2}}"#).hasUndo)
        XCTAssertEqual(OperationRecord(#"{"id":"ledger.delete","done":{"summary":"Deleted","line":"Deleted “Kyoto”"}}"#).doneLine, "Deleted “Kyoto”")
    }
}
