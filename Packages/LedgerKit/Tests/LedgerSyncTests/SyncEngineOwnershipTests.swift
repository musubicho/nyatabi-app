import Foundation
import GRDB
import LedgerDomain
import LedgerPersistence
@testable import LedgerSync
import Synchronization
import Testing

private final class Refusals: Sendable {
    let seen = Mutex<[SyncRefusal]>([])
    var all: [SyncRefusal] { seen.withLock { $0 } }
}

private func listen(_ peer: Peer) async -> Refusals {
    let refusals = Refusals()
    await peer.engine.onRefused { refusal in refusals.seen.withLock { $0.append(refusal) } }
    return refusals
}

@Test func aJoinerLearnsItIsAMemberWhileTheCreatorStaysOwner() async throws {
    let pair = try await Pair()
    let tasks = [run(pair.a), run(pair.b)]
    defer { tasks.forEach { $0.cancel() } }
    #expect(try await eventually { try pair.b.store.syncLedgers().first?.role == .member })
    #expect(await eventually { await pair.a.online() })
    #expect(try pair.a.store.isOwner(ledgerId: pair.ledgerId))
}

@Test func aRoleFrameHandsTheLedgerToThisDevice() async throws {
    let pair = try await Pair()
    let task = run(pair.b)
    defer { task.cancel() }
    #expect(try await eventually { try pair.b.store.syncLedgers().first?.role == .member })
    pair.relay.deliverToSockets("role", ["ledgerId": pair.ledgerId.description, "role": "owner"])
    #expect(try await eventually { try pair.b.store.isOwner(ledgerId: pair.ledgerId) })
}

@Test func aLedgerChangeTheServerRefusesAsNotOwnerIsRolledBackWithOneNotice() async throws {
    let pair = try await Pair()
    let zone = try await pair.b.store.writer.read { try Ledger.fetchOne($0, key: pair.ledgerId.description)?.timeZone }
    try pair.b.store.setLedgerTimeZone(id: pair.ledgerId, timeZone: "Pacific/Honolulu")
    let refusals = await listen(pair.b)
    let task = run(pair.b)
    defer { task.cancel() }

    #expect(try await eventually { try pair.b.store.writer.read { try Ledger.fetchOne($0, key: pair.ledgerId.description)?.timeZone } == zone })
    #expect(await eventually { refusals.all == [SyncRefusal(ledgerId: pair.ledgerId, reason: .notOwner, count: 1)] })
    #expect(try pair.b.store.pendingActions(ledgerId: pair.ledgerId, limit: 10).isEmpty)
}

@Test func aRecordRefusedBecauseTheTripEndedDisappearsWithOneNotice() async throws {
    let pair = try await Pair()
    pair.relay.withState { $0.completed.insert(pair.ledgerId.description.lowercased()) }
    let payer = try #require(try await pair.b.store.writer.read { try Participant.fetchOne($0, key: pair.me.id.description) })
    let expense = try pair.b.store.createExpense(ExpenseDraft(
        ledgerId: pair.ledgerId, merchant: "late", occurredAt: Date(), currency: "JPY",
        lines: [LineDraft(name: "x", amountMinor: 500, consumers: [ConsumerDraft(payer.id)])], payments: [PaymentDraft(payer.id, amountMinor: 500)]))
    let refusals = await listen(pair.b)
    let task = run(pair.b)
    defer { task.cancel() }

    #expect(try await eventually { try pair.b.store.writer.read { try Expense.fetchOne($0, key: expense.id.description)?.deletedAt } != nil })
    #expect(await eventually { refusals.all == [SyncRefusal(ledgerId: pair.ledgerId, reason: .ledgerCompleted, count: 1)] })
}

@Test func ledgerFramesCarryTheRoleAndRolesListEveryLedger() throws {
    let ledger = EntityID()
    guard case let .ledgerRole(id, role)? = try SyncInbound.decode(#"{"type":"role","ledgerId":"\#(ledger)","role":"owner"}"#) else { Issue.record("role"); return }
    #expect(id == ledger && role == .owner)
    guard case let .roles(roles)? = try SyncInbound.decode(#"{"type":"roles","ledgers":[{"ledgerId":"\#(ledger)","role":"member"},{"ledgerId":"\#(ledger)","role":"admin"}]}"#) else { Issue.record("roles"); return }
    #expect(roles.map(\.ledgerId) == [ledger] && roles.map(\.role) == [.member])
}

@Test func aResetWithTheSameGenerationStartsOverAndUploadsWhatTheServerLost() async throws {
    let pair = try await Pair()
    let key = pair.ledgerId.description.lowercased()
    pair.relay.withState { $0.log[key] = []; $0.lastSeqs[key] = 0 }
    let task = run(pair.b)
    defer { task.cancel() }

    #expect(await eventually { pair.serverSeq() > 0 })
    #expect(try await eventually { try pair.b.store.syncLedgers().first?.cursor == pair.serverSeq() })
    #expect(pair.relay.withState { $0.log[key]?.contains { $0.entity == "expense" } } == true)
}
