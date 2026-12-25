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

    func testAPollExpenseNamesThePollAndWaitsForTheWinnersPlace() throws {
        let placeId = "G-\(UUID().uuidString)"
        let created = Date(timeIntervalSince1970: 1_792_400_000)
        let poll = GroupMessage(id: EntityID(rawValue: 77), ledgerId: ledger.id, ordinal: 1, seq: 1, senderUserId: nil, senderDeviceId: EntityID(rawValue: 0),
                                senderParticipantId: GroupMessage.agentParticipantId, senderName: "Musubi", kind: .poll, body: "Dinner?", mentions: [],
                                replyTo: nil, images: [], reactions: [:], createdAt: created, editedAt: nil, deletedAt: nil,
                                poll: GroupPoll(question: "Dinner?", multi: false, closesAt: created, owner: people.me ?? "",
                                                options: [.init(id: "o1", place: .init(provider: "google", placeId: placeId), addedBy: "agent")],
                                                votes: [:], proxies: [:], status: .closed, result: nil))
        GroupPlaceDetails.shared.fetch = { _, _ in
            try await Task.sleep(for: .seconds(60))
            throw CancellationError()
        }
        let expense = card(.proposal, #"{"merchant":"Dinner","amount":"2400","currency":"JPY","payer":"innei","fromPoll":{"messageId":"77","optionId":"o1"}}"#)
        var factory = GroupCardFactory(store: store, ledger: ledger, model: GroupCardModel { _, _, _ in })
        factory.poll = { $0 == poll.id ? poll : nil }
        let linked = try XCTUnwrap(factory.configuration(expense, presentation: shown(expense), events: GroupCardEvents()) as? ProposalCardConfiguration)
        XCTAssertEqual(linked.placeTitle, String(localized: "From the \(created.formatted(date: .omitted, time: .shortened)) poll"))
        guard case .searching? = linked.placeRow else { return XCTFail("expected the place row to wait for the winner's details") }

        let unlinked = try XCTUnwrap(configuration(expense) as? ProposalCardConfiguration)
        XCTAssertNil(unlinked.placeTitle)
        XCTAssertNil(unlinked.placeRow)
    }

    func testRetryingAFailedPlaceAnnouncesLoadingBeforeTheFetchEnds() async throws {
        let details = GroupPlaceDetails.shared
        let placeId = "retry-\(UUID().uuidString)"
        let failed = expectation(forNotification: GroupPlaceDetails.changed, object: nil) { ($0.userInfo?["placeId"] as? String) == placeId }
        details.fetch = { _, _ in throw URLError(.notConnectedToInternet) }
        details.load([placeId])
        await fulfillment(of: [failed], timeout: 2)
        XCTAssertEqual(details.states(for: [placeId])[placeId], .failed)

        let loading = expectation(forNotification: GroupPlaceDetails.changed, object: nil) { ($0.userInfo?["placeId"] as? String) == placeId }
        details.fetch = { _, _ in
            try await Task.sleep(for: .seconds(60))
            throw CancellationError()
        }
        details.retry(placeId)
        await fulfillment(of: [loading], timeout: 1)
        XCTAssertEqual(details.states(for: [placeId])[placeId], .loading)
    }

    func testAPollExpenseUsesTheApplePlacePinnedToTheWinner() throws {
        let created = Date(timeIntervalSince1970: 1_792_400_000)
        let nishiki = GroupPoint(lat: 35.0050, lng: 135.7649, name: "Nishiki Market", address: "Nakagyo Ward", providerId: "A1", provider: "apple")
        let poll = GroupMessage(id: EntityID(rawValue: 78), ledgerId: ledger.id, ordinal: 1, seq: 1, senderUserId: nil, senderDeviceId: EntityID(rawValue: 0),
                                senderParticipantId: people.me ?? "", senderName: "innei", kind: .poll, body: "Dinner?", mentions: [],
                                replyTo: nil, images: [], reactions: [:], createdAt: created, editedAt: nil, deletedAt: nil,
                                poll: GroupPoll(question: "Dinner?", multi: false, closesAt: created, owner: people.me ?? "",
                                                options: [.init(id: "o1", text: "Street food", point: nishiki, addedBy: people.me ?? "")],
                                                votes: [:], proxies: [:], status: .closed, result: nil))
        let expense = card(.proposal, #"{"merchant":"Dinner","amount":"2400","currency":"JPY","payer":"innei","fromPoll":{"messageId":"78","optionId":"o1"}}"#)
        let model = GroupCardModel { _, _, _ in }
        var factory = GroupCardFactory(store: store, ledger: ledger, model: model)
        factory.poll = { $0 == poll.id ? poll : nil }
        let linked = try XCTUnwrap(factory.configuration(expense, presentation: shown(expense), events: GroupCardEvents()) as? ProposalCardConfiguration)
        guard case let .auto(_, selected)? = linked.placeRow else { return XCTFail("expected the pinned place to be chosen") }
        XCTAssertEqual(selected, Candidate(name: "Nishiki Market", address: "Nakagyo Ward", latitude: 35.0050, longitude: 135.7649, providerId: "A1", provider: "apple"))
        XCTAssertEqual(ProposalPlaceRow.chosen(hint: PlaceHint(name: ""), candidates: model.candidates(expense.id), choice: nil), selected)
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
            try await model.accept(message) { throw ProposalError.ledgerUnavailable(.noTargetLedger) }
            XCTFail("expected the write error")
        } catch {
            XCTAssertEqual(error as? ProposalError, .ledgerUnavailable(.noTargetLedger))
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

    func testChangeDismissesTheBookingBeforeComposing() async throws {
        let log = EventLog()
        let model = GroupCardModel { _, _, state in log.events.append("resolve \(state)") }
        try await model.revise(card(.booking, booking)) { log.events.append("compose") }
        XCTAssertEqual(log.events, ["resolve dismissed", "compose"])

        let offline = GroupCardModel { _, _, _ in throw RelayError.offline }
        let composed = EventLog()
        do {
            try await offline.revise(card(.booking, booking)) { composed.events.append("compose") }
            XCTFail("expected the dismiss error")
        } catch {
            XCTAssertEqual(error as? RelayError, .offline)
        }
        XCTAssertEqual(composed.events, ["compose"])
    }

    func testABookingWhosePlanIsGoneIsDismissed() async throws {
        let log = EventLog()
        let model = GroupCardModel { _, _, state in log.events.append("resolve \(state)") }
        let stale = card(.booking, #"{"plan":"Naha stay","booking":{"kind":"lodging","title":"Hotel Collective","startDate":"2026-11-01"}}"#)
        let before = try actionCount()
        do {
            try await model.accept(stale, dismissWhen: { if case PlanError.notFound = $0 { true } else { false } }) { _ = try self.store.acceptGroupBooking(stale, userId: "u-me") }
            XCTFail("expected the stale plan error")
        } catch {
            XCTAssertEqual(error as? PlanError, .notFound(.bookingPlan))
        }
        XCTAssertEqual(log.events, ["resolve dismissed"])
        XCTAssertEqual(try actionCount(), before)
    }

    func testARejectedResolveIsNotRetried() async {
        let log = EventLog()
        let model = GroupCardModel { _, _, _ in
            log.events.append("resolve")
            throw GroupSyncError.rejected("LEDGER_COMPLETED")
        }
        let message = card(.proposal, lunch)
        try? await model.accept(message) {}
        XCTAssertEqual(model.unresolved([message], userId: "u-me") { _ in true }.count, 0)
        let resolved = await model.resolveAccepted(message)
        XCTAssertFalse(resolved)
        XCTAssertEqual(log.events, ["resolve"])
    }

    func testASecondTapAfterARecordStaysQuiet() throws {
        let message = card(.proposal, lunch)
        try store.acceptGroupExpense(message, userId: "u-me")
        XCTAssertThrowsError(try store.acceptGroupExpense(message, userId: "u-me")) { error in
            XCTAssertTrue(GroupCardModel.isSettled(error, acceptedLocally: (try? store.hasAcceptedGroupCard(id: message.id)) ?? false))
        }
        XCTAssertFalse(GroupCardModel.isSettled(ProposalError.notPending(.groupCardAccepted), acceptedLocally: false))
        XCTAssertFalse(GroupCardModel.isSettled(ProposalError.ledgerUnavailable(.noTargetLedger), acceptedLocally: true))
    }

    func testCardsDisableTheirButtonsWhileAccepting() async throws {
        let model = GroupCardModel { _, _, _ in }
        let plan = card(.planProposal, plans)
        try await model.accept(plan, prepare: {
            XCTAssertEqual((self.configuration(plan, model: model) as? PlanProposalCardConfiguration)?.accepting, true)
            return false
        }) {}
        XCTAssertEqual((configuration(plan, model: model) as? PlanProposalCardConfiguration)?.accepting, false)
        let stay = card(.booking, booking)
        try await model.accept(stay, prepare: {
            XCTAssertEqual((self.configuration(stay, model: model) as? BookingCardConfiguration)?.accepting, true)
            return false
        }) {}
    }

    func testOnlyTheInvokerGetsThePlanPicker() throws {
        guard case .pending = try XCTUnwrap(configuration(card(.proposal, lunch)) as? ProposalCardConfiguration).planRow else {
            return XCTFail("the invoker picks the plan")
        }
        let theirs = try XCTUnwrap(configuration(card(.proposal, lunch, by: "mika")) as? ProposalCardConfiguration)
        if case .pending = theirs.planRow { XCTFail("a read-only card shows no picker") }
    }

}

@MainActor private final class FakeConnection {
    var online = false
}

@MainActor private final class EventLog {
    var events: [String] = []
}
