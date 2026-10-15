import LedgerDomain
import LedgerPersistence
import LedgerSync
import XCTest
@testable import Nyatabi

@MainActor
final class GroupAgentCardTests: XCTestCase {
    private var store: LedgerStore!
    private var ledger: Ledger!
    private var people = GroupPeople()
    private var mika = ""
    private let me = GroupIdentity(deviceId: EntityID(rawValue: 1), userId: "u-me")

    private let lunch = #"{"merchant":"Ramen","amount":"2400","currency":"JPY","payer":"innei","items":[{"name":"Ramen","amount":"2400","consumers":["innei","Mika"]}]}"#
    private let repay = #"{"from":"Mika","to":"innei","amount":"1200","currency":"JPY"}"#
    private let plans = #"{"plans":[{"kind":"sight","title":"Aquarium"},{"kind":"meal","title":"Soba"}]}"#
    private let changes = #"{"changes":[{"plan":"Aquarium","action":"cancel"}]}"#
    private let booking = #"{"booking":{"kind":"lodging","title":"Hotel Collective","startDate":"2026-11-01","endDate":"2026-11-04"}}"#

    override func setUp() async throws {
        store = try LedgerStore.inMemory()
        let created = try store.createLedger(name: "Okinawa", currency: "JPY", startsOn: "2026-11-01", endsOn: "2026-11-06", members: ["Mika"], myName: "innei")
        ledger = created.ledger
        let participants = try store.participants(ledgerId: ledger.id)
        mika = try XCTUnwrap(participants.first { $0.name == "Mika" }).id.description
        people = GroupPeople(participants: Dictionary(uniqueKeysWithValues: participants.map { ($0.id.description, $0) }), me: created.me.id.description)
    }

    private func card(_ kind: GroupAgentCard.Kind, _ payload: String, by invoker: String = "me", state: GroupCardState = .pending) -> GroupMessage {
        let participant = invoker == "me" ? people.me ?? "" : invoker == "mika" ? mika : invoker
        return GroupMessage(id: EntityID(), ledgerId: ledger.id, ordinal: 2, seq: 2, senderUserId: nil, senderDeviceId: EntityID(rawValue: 0),
                            senderParticipantId: GroupMessage.agentParticipantId, senderName: "Musubi", kind: .agentCard, body: "", mentions: [],
                            replyTo: nil, images: [], reactions: [:], createdAt: Date(), editedAt: nil, deletedAt: nil,
                            agent: GroupAgentInfo(invokedBy: participant, invokedByUserId: "u-\(invoker)", points: 15, triggerId: EntityID(rawValue: 1)),
                            card: GroupAgentCard(kind: kind, tool: "propose", payload: payload), cardState: state,
                            resolvedBy: state == .pending ? nil : participant)
    }

    private func shown(_ message: GroupMessage, readOnly: Bool = false) -> GroupCardPresentation {
        GroupCardPresentation(message: message, userId: me.userId, acceptedLocally: (try? store.hasAcceptedGroupCard(id: message.id)) ?? false,
                              ledgerReadOnly: readOnly, people: people)
    }

    private func configuration(_ message: GroupMessage, readOnly: Bool = false, model: GroupCardModel = GroupCardModel { _, _, _ in }) -> UIContentConfiguration? {
        GroupCardFactory(store: store, ledger: ledger, model: model).configuration(message, presentation: shown(message, readOnly: readOnly), events: GroupCardEvents())
    }

    private func actionCount() throws -> Int {
        try store.writer.read { try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM action") ?? 0 }
    }

    private func forgetAccepts(_ device: LedgerStore) throws {
        try device.writer.write { try $0.execute(sql: "DELETE FROM groupCardAccept") }
    }

    func testTheInvokerGetsTheActionsAndEveryoneElseWaits() {
        let mine = shown(card(.proposal, lunch))
        XCTAssertEqual(mine, GroupCardPresentation(state: .pending, readOnly: false, footnote: nil, isInvoker: true))
        let theirs = shown(card(.proposal, lunch, by: "mika"))
        XCTAssertEqual(theirs, GroupCardPresentation(state: .pending, readOnly: true, footnote: "Waiting for Mika to confirm", isInvoker: false))
        XCTAssertFalse(theirs.interactive)
        XCTAssertEqual(shown(card(.proposal, lunch, by: "p-gone")).footnote, "Waiting for confirmation")
    }

    func testACompletedLedgerIsReadOnlyForTheInvokerToo() {
        XCTAssertEqual(shown(card(.proposal, lunch), readOnly: true), GroupCardPresentation(state: .pending, readOnly: true, footnote: nil, isInvoker: true))
        XCTAssertEqual(shown(card(.proposal, lunch, by: "mika"), readOnly: true).footnote, nil)
    }

    func testResolvedCardsSayWhoResolvedThemToEveryoneElse() {
        XCTAssertEqual(shown(card(.proposal, lunch, by: "mika", state: .accepted)).footnote, "Mika recorded this")
        XCTAssertEqual(shown(card(.booking, booking, by: "mika", state: .accepted)).footnote, "Mika recorded this")
        XCTAssertEqual(shown(card(.planProposal, plans, by: "mika", state: .accepted)).footnote, "Mika confirmed this")
        XCTAssertEqual(shown(card(.repayment, repay, by: "mika", state: .dismissed)).footnote, "Mika dismissed this")
        let mine = shown(card(.proposal, lunch, state: .dismissed))
        XCTAssertEqual(mine.state, .dismissed)
        XCTAssertNil(mine.footnote)
        XCTAssertTrue(mine.interactive)
    }

    func testALocalAcceptShowsAcceptedOnlyToTheInvoker() throws {
        let message = card(.proposal, lunch)
        try store.acceptGroupExpense(message, userId: "u-me")
        XCTAssertEqual(GroupCardPresentation(message: message, userId: "u-me", acceptedLocally: true, ledgerReadOnly: false, people: people).state, .accepted)
        XCTAssertEqual(GroupCardPresentation(message: message, userId: "u-mika", acceptedLocally: true, ledgerReadOnly: false, people: people).state, .pending)
    }

    func testEachKindMapsToItsOneToOneCard() throws {
        let expense = try XCTUnwrap(configuration(card(.proposal, lunch)) as? ProposalCardConfiguration)
        XCTAssertEqual(expense.state, .pending)
        XCTAssertFalse(expense.readOnly)
        XCTAssertNoThrow(try expense.preview.get())
        let repayment = try XCTUnwrap(configuration(card(.repayment, repay, by: "mika")) as? RepaymentCardConfiguration)
        XCTAssertTrue(repayment.readOnly)
        XCTAssertEqual(repayment.footnote, "Waiting for Mika to confirm")
        XCTAssertEqual(try repayment.repayment.get().amount.minor, 1200)
        let plan = try XCTUnwrap(configuration(card(.planProposal, plans)) as? PlanProposalCardConfiguration)
        XCTAssertEqual(try plan.proposal.get().plans.count, 2)
        let change = try XCTUnwrap(configuration(card(.planChanges, changes, by: "mika", state: .accepted)) as? PlanChangesCardConfiguration)
        XCTAssertEqual(change.state, .accepted)
        XCTAssertEqual(change.footnote, "Mika confirmed this")
        let stay = try XCTUnwrap(configuration(card(.booking, booking), readOnly: true) as? BookingCardConfiguration)
        XCTAssertTrue(stay.readOnly)
        XCTAssertNil(stay.footnote)
    }

    func testAnAcceptedExpenseCardShowsTheRecordedExpense() throws {
        let message = card(.proposal, lunch)
        let expense = try store.acceptGroupExpense(message, userId: "u-me")
        XCTAssertEqual(GroupCardFactory.expenseId(message), expense.id)
        let accepted = try XCTUnwrap(configuration(message) as? ProposalCardConfiguration)
        XCTAssertEqual(accepted.state, .accepted)
        XCTAssertEqual(try accepted.preview.get().merchant, "Ramen")
        var resolved = message
        resolved.cardState = .accepted
        resolved.resolvedBy = people.me
        XCTAssertNil((configuration(resolved) as? ProposalCardConfiguration)?.footnote)
    }

    func testAcceptResolvesOnlyAfterTheLedgerWrite() async throws {
        var written = false
        var calls: [(EntityID, GroupCardResolution, Bool)] = []
        let model = GroupCardModel { _, id, state in calls.append((id, state, written)) }
        let message = card(.proposal, lunch)
        try await model.accept(message) { written = true }
        XCTAssertEqual(calls.count, 1)
        XCTAssertEqual(calls.first?.0, message.id)
        XCTAssertEqual(calls.first?.1, .accepted)
        XCTAssertEqual(calls.first?.2, true)
        XCTAssertTrue(model.accepting.isEmpty)
    }

    func testAFailedWriteNeverResolves() async {
        var calls = 0
        let model = GroupCardModel { _, _, _ in calls += 1 }
        let message = card(.proposal, lunch)
        do {
            try await model.accept(message) { throw ProposalError.ledgerUnavailable }
            XCTFail("expected the write error")
        } catch {
            XCTAssertEqual(error as? ProposalError, .ledgerUnavailable)
        }
        try? await model.accept(message, prepare: { false }) { XCTFail("no write after a declined rate") }
        XCTAssertEqual(calls, 0)
        XCTAssertTrue(model.accepting.isEmpty)
    }

    func testAnotherDevicesAcceptIsTreatedAsAlreadyAcceptedAndStillResolves() async throws {
        let message = card(.proposal, lunch)
        let phone = store!
        try phone.acceptGroupExpense(message, userId: "u-me")
        let tablet = try LedgerStore.inMemory()
        try phone.writer.backup(to: tablet.writer)
        try forgetAccepts(tablet)
        var calls: [GroupCardResolution] = []
        let model = GroupCardModel { _, _, state in calls.append(state) }
        try await model.accept(message) { try tablet.acceptGroupExpense(message, userId: "u-me") }
        XCTAssertEqual(calls, [.accepted])
        XCTAssertTrue(try tablet.hasAcceptedGroupCard(id: message.id))
    }

    func testAFailedResolveIsRetriedWithoutWritingAgain() async throws {
        let relay = FakeConnection()
        var calls = 0
        let model = GroupCardModel { _, _, _ in
            calls += 1
            if !relay.online { throw RelayError.offline }
        }
        let message = card(.proposal, lunch)
        var writes = 0
        try await model.accept(message) { writes += 1 }
        XCTAssertEqual(calls, 1)
        let others = [card(.proposal, lunch, by: "mika"), card(.proposal, lunch, state: .accepted)]
        XCTAssertEqual(model.unresolved([message] + others, userId: "u-me") { _ in true }.map(\.id), [message.id])
        XCTAssertTrue(model.unresolved([message], userId: "u-me") { _ in false }.isEmpty)
        relay.online = true
        let resolved = await model.resolveAccepted(message)
        XCTAssertTrue(resolved)
        XCTAssertEqual(calls, 2)
        XCTAssertEqual(writes, 1)
    }

    func testDismissResolvesWithoutTouchingTheLedger() async throws {
        var calls: [GroupCardResolution] = []
        let model = GroupCardModel { _, _, state in calls.append(state) }
        let before = try actionCount()
        try await model.dismiss(card(.repayment, repay))
        XCTAssertEqual(calls, [.dismissed])
        XCTAssertEqual(try actionCount(), before)
    }

    func testCardPreviewsNameTheKind() {
        XCTAssertEqual(GroupRow.preview(of: card(.proposal, lunch)), "[Expense]")
        XCTAssertEqual(GroupRow.preview(of: card(.repayment, repay)), "[Repayment]")
        XCTAssertEqual(GroupRow.preview(of: card(.planChanges, changes)), "[Plan]")
        XCTAssertEqual(GroupRow.preview(of: card(.booking, booking)), "[Booking]")
    }
}

@MainActor private final class FakeConnection {
    var online = false
}
