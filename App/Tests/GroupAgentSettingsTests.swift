import Foundation
import LedgerAgent
import LedgerDomain
import LedgerSync
import XCTest
@testable import Nyatabi

@MainActor
final class GroupAgentSettingsTests: XCTestCase {
    private struct Failure: Error {}

    private final class Transport: @unchecked Sendable {
        var calls: [(suggestions: Bool?, cloudAI: Bool)] = []
        var failing = false
        var gate: CheckedContinuation<Void, Never>?
        var holds = false

        func send(_ suggestions: Bool?, _ cloudAI: Bool) async throws -> GroupAgentSettings {
            calls.append((suggestions, cloudAI))
            if holds { await withCheckedContinuation { gate = $0 } }
            if failing { throw Failure() }
            return GroupAgentSettings(groupSuggestions: suggestions, cloudAI: cloudAI)
        }
    }

    private var transport = Transport()
    private var state = GroupAgentSync.State(signedIn: true, cloudAI: false)

    private func makeSync() -> GroupAgentSync {
        GroupAgentSync(send: { [transport] in try await transport.send($0, $1) }, state: { [unowned self] in state })
    }

    private func account(suggestions: String = "null", cloudAI: Bool) throws -> RelayAccount {
        let json = #"{"userId":"u","deviceIds":[],"ledgerIds":[],"cloudSync":false,"groupSuggestions":\#(suggestions),"cloudAI":\#(cloudAI)}"#
        return try JSONDecoder().decode(RelayAccount.self, from: Data(json.utf8))
    }

    func testToggleShowsThePlanDefaultWhenUnset() {
        XCTAssertTrue(GroupSuggestionsSetting.isOn(stored: nil, isPro: true))
        XCTAssertFalse(GroupSuggestionsSetting.isOn(stored: nil, isPro: false))
    }

    func testToggleShowsTheExplicitValueWhateverThePlan() {
        XCTAssertFalse(GroupSuggestionsSetting.isOn(stored: false, isPro: true))
        XCTAssertTrue(GroupSuggestionsSetting.isOn(stored: true, isPro: false))
    }

    func testNothingIsSentUntilTheAccountIsKnown() async {
        state.cloudAI = true
        await makeSync().reconcile()
        XCTAssertTrue(transport.calls.isEmpty)
    }

    func testALaunchThatMatchesTheServerSendsNothing() async throws {
        let sync = makeSync()
        sync.adopt(try account(cloudAI: false))
        await sync.reconcile()
        XCTAssertTrue(transport.calls.isEmpty)
    }

    func testAChangedStateIsSentOnceWithTheServersSuggestionsValue() async throws {
        let sync = makeSync()
        sync.adopt(try account(suggestions: "false", cloudAI: false))
        state.cloudAI = true
        await sync.reconcile()
        await sync.reconcile()
        XCTAssertEqual(transport.calls.count, 1)
        XCTAssertEqual(transport.calls[0].suggestions, false)
        XCTAssertTrue(transport.calls[0].cloudAI)
        XCTAssertEqual(sync.suggestions, false)
    }

    func testAnUnsetSuggestionsValueStaysNull() async throws {
        let sync = makeSync()
        sync.adopt(try account(cloudAI: false))
        state.cloudAI = true
        await sync.reconcile()
        XCTAssertNil(transport.calls[0].suggestions)
        XCTAssertNil(sync.suggestions)
    }

    func testAFailedSendRetriesOnTheNextChange() async throws {
        let sync = makeSync()
        sync.adopt(try account(cloudAI: false))
        state.cloudAI = true
        transport.failing = true
        await sync.reconcile()
        transport.failing = false
        await sync.reconcile()
        await sync.reconcile()
        XCTAssertEqual(transport.calls.count, 2)
    }

    func testSignedOutSendsNothing() async throws {
        let sync = makeSync()
        sync.adopt(try account(cloudAI: true))
        state = .init(signedIn: false, cloudAI: false)
        await sync.reconcile()
        XCTAssertTrue(transport.calls.isEmpty)
    }

    func testResetForgetsTheServerState() async throws {
        let sync = makeSync()
        sync.adopt(try account(suggestions: "true", cloudAI: false))
        sync.reset()
        state.cloudAI = true
        await sync.reconcile()
        XCTAssertTrue(transport.calls.isEmpty)
        XCTAssertNil(sync.suggestions)
    }

    func testChangesDuringASendCoalesceIntoOneFollowUp() async throws {
        let sync = makeSync()
        sync.adopt(try account(cloudAI: false))
        state.cloudAI = true
        transport.holds = true
        let first = Task { await sync.reconcile() }
        while transport.gate == nil { await Task.yield() }
        state.cloudAI = false
        await sync.reconcile()
        await sync.reconcile()
        transport.holds = false
        transport.gate?.resume()
        await first.value
        for _ in 0..<1000 where transport.calls.count < 2 { await Task.yield() }
        XCTAssertEqual(transport.calls.map(\.cloudAI), [true, false])
    }

    func testWritingTheToggleSendsAnExplicitValueWithTheCurrentCloudState() async throws {
        let sync = makeSync()
        sync.adopt(try account(cloudAI: true))
        state.cloudAI = true
        try await sync.setSuggestions(false)
        XCTAssertEqual(transport.calls.count, 1)
        XCTAssertEqual(transport.calls[0].suggestions, false)
        XCTAssertTrue(transport.calls[0].cloudAI)
        XCTAssertEqual(sync.suggestions, false)
    }

    func testAFailedToggleWriteRestoresThePreviousValue() async throws {
        let sync = makeSync()
        sync.adopt(try account(suggestions: "true", cloudAI: true))
        transport.failing = true
        do { try await sync.setSuggestions(false) } catch {}
        XCTAssertEqual(sync.suggestions, true)
    }

    private func memory(_ id: String, at recorded: Double) throws -> CloudMemory {
        let json = #"""
        {"id":"\#(id)","subjectParticipantId":null,"ledgerId":null,"dimension":"diet","feature":"f","resident":false,"lifetime":"trip","source":"stated","observations":1,"expiresAt":null,"text":"\#(id)","evidence":"","createdAt":0,"writerName":null,"recordedAt":\#(recorded),"mine":false}
        """#
        return try JSONDecoder().decode(CloudMemory.self, from: Data(json.utf8))
    }

    func testMemoriesGroupByPersonInRosterOrderAndSkipEmptyPeople() throws {
        let start = Date(timeIntervalSince1970: 1_791_700_000)
        let ledger = EntityID(rawValue: 9)
        let people = [101, 102, 103].map {
            Participant(id: EntityID(rawValue: Int64($0)), ledgerId: ledger, name: "p\($0)", createdAt: start, updatedAt: start, version: 1,
                        createdBy: EntityID(rawValue: 1), updatedBy: EntityID(rawValue: 1))
        }
        let groups = GroupMemoryGroup.make(memories: [
            people[2].id: [try memory("old", at: 1), try memory("new", at: 5)],
            people[0].id: [try memory("solo", at: 3)],
        ], participants: people)
        XCTAssertEqual(groups.map(\.person.name), ["p101", "p103"])
        XCTAssertEqual(groups[1].memories.map(\.id), ["new", "old"])
    }

    func testAToggleWriteDuringAReconcileWinsLocallyAndOnTheServer() async throws {
        let sync = makeSync()
        sync.adopt(try account(suggestions: "true", cloudAI: false))
        state.cloudAI = true
        transport.holds = true
        let reconciling = Task { await sync.reconcile() }
        while transport.gate == nil { await Task.yield() }
        let writing = Task { try await sync.setSuggestions(false) }
        for _ in 0..<20 { await Task.yield() }
        transport.holds = false
        transport.gate?.resume()
        await reconciling.value
        try await writing.value
        for _ in 0..<200 { await Task.yield() }
        XCTAssertEqual(sync.suggestions, false)
        XCTAssertEqual(transport.calls.last?.suggestions, false)
    }

    func testOnlyTheLatestToggleWriteWaitingBehindAReconcileIsSent() async throws {
        let sync = makeSync()
        sync.adopt(try account(suggestions: "true", cloudAI: false))
        state.cloudAI = true
        transport.holds = true
        let reconciling = Task { await sync.reconcile() }
        while transport.gate == nil { await Task.yield() }
        let stale = Task { try await sync.setSuggestions(false) }
        for _ in 0..<20 { await Task.yield() }
        let latest = Task { try await sync.setSuggestions(true) }
        for _ in 0..<20 { await Task.yield() }
        XCTAssertEqual(transport.calls.count, 1)
        transport.holds = false
        transport.gate?.resume()
        await reconciling.value
        try await stale.value
        try await latest.value
        XCTAssertFalse(transport.calls.contains { $0.suggestions == false })
        XCTAssertEqual(transport.calls.last?.suggestions, true)
        XCTAssertEqual(sync.suggestions, true)
    }

    func testAResponseFromBeforeResetIsNotApplied() async throws {
        let sync = makeSync()
        sync.adopt(try account(suggestions: "true", cloudAI: false))
        state.cloudAI = true
        transport.holds = true
        let reconciling = Task { await sync.reconcile() }
        while transport.gate == nil { await Task.yield() }
        sync.reset()
        transport.holds = false
        transport.gate?.resume()
        await reconciling.value
        XCTAssertNil(sync.suggestions)
    }

    private func settingsContent(offersGroupChat: Bool, people: [Participant]) throws -> LedgerSettingsViewController.Content {
        var content = LedgerSettingsViewController.Content()
        content.participants = people
        content.memoriesAvailable = true
        content.offersGroupChat = offersGroupChat
        content.me = people[0].id
        content.memories = [people[1].id: [try memory("m1", at: 1)]]
        return content
    }

    private func roster() -> [Participant] {
        let start = Date(timeIntervalSince1970: 1_791_700_000)
        return [101, 102].map {
            Participant(id: EntityID(rawValue: Int64($0)), ledgerId: EntityID(rawValue: 9), name: "p\($0)", createdAt: start, updatedAt: start, version: 1,
                        createdBy: EntityID(rawValue: 1), updatedBy: EntityID(rawValue: 1))
        }
    }

    func testMembersListInlineMemoriesOnlyWhenTheLedgerHasNoGroupChat() throws {
        let people = roster()
        let inline = LedgerSettingsViewController.participantItems(people, content: try settingsContent(offersGroupChat: false, people: people))
        XCTAssertEqual(inline, [.participant(people[0].id), .memoryNote, .participant(people[1].id), .memory("m1")])
        let grouped = LedgerSettingsViewController.participantItems(people, content: try settingsContent(offersGroupChat: true, people: people))
        XCTAssertEqual(grouped, [.participant(people[0].id), .participant(people[1].id)])
    }
}
