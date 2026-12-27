import LedgerDomain
import LedgerPersistence
import LedgerSync
import XCTest
@testable import Nyatabi

@MainActor
final class GroupAgentRowTests: XCTestCase {
    private let ledger = EntityID(rawValue: 77)
    private let me = GroupIdentity(deviceId: EntityID(rawValue: 1), userId: "u-me")
    private let start = Date(timeIntervalSince1970: 1_791_700_000)

    private let mine = "101"
    private let mika = "102"
    private let shiro = "103"

    private func people(_ names: [Int64: String] = [101: "innei", 102: "Mika", 103: "Shiro"]) -> GroupPeople {
        let participants = names.map { id, name in
            Participant(id: EntityID(rawValue: id), ledgerId: ledger, name: name, createdAt: start, updatedAt: start, version: 1,
                        createdBy: me.deviceId, updatedBy: me.deviceId)
        }
        return GroupPeople(participants: Dictionary(uniqueKeysWithValues: participants.map { ($0.id.description, $0) }), me: mine)
    }

    private func message(_ id: Int64, from sender: String, body: String = "", mentions: [String] = [], agent: GroupAgentInfo? = nil,
                         card: GroupAgentCard? = nil) -> GroupMessage {
        GroupMessage(id: EntityID(rawValue: id), ledgerId: ledger, ordinal: id, seq: id, senderUserId: nil,
                     senderDeviceId: EntityID(rawValue: sender == GroupMessage.agentParticipantId ? 0 : 2), senderParticipantId: sender,
                     senderName: "Server Name", kind: card == nil ? .text : .agentCard, body: body, mentions: mentions, replyTo: nil, images: [],
                     reactions: [:], createdAt: start, editedAt: nil, deletedAt: nil, agent: agent, card: card, cardState: card == nil ? nil : .pending)
    }

    func testAgentRowsUseTheAssistantNameAndSayWhoInvokedItAndWhatItCost() {
        let info = GroupAgentInfo(invokedBy: mika, invokedByUserId: "u-mika", points: 12, triggerId: EntityID(rawValue: 1))
        let reply = message(2, from: GroupMessage.agentParticipantId, body: "Leave at 7:50.", agent: info)
        let row = GroupRow(message: reply, people: people(), me: me, quoted: nil)
        XCTAssertTrue(row.isAgent)
        XCTAssertFalse(row.mine)
        XCTAssertEqual(row.sender, "Musubi")
        XCTAssertEqual(GroupPeople.agentName, "Musubi")
        XCTAssertNil(row.avatar)
        XCTAssertEqual(row.invocation, GroupRow.Invocation(invoker: "Mika", points: 12, triggerId: EntityID(rawValue: 1)))
        XCTAssertEqual(row.invocation?.footnote, "Mika invoked · 12 pts")
    }

    func testAnInvokerWhoLeftStillShowsThePoints() {
        let info = GroupAgentInfo(invokedBy: "p-gone", invokedByUserId: "u-gone", points: 15, triggerId: EntityID(rawValue: 1))
        let row = GroupRow(message: message(2, from: GroupMessage.agentParticipantId, body: "Done.", agent: info), people: people(), me: me, quoted: nil)
        XCTAssertNil(row.invocation?.invoker)
        XCTAssertEqual(row.invocation?.footnote, "15 pts")
    }

    func testATurnChargedUnderOnePointShowsLessThanOnePoint() {
        let invoked = GroupRow.Invocation(invoker: "Mika", points: 0, triggerId: EntityID(rawValue: 1))
        XCTAssertEqual(invoked.footnote, "Mika invoked · <1 pt")
        XCTAssertEqual(GroupRow.Invocation(invoker: nil, points: 0, triggerId: EntityID(rawValue: 1)).footnote, "<1 pt")
    }

    func testAReplyPaidByTheSharedPoolNamesWhoPaid() {
        let paid = [GroupAgentPayment(userId: "u-mika", participantId: mika, points: 3), GroupAgentPayment(userId: "u-shiro", participantId: shiro, points: 5)]
        let info = GroupAgentInfo(invokedBy: mika, invokedByUserId: "u-mika", points: 8, triggerId: EntityID(rawValue: 1), paidBy: paid)
        let row = GroupRow(message: message(2, from: GroupMessage.agentParticipantId, body: "Done.", agent: info), people: people(), me: me, quoted: nil)
        XCTAssertEqual(row.invocation?.footnote, "Mika invoked · Used Mika 3 pts · Shiro 5 pts")

        let gone = GroupAgentInfo(invokedBy: "p-gone", invokedByUserId: "u-gone", points: 2, triggerId: EntityID(rawValue: 1),
                                  paidBy: [GroupAgentPayment(userId: "u-x", participantId: nil, points: 0), GroupAgentPayment(userId: "u-shiro", participantId: shiro, points: 2)])
        let goneRow = GroupRow(message: message(3, from: GroupMessage.agentParticipantId, body: "Done.", agent: gone), people: people(), me: me, quoted: nil)
        XCTAssertEqual(goneRow.invocation?.footnote, "Used a member <1 pt · Shiro 2 pts")
    }

    func testAReplyPaidOnlyByTheAskerKeepsThePlainPoints() {
        let info = GroupAgentInfo(invokedBy: mika, invokedByUserId: "u-mika", points: 4, triggerId: EntityID(rawValue: 1),
                                  paidBy: [GroupAgentPayment(userId: "u-mika", participantId: mika, points: 4)])
        let row = GroupRow(message: message(2, from: GroupMessage.agentParticipantId, body: "Done.", agent: info), people: people(), me: me, quoted: nil)
        XCTAssertEqual(row.invocation?.footnote, "Mika invoked · 4 pts")
    }

    func testMemberRowsHaveNoInvocationAndHighlightTheAgentMention() {
        let ask = message(1, from: shiro, body: "@Musubi when do we leave?", mentions: [GroupMessage.agentParticipantId, mine])
        let row = GroupRow(message: ask, people: people(), me: me, quoted: nil)
        XCTAssertFalse(row.isAgent)
        XCTAssertNil(row.invocation)
        XCTAssertEqual(row.sender, "Shiro")
        XCTAssertEqual(row.mentionNames, ["Musubi", "innei"])
    }

    func testQuotesAndNoticesNameTheAssistant() {
        let info = GroupAgentInfo(invokedBy: mika, invokedByUserId: "u-mika", points: 3, triggerId: EntityID(rawValue: 1))
        let reply = message(2, from: GroupMessage.agentParticipantId, body: "Leave at 7:50.", agent: info)
        let quoting = GroupRow(message: message(3, from: shiro, body: "Thanks"), people: people(), me: me, quoted: reply)
        XCTAssertEqual(quoting.quote?.name, "Musubi")
        XCTAssertEqual(people().name(of: reply), "Musubi")
    }

    func testCardRowsCarryTheCardAndItsStateSoAResolutionRedraws() {
        let info = GroupAgentInfo(invokedBy: mine, invokedByUserId: "u-me", points: 15, triggerId: EntityID(rawValue: 1))
        let card = GroupAgentCard(kind: .proposal, tool: "propose_expense", payload: "{}")
        let pending = GroupRow(message: message(2, from: GroupMessage.agentParticipantId, agent: info, card: card), people: people(), me: me, quoted: nil)
        XCTAssertEqual(pending.card, card)
        XCTAssertEqual(pending.cardState, .pending)
        var accepted = message(2, from: GroupMessage.agentParticipantId, agent: info, card: card)
        accepted.cardState = .accepted
        XCTAssertNotEqual(GroupRow(message: accepted, people: people(), me: me, quoted: nil), pending)
    }

    func testOnlyTheLastRowOfAnAnswerCarriesTheFootnote() {
        func info(_ trigger: Int64) -> GroupAgentInfo {
            GroupAgentInfo(invokedBy: mika, invokedByUserId: "u-mika", points: 12, triggerId: EntityID(rawValue: trigger))
        }
        let agent = GroupMessage.agentParticipantId
        let card = GroupAgentCard(kind: .proposal, tool: "propose_expense", payload: "{}")
        let messages = [
            message(2, from: agent, body: "Leave at 7:50.", agent: info(1)),
            message(3, from: agent, body: "Try the tofu on the way back.", agent: info(1)),
            message(4, from: shiro, body: "Record lunch"),
            message(5, from: agent, body: "Here it is.", agent: info(4)),
            message(6, from: agent, agent: info(4), card: card),
        ]
        let rows = GroupRow.invocationRuns(messages.map { GroupRow(message: $0, people: people(), me: me, quoted: nil) })
        XCTAssertEqual(rows.map { $0.invocation?.endsRun }, [false, true, nil, false, true])
        XCTAssertEqual(rows[4].card, card)
        XCTAssertEqual(rows[4].invocation?.footnote, "Mika invoked · 12 pts")
    }

    func testOnlyTheFirstRowOfAnAnswerQuotesTheTrigger() {
        func info(_ trigger: Int64) -> GroupAgentInfo {
            GroupAgentInfo(invokedBy: mika, invokedByUserId: "u-mika", points: 12, triggerId: EntityID(rawValue: trigger))
        }
        let agent = GroupMessage.agentParticipantId
        let first = message(1, from: mika, body: "@Musubi when do we leave?", mentions: [agent])
        let second = message(4, from: shiro, body: "@Musubi record lunch", mentions: [agent])
        let card = GroupAgentCard(kind: .proposal, tool: "propose_expense", payload: "{}")
        let replies: [(GroupMessage, GroupMessage?)] = [
            (first, nil),
            (message(2, from: agent, body: "Leave at 7:50.", agent: info(1)), first),
            (message(3, from: agent, body: "Try the tofu on the way back.", agent: info(1)), first),
            (second, nil),
            (message(5, from: agent, body: "Here it is.", agent: info(4)), second),
            (message(6, from: agent, agent: info(4), card: card), second),
            (message(7, from: mika, body: "Thanks"), second),
        ]
        let rows = GroupRow.invocationRuns(replies.map { GroupRow(message: $0.0, people: people(), me: me, quoted: $0.1) })
        XCTAssertEqual(rows.map { $0.quote?.text }, [nil, "@Musubi when do we leave?", nil, nil, "@Musubi record lunch", nil, "@Musubi record lunch"])
        XCTAssertEqual(rows.map { $0.invocation?.endsRun }, [nil, false, true, nil, false, true, nil])
    }

    func testTypingStaysLast() {
        let messages = [1, 2].map { EntityID(rawValue: $0) }
        XCTAssertEqual(GroupItem.layout(messages: messages, typing: true), messages.map(GroupItem.message) + [.typing])
        XCTAssertEqual(GroupItem.layout(messages: messages, typing: false), messages.map(GroupItem.message))
    }

    func testTheAgentLeadsTheMentionsOnlyWithCloudAI() {
        let group = people()
        let cloud = group.mentionCandidates(matching: "", includeAgent: true)
        XCTAssertEqual(cloud.first, GroupPeople.Mention(id: GroupMessage.agentParticipantId, name: "Musubi"))
        XCTAssertTrue(cloud.first?.isAgent == true)
        XCTAssertEqual(cloud.dropFirst().map(\.name), ["Mika", "Shiro"])
        let other = group.mentionCandidates(matching: "", includeAgent: false)
        XCTAssertEqual(other.map(\.name), ["Mika", "Shiro"])
        XCTAssertFalse(other.contains { $0.isAgent })
    }

    func testMentionsFilterTheAgentByNameAndKeepTheLimit() {
        let group = people()
        XCTAssertEqual(group.mentionCandidates(matching: "mus", includeAgent: true).map(\.name), ["Musubi"])
        XCTAssertEqual(group.mentionCandidates(matching: "shi", includeAgent: true).map(\.name), ["Shiro"])
        let crowd = people(Dictionary(uniqueKeysWithValues: (201...208).map { ($0, "Friend \($0)") } + [(101, "innei")]))
        let candidates = crowd.mentionCandidates(matching: "", includeAgent: true)
        XCTAssertEqual(candidates.count, 5)
        XCTAssertTrue(candidates[0].isAgent)
    }

    func testAgentErrorsMapToNoticesAndToasts() {
        XCTAssertEqual(GroupAgentFeedback(.quotaExceeded).notice, .quota)
        XCTAssertEqual(GroupAgentFeedback(.signInRequired).notice, .signIn)
        XCTAssertEqual(GroupAgentFeedback(.cloudRequired).notice, .cloud)
        for code in [GroupAgentError.Code.busy, .failed] {
            XCTAssertNil(GroupAgentFeedback(code).notice)
            XCTAssertNotNil(GroupAgentFeedback(code).toast)
            XCTAssertTrue(GroupAgentFeedback(code).retryable, "the toast offers Try Again")
        }
        for code in [GroupAgentError.Code.quotaExceeded, .signInRequired, .cloudRequired] {
            XCTAssertFalse(GroupAgentFeedback(code).retryable)
        }
    }

    func testQuotaOpensThePaywallNoticeAndBusyOnlyToasts() {
        let quota = GroupAgentFeedback(.quotaExceeded)
        XCTAssertEqual(quota.notice, .quota)
        XCTAssertEqual(quota.toast, "Couldn't ask Musubi")
        XCTAssertEqual(quota.detail, "Not enough AI points")
        XCTAssertNil(GroupAgentNotice.quota.action)
        XCTAssertEqual(AIQuotaNotice.text(refillsAt: nil), "Not enough AI points · Buy points or subscribe")
        XCTAssertEqual(AIQuotaNotice.paywall(refillsAt: nil), .pointsQuota(subscribed: false, resetsAt: nil))

        let busy = GroupAgentFeedback(.busy)
        XCTAssertEqual(busy.toast, "Musubi is busy")
        XCTAssertEqual(busy.detail, "Too many questions in this chat. Try again in a moment.")
        XCTAssertNil(busy.notice)
    }

}
