import LedgerDomain
import LedgerPersistence
import UIKit
import XCTest
@testable import Nyatabi

@MainActor
final class ActionCardTests: XCTestCase {
    private let trip = Ledger(id: EntityID(), name: "Osaka", type: "trip", defaultCurrency: "JPY", settlementCurrency: "JPY", createdAt: Date(), updatedAt: Date(),
                              startsOn: "2026-09-12", endsOn: "2026-09-15", version: 1, createdBy: EntityID(), updatedBy: EntityID())

    private func blocked(_ action: ActionProposal.Action, ledger: Ledger?, isOwner: Bool = true, viewOnly: Bool = false, sampleData: Bool = false) -> String? {
        ActionCardConfiguration.blocked(ActionProposal(action: action), ledger: ledger, isOwner: isOwner, viewOnly: viewOnly, sampleData: sampleData)
    }

    private func buttons(in view: UIView) -> [String] {
        ((view as? UIButton)?.accessibilityIdentifier.map { [$0] } ?? []) + view.subviews.flatMap(buttons)
    }

    func testMembersExportAndInviteButOnlyTheCreatorCompletesOrPublishes() {
        XCTAssertNil(blocked(.exportExcel, ledger: trip, isOwner: false))
        XCTAssertNil(blocked(.inviteLink, ledger: trip, isOwner: false))
        for action in [ActionProposal.Action.markDone, .shareItinerary, .stopItineraryShares] {
            XCTAssertEqual(blocked(action, ledger: trip, isOwner: false), "Only the trip's creator can do this.", "\(action)")
            XCTAssertNil(blocked(action, ledger: trip), "\(action)")
        }
    }

    // A card answered later than it was made: the ledger may have been completed, reopened or removed since.
    func testTheCardFollowsTheLedgerAsItIsNow() {
        var done = trip
        done.archivedAt = Date()
        XCTAssertNil(blocked(.exportExcel, ledger: done))
        XCTAssertNil(blocked(.reopen, ledger: done))
        XCTAssertEqual(blocked(.markDone, ledger: done), "It's already done.")
        XCTAssertEqual(blocked(.inviteLink, ledger: done), "Reopen it first.")
        XCTAssertEqual(blocked(.reopen, ledger: trip), "It's already open.")
        XCTAssertEqual(blocked(.exportExcel, ledger: nil), "This ledger is no longer available.")
        XCTAssertEqual(blocked(.inviteLink, ledger: trip, viewOnly: true), "You can only view this ledger now.")
        XCTAssertNil(blocked(.exportExcel, ledger: trip, viewOnly: true))
        XCTAssertNotNil(blocked(.shareItinerary, ledger: trip, sampleData: true))
    }

    // A completed trip's Reopen card has to take the tap that reopens it; its other pending cards stay inert.
    func testACompletedLedgerKeepsItsActionCardsTappable() {
        XCTAssertTrue(ChatViewController.takesTaps(.actionProposal, pending: true, readOnly: true))
        XCTAssertFalse(ChatViewController.takesTaps(.proposal, pending: true, readOnly: true))
        XCTAssertTrue(ChatViewController.takesTaps(.proposal, pending: true, readOnly: false))
        XCTAssertTrue(ChatViewController.takesTaps(.proposal, pending: false, readOnly: true))
    }

    // A home expense card records into the ledger on its chip, so the chip has to show that ledger's name.
    func testTheHomeExpenseChipShowsTheLedgerName() {
        let view = ProposalCardContentView(configuration: ProposalCardConfiguration(
            id: EntityID(), state: .pending, preview: .failure(ProposalError.ledgerUnavailable(.noTargetLedger)), target: trip, targetOptions: [trip],
            showsTarget: true, onAccept: {}, onDismiss: {}, onOpen: {}, onSelectPlace: { _ in }, onSelectPlan: { _ in }, onRetarget: { _ in }))
        view.frame = CGRect(x: 0, y: 0, width: 393, height: 400)
        view.layoutIfNeeded()
        func labels(in view: UIView) -> [UILabel] { ((view as? UILabel).map { [$0] } ?? []) + view.subviews.flatMap(labels) }
        let name = labels(in: view).first { $0.text == "Osaka" }
        XCTAssertNotNil(name)
        XCTAssertGreaterThanOrEqual(name?.bounds.width ?? 0, name?.intrinsicContentSize.width ?? 1, "the name is squeezed out of the chip")
    }

    // While a home expense card streams, it draws against the ledger it names, matched as the harness matches it.
    func testAHomeExpenseDraftFindsTheOngoingLedgerItNames() {
        var tokyo = trip
        tokyo.id = EntityID()
        tokyo.name = "Tokyo"
        XCTAssertEqual(ChatSession.homeTarget(payload: #"{"merchant":"Ramen","ledger":" osaka "}"#, ongoing: [trip, tokyo]), trip.id)
        XCTAssertNil(ChatSession.homeTarget(payload: #"{"merchant":"Ramen","ledger":"Kyoto"}"#, ongoing: [trip, tokyo]))
        XCTAssertNil(ChatSession.homeTarget(payload: #"{"merchant":"Ramen"}"#, ongoing: [trip]))
        var twin = trip
        twin.id = EntityID()
        XCTAssertNil(ChatSession.homeTarget(payload: #"{"ledger":"Osaka"}"#, ongoing: [trip, twin]), "two ledgers with that name: no guess")
    }

    func testABlockedCardOffersNoRunButtonAndOnlyRepeatableActionsRunAgain() {
        func card(_ state: ProposalState, blocked: String? = nil, again: String? = nil) -> [String] {
            buttons(in: ActionCardContentView(configuration: ActionCardConfiguration(
                title: "Export", symbol: "tablecells", lines: ["Osaka"], blocked: blocked, button: "Export", doneText: "Done", again: again,
                state: state, running: false, onRun: {}, onDismiss: {})))
        }
        XCTAssertEqual(card(.pending), ["action-dismiss", "action-run"])
        XCTAssertEqual(card(.pending, blocked: "Only the trip's creator can do this."), ["action-dismiss"])
        XCTAssertEqual(card(.accepted, again: "Export Again"), ["action-again"])
        XCTAssertEqual(card(.accepted), [String]())
    }
}
