import Foundation
import LedgerDomain

extension SyncInspector {
    func summary(_ message: SyncOutbound) -> String {
        switch message {
        case let .hello(ledgers, chatCursor):
            return "\(Self.count(ledgers.count, "ledger")) · chatCursor \(chatCursor)"
        case let .push(msgId, restore, actions):
            let entities = Array(Set(actions.map(\.entity.rawValue))).sorted().joined(separator: ", ")
            let ledger = actions.first.map { name(of: $0.ledgerId) } ?? ""
            return ([Self.count(actions.count, "action"), entities, ledger, restore ? "restore" : "", "msg \(msgId.prefix(8))"])
                .filter { !$0.isEmpty }.joined(separator: " · ")
        case let .register(ledgerId, shared):
            return "\(name(of: ledgerId)) · \(shared ? "shared" : "solo")"
        case let .fetch(ledgerId, after, limit):
            return "\(name(of: ledgerId)) · after \(after)" + (limit.map { " · limit \($0)" } ?? "")
        case let .chatFetch(after):
            return "after \(after)"
        case let .chatAck(seq):
            return "seq \(seq)"
        case let .agentModel(_, delta, messages, _):
            return "\(delta ? "delta" : "full") · \(Self.count(messages, "message"))"
        case let .agentCancel(streamId):
            return String(streamId.prefix(8))
        case let .groupSend(msgId, draft, _):
            let kind = draft.location != nil || draft.poll != nil ? draft.kind.rawValue : draft.images.isEmpty ? "text" : Self.count(draft.images.count, "photo")
            return [name(of: draft.ledgerId), kind, "msg \(msgId.suffix(8))"].joined(separator: " · ")
        case let .groupEdit(msgId, ledgerId, _, _, _), let .groupRecall(msgId, ledgerId, _), let .groupLiveStop(msgId, ledgerId, _), let .groupReact(msgId, ledgerId, _, _, _, _),
             let .groupPollVote(msgId, ledgerId, _, _, _, _), let .groupPollAddOption(msgId, ledgerId, _, _, _), let .groupPollRemoveOption(msgId, ledgerId, _, _, _),
             let .groupPollPick(msgId, ledgerId, _, _, _), let .groupPollEnrich(msgId, ledgerId, _, _, _):
            return "\(name(of: ledgerId)) · msg \(msgId.suffix(8))"
        case let .groupAgentAsk(msgId, ledgerId, _, _), let .groupAgentRetry(msgId, ledgerId, _, _), let .groupAgentResolve(msgId, ledgerId, _, _),
             let .groupWeatherResolve(msgId, ledgerId, _, _, _):
            return "\(name(of: ledgerId)) · msg \(msgId.suffix(8))"
        case let .groupAgentDismiss(ledgerId, suggestionId):
            return "\(name(of: ledgerId)) · suggestion \(suggestionId.description.suffix(6))"
        case let .groupRead(ledgerId, ordinal):
            return "\(name(of: ledgerId)) · ordinal \(ordinal)"
        case let .groupMute(ledgerId, until):
            return "\(name(of: ledgerId)) · \(until == nil ? "unmuted" : "muted")"
        case let .groupFetch(ledgerId, after):
            return "\(name(of: ledgerId)) · after \(after)"
        case let .groupHistory(ledgerId, before):
            return "\(name(of: ledgerId)) · before \(before)"
        case let .presence(foreground):
            return foreground ? "foreground" : "background"
        }
    }

    func summary(_ message: SyncInbound) -> String {
        switch message {
        case .ready:
            return "handshake done"
        case .ping:
            return "keep-alive"
        case let .actions(frame):
            let catchUp = isCatchUp(frame.ledgerId)
            let count = Self.count(frame.actions.count + frame.unknown.count, "action")
            return "\(name(of: frame.ledgerId)) · seq \(frame.prevSeq)–\(frame.through) · \(count) · \(catchUp ? "catch-up" : "live")" + (frame.hasMore ? " · more" : "")
        case let .ack(msgId, accepted, rejected, _):
            var parts = ["msg \(msgId.prefix(8))", "\(accepted.count) accepted"]
            if let seq = accepted.map(\.seq).max() { parts.append("seq \(seq)") }
            if !rejected.isEmpty { parts.append("\(rejected.count) rejected (\(Set(rejected.map(\.code)).sorted().joined(separator: ", ")))") }
            return parts.joined(separator: " · ")
        case let .ledger(ledgerId, state, generation, shared, role):
            return ([name(of: ledgerId), state.rawValue, shared.map { $0 ? "shared" : "solo" } ?? "", generation.map { "gen \($0.prefix(6))" } ?? "", role?.rawValue ?? ""])
                .filter { !$0.isEmpty }.joined(separator: " · ")
        case let .roles(entries):
            return entries.map { "\(name(of: $0.ledgerId)) \($0.role.rawValue)" }.joined(separator: " · ")
        case let .ledgerRole(ledgerId, role):
            return "\(name(of: ledgerId)) · \(role.rawValue)"
        case let .chat(events, hasMore):
            return Self.count(events.count, "event") + (events.last.map { " · seq \($0.seq)" } ?? "") + (hasMore ? " · more" : "")
        case let .transfer(transfer):
            return "device …\(transfer.deviceId.description.suffix(6))"
        case let .location(update):
            return "\(name(of: update.ledgerId)) · device …\(update.deviceId.description.suffix(6))"
        case let .error(code, retryAfter, msgId):
            return ([code, retryAfter.map { "retry \($0)s" } ?? "", msgId.map { "msg \($0.prefix(8))" } ?? ""]).filter { !$0.isEmpty }.joined(separator: " · ")
        case let .agentEvent(streamId, _, kind):
            return "\(streamId.prefix(8)) · \(kind)"
        case let .agentError(streamId, status, body):
            let code = (try? JSONSerialization.jsonObject(with: body) as? [String: Any])?["code"] as? String
            return ([String(streamId.prefix(8)), "\(status)", code ?? ""]).filter { !$0.isEmpty }.joined(separator: " · ")
        case let .group(ledgerId, prevSeq, messages, hasMore):
            return "\(name(of: ledgerId)) · after \(prevSeq) · \(Self.count(messages.count, "message"))" + (hasMore ? " · more" : "")
        case let .groupReset(ledgerId, lastSeq, messages, _):
            return "\(name(of: ledgerId)) · reset to \(lastSeq) · \(Self.count(messages.count, "message"))"
        case let .groupPage(ledgerId, messages, more):
            return "\(name(of: ledgerId)) · \(Self.count(messages.count, "message"))" + (more ? " · more" : "")
        case let .groupAck(msgId, _, seq, _, _):
            return "msg \(msgId.suffix(8)) · seq \(seq)"
        case let .groupMember(update):
            return "\(name(of: update.ledgerId)) · read \(update.readOrdinal) · unread \(update.unread)"
        case let .groupAgentSuggest(suggestion):
            return "\(name(of: suggestion.ledgerId)) · \(suggestion.intent.rawValue)"
        case let .groupAgentTyping(ledgerId, _, on):
            return "\(name(of: ledgerId)) · \(on ? "on" : "off")"
        case let .groupAgentError(error):
            return "\(name(of: error.ledgerId)) · \(error.code.rawValue)"
        }
    }

    private func isCatchUp(_ ledgerId: EntityID) -> Bool {
        state.withLock { $0.status.phase != .online || $0.awaiting[SyncOutbound.fetchKey(ledgerId)] != nil }
    }

    static func count(_ value: Int, _ noun: String) -> String {
        "\(value) \(noun)\(value == 1 ? "" : "s")"
    }
}

extension SyncOutbound {
    static func fetchKey(_ ledgerId: EntityID) -> String { "actions:\(ledgerId)" }

    var replyKey: String? {
        switch self {
        case .hello: "ready"
        case let .push(msgId, _, _): "ack:\(msgId)"
        case let .register(ledgerId, _): "ledger:\(ledgerId)"
        case let .fetch(ledgerId, _, _): Self.fetchKey(ledgerId)
        case .chatFetch: "chat"
        case .chatAck, .agentCancel, .groupRead, .groupMute, .presence, .groupAgentDismiss: nil
        case let .agentModel(streamId, _, _, _): "agent:\(streamId)"
        case let .groupSend(msgId, _, _), let .groupEdit(msgId, _, _, _, _), let .groupRecall(msgId, _, _), let .groupLiveStop(msgId, _, _), let .groupReact(msgId, _, _, _, _, _),
             let .groupAgentAsk(msgId, _, _, _), let .groupAgentRetry(msgId, _, _, _), let .groupAgentResolve(msgId, _, _, _), let .groupWeatherResolve(msgId, _, _, _, _), let .groupPollVote(msgId, _, _, _, _, _), let .groupPollAddOption(msgId, _, _, _, _),
             let .groupPollRemoveOption(msgId, _, _, _, _), let .groupPollPick(msgId, _, _, _, _), let .groupPollEnrich(msgId, _, _, _, _): "ack:\(msgId)"
        case let .groupFetch(ledgerId, _): "group:\(ledgerId)"
        case let .groupHistory(ledgerId, _): "groupPage:\(ledgerId)"
        }
    }
}

extension SyncInbound {
    var type: String {
        switch self {
        case .ready: "ready"
        case .ping: "ping"
        case .actions: "actions"
        case .ack: "ack"
        case .ledger: "ledger"
        case .roles: "roles"
        case .ledgerRole: "role"
        case .chat: "chat"
        case .transfer: "transfer"
        case .location: "location"
        case .error: "error"
        case .agentEvent: "agent.event"
        case .agentError: "agent.error"
        case .group: "group"
        case .groupReset: "group.reset"
        case .groupPage: "group.page"
        case .groupAck: "group.ack"
        case .groupMember: "group.member"
        case .groupAgentSuggest: "group.agent.suggest"
        case .groupAgentTyping: "group.agent.typing"
        case .groupAgentError: "group.agent.error"
        }
    }

    var replyKey: String? {
        switch self {
        case .ready: "ready"
        case let .ack(msgId, _, _, _): "ack:\(msgId)"
        case let .error(_, _, msgId?): "ack:\(msgId)"
        case let .ledger(ledgerId, _, _, _, _): "ledger:\(ledgerId)"
        case let .actions(frame): SyncOutbound.fetchKey(frame.ledgerId)
        case .chat: "chat"
        case let .agentEvent(streamId, _, _), let .agentError(streamId, _, _): "agent:\(streamId)"
        case let .groupAck(msgId, _, _, _, _): "ack:\(msgId)"
        case let .group(ledgerId, _, _, _): "group:\(ledgerId)"
        case let .groupPage(ledgerId, _, _): "groupPage:\(ledgerId)"
        default: nil
        }
    }
}
