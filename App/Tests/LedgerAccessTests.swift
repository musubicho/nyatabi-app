import LedgerDomain
import LedgerPersistence
import GRDB
import LocalAuthentication
import UIKit
import XCTest
@testable import Nyatabi

@MainActor final class LedgerAccessTests: XCTestCase {
    func testAgentCannotStartALockedLedgerOrHomeTurn() async throws {
        let store = try LedgerStore.inMemory()
        let ledger = try store.createLedger(name: "Private", currency: "USD", myName: "Me").ledger
        let access = LedgerAccess(protectedIds: [ledger.id], authenticate: { false }, save: { _ in }, updatePrivacy: { _ in })
        for scope: ChatScope in [.ledger(ledger), .home] {
            let runner = try DeviceRunner(scope: scope, defaultTargetId: nil, store: store,
                requestLocation: { .init(status: .unavailable) }, report: { _ in }, access: access)
            XCTAssertThrowsError(try runner.send("Show private expenses", images: [])) {
                XCTAssertTrue($0 is LedgerAccessError)
            }
            XCTAssertFalse(runner.isRunning)
            await runner.shutdown()
        }
    }

    func testUnlockIsScopedAndBackgroundRequiresAuthenticationAgain() async throws {
        let first = EntityID(), second = EntityID()
        var authentications = 0
        let access = LedgerAccess(protectedIds: [first, second], authenticate: {
            authentications += 1
            return true
        }, save: { _ in }, updatePrivacy: { _ in })
        let unlocked = try await access.unlock([first])
        XCTAssertTrue(unlocked)
        XCTAssertFalse(access.isLocked(first))
        XCTAssertTrue(access.isLocked(second))
        _ = try await access.unlock([first])
        XCTAssertEqual(authentications, 1)
        access.lockAll()
        XCTAssertTrue(access.isLocked(first))
        _ = try await access.unlock([first])
        XCTAssertEqual(authentications, 2)
    }

    func testAChatStartedFromHomeOnlyNeedsItsOwnLedger() async throws {
        let store = try LedgerStore.inMemory()
        let visible = try store.createLedger(name: "Visible", currency: "USD", myName: "Me").ledger
        let privateLedger = try store.createLedger(name: "Private", currency: "USD", myName: "Me").ledger
        let home = try store.openConversation(scope: .home)
        let conversation = try store.openConversation(ledgerId: visible.id)
        try await store.writer.write { db in
            try db.execute(sql: "UPDATE conversation SET referenceConversationId = ?, referenceUntil = ? WHERE id = ?",
                           arguments: [home.id.description, Date(), conversation.id.description])
        }
        let access = LedgerAccess(protectedIds: [privateLedger.id], authenticate: { false }, save: { _ in }, updatePrivacy: { _ in })
        let runner = try DeviceRunner(scope: .ledger(visible), defaultTargetId: nil, store: store,
            requestLocation: { .init(status: .unavailable) }, report: { _ in }, access: access)
        do {
            _ = try runner.send("Plan the trip", images: [])
        } catch is LedgerAccessError {
            XCTFail("Another locked ledger must not block a chat whose own ledger is open")
        } catch {}
        await runner.shutdown()
    }

    func testCancelledAuthenticationDoesNotChangeTheLock() async throws {
        let id = EntityID()
        var saved = false
        let access = LedgerAccess(protectedIds: [id], authenticate: { false }, save: { _ in saved = true }, updatePrivacy: { _ in })
        let changed = try await access.setProtected(false, for: id)
        XCTAssertFalse(changed)
        XCTAssertTrue(access.isLocked(id))
        XCTAssertFalse(saved)
    }

    func testAnAuthenticationFinishingAfterBackgroundDoesNotUnlock() async throws {
        let id = EntityID()
        var continuation: CheckedContinuation<Bool, Never>?
        let access = LedgerAccess(protectedIds: [id], authenticate: {
            await withCheckedContinuation { continuation = $0 }
        }, save: { _ in }, updatePrivacy: { _ in })
        let pending = Task { try await access.unlock([id]) }
        while continuation == nil { await Task.yield() }
        access.lockAll()
        continuation?.resume(returning: true)
        let result = try await pending.value
        XCTAssertFalse(result)
        XCTAssertTrue(access.isLocked(id))
    }

    func testBothEnablingAndDisablingRequireFreshAuthentication() async throws {
        let id = EntityID()
        var authentications = 0
        var saved: Set<EntityID> = []
        var hidden: Set<String> = []
        let access = LedgerAccess(protectedIds: [], authenticate: {
            authentications += 1
            return true
        }, save: { saved = $0 }, updatePrivacy: { hidden = $0 })
        _ = try await access.setProtected(true, for: id)
        XCTAssertEqual(saved, [id])
        XCTAssertEqual(hidden, [id.description])
        XCTAssertFalse(access.isLocked(id))
        _ = try await access.setProtected(false, for: id)
        XCTAssertEqual(authentications, 2)
        XCTAssertTrue(saved.isEmpty)
    }

    func testNotificationPrivacyFailureDoesNotEnableTheLock() async {
        let id = EntityID()
        var saved: Set<EntityID> = []
        let access = LedgerAccess(protectedIds: [], authenticate: { true }, save: { saved = $0 }, updatePrivacy: { _ in
            throw URLError(.notConnectedToInternet)
        })
        do {
            _ = try await access.setProtected(true, for: id)
            XCTFail("A lock must not enable before notification previews are protected")
        } catch {
            XCTAssertFalse(access.protectedIds.contains(id))
            XCTAssertTrue(saved.isEmpty)
        }
    }

    func testBackgroundDuringPrivacyUpdateKeepsTheLedgerLocked() async throws {
        let id = EntityID()
        var continuation: CheckedContinuation<Void, Never>?
        let access = LedgerAccess(protectedIds: [], authenticate: { true }, save: { _ in }, updatePrivacy: { _ in
            await withCheckedContinuation { continuation = $0 }
        })
        let pending = Task { try await access.setProtected(true, for: id) }
        while continuation == nil { await Task.yield() }
        access.lockAll()
        continuation?.resume()
        let changed = try await pending.value
        XCTAssertTrue(changed)
        XCTAssertTrue(access.isLocked(id))
    }

    func testLockedLedgerPreventsCrossLedgerMemoryReads() async throws {
        let cloud = CloudAgent(store: try LedgerStore.inMemory())
        let data = try await cloud.port(target: "store", method: "memories", arguments: Data("[]".utf8),
            runId: EntityID(), ledgerId: EntityID(), excludingLedgerIds: [EntityID().description])
        let memories = try JSONSerialization.jsonObject(with: XCTUnwrap(data)) as? [Any]
        XCTAssertEqual(memories?.count, 0)
    }

    func testFailedPrivacyUpdateDoesNotUndoAnotherLedgersLock() async throws {
        let first = EntityID(), second = EntityID()
        var continuation: CheckedContinuation<Void, Error>?
        var updates = 0
        var saved: Set<EntityID> = []
        let access = LedgerAccess(protectedIds: [], authenticate: { true }, save: { saved = $0 }, updatePrivacy: { _ in
            updates += 1
            if updates == 1 { try await withCheckedThrowingContinuation { continuation = $0 } }
        })
        let pending = Task { try await access.setProtected(true, for: first) }
        while continuation == nil { await Task.yield() }
        _ = try await access.setProtected(true, for: second)
        continuation?.resume(throwing: URLError(.notConnectedToInternet))
        do { _ = try await pending.value; XCTFail("The first update should fail") } catch {}
        XCTAssertEqual(access.protectedIds, [second])
        XCTAssertEqual(saved, [second])
    }

    func testExpenseEditorRequiresTheSameLedgerAsItsDraft() throws {
        let store = try LedgerStore.inMemory()
        let (ledger, person) = try store.createLedger(name: "Private", currency: "USD", myName: "Me")
        let draft = ExpenseDraft(ledgerId: ledger.id, merchant: "Private expense", occurredAt: .now, currency: "USD", lines: [],
                                 payments: [PaymentDraft(person.id, amountMinor: 0)])
        let form = ExpenseFormView(participants: [person], currencies: ["USD"], base: draft, onCancel: {}, onSave: { _ in })
        let presenter = UINavigationController(rootViewController: ExpenseFormViewController(rootView: form))
        XCTAssertTrue(presenter.ledgerAccessIds.contains(ledger.id))
    }
}
