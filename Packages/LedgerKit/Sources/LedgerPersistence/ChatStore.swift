import Foundation
import GRDB
import LedgerDomain

public enum ConversationKind: String, Sendable, Codable {
    case home, ledger
}

public enum ConversationScope: Hashable, Sendable {
    case home
    case ledger(EntityID)
}

public struct Conversation: Hashable, Sendable, Codable, Identifiable, FetchableRecord, PersistableRecord {
    public var id: EntityID
    public var ledgerId: EntityID?
    public var scope: ConversationKind = .ledger
    public var referenceConversationId: EntityID?
    public var referenceUntil: Date?
    public var createdAt: Date
    public var updatedAt: Date

}

public enum MessageRole: String, Sendable, Codable {
    case user, assistant
}

public enum MessageStatus: String, Sendable, Codable {
    case streaming, complete, failed
}

public enum MessageKind: String, Sendable, Codable {
    case text, proposal, repayment, ledgerProposal
}

public enum ProposalState: String, Sendable, Codable {
    case pending, accepted, dismissed
}

public struct Message: Hashable, Sendable, Codable, Identifiable, FetchableRecord, PersistableRecord {
    public var id: EntityID
    public var conversationId: EntityID
    public var role: MessageRole
    public var text: String
    public var status: MessageStatus
    public var error: String?
    public var createdAt: Date
    public var updatedAt: Date
    public var kind: MessageKind = .text
    public var payload: String?
    public var proposalState: ProposalState?
    public var expenseId: EntityID?
    public var agentRunId: EntityID?
    public var agentMessageId: String?
    public var targetLedgerId: EntityID?

}

extension LedgerStore {
    public func openConversation(ledgerId: EntityID) throws -> Conversation {
        try openConversation(scope: .ledger(ledgerId))
    }

    public func openConversation(scope: ConversationScope) throws -> Conversation {
        try writer.write { try Self.openConversation($0, scope: scope) }
    }

    static func openConversation(_ db: Database, scope: ConversationScope, reference: (id: EntityID, until: Date)? = nil) throws -> Conversation {
        let existing = switch scope {
        case .home: try Conversation.filter(Column("scope") == ConversationKind.home.rawValue).fetchOne(db)
        case .ledger(let id): try Conversation.filter(Column("scope") == ConversationKind.ledger.rawValue && Column("ledgerId") == id.description).fetchOne(db)
        }
        if let existing { return existing }
        let now = Date()
        var conversation = Conversation(id: EntityID(), createdAt: now, updatedAt: now)
        switch scope {
        case .home: conversation.scope = .home
        case .ledger(let id): conversation.ledgerId = id
        }
        conversation.referenceConversationId = reference?.id
        conversation.referenceUntil = reference?.until
        try conversation.insert(db)
        return conversation
    }

    public func referenceExcerpt(conversationId: EntityID, until: Date) throws -> String? {
        let messages = try writer.read { db in
            try Message.filter(Column("conversationId") == conversationId.description && Column("status") == MessageStatus.complete.rawValue
                               && Column("kind") == MessageKind.text.rawValue && Column("createdAt") < until && Column("text") != "")
                .order(Column("createdAt").desc).limit(20).fetchAll(db)
        }
        var kept: [String] = []
        var used = 0
        for message in messages {
            let line = "\(message.role == .user ? "用户" : "助手")：\(message.text)"
            let cost = line.count + (kept.isEmpty ? 0 : 1)
            if used + cost > 4000 {
                if kept.isEmpty { kept.append("…" + line.suffix(3999)) }
                break
            }
            kept.append(line)
            used += cost
        }
        return kept.isEmpty ? nil : kept.reversed().joined(separator: "\n")
    }

    public func appendUserTurn(conversationId: EntityID, text: String) throws -> (user: Message, assistant: Message) {
        let now = Date()
        let user = Message(id: EntityID(), conversationId: conversationId, role: .user, text: text, status: .complete, createdAt: now, updatedAt: now)
        let assistant = Message(id: EntityID(), conversationId: conversationId, role: .assistant, text: "", status: .streaming, createdAt: now.addingTimeInterval(0.001), updatedAt: now)
        try writer.write { db in
            try user.insert(db)
            try assistant.insert(db)
            try db.execute(sql: "UPDATE conversation SET updatedAt = ? WHERE id = ?", arguments: [now, conversationId.description])
        }
        return (user, assistant)
    }

    public func restartAssistantTurn(messageId: EntityID) throws {
        try writer.write { db in
            try db.execute(sql: "UPDATE message SET text = '', status = 'streaming', error = NULL, updatedAt = ? WHERE id = ?", arguments: [Date(), messageId.description])
        }
    }

    public func updateAssistantTurn(messageId: EntityID, text: String, status: MessageStatus, error: String? = nil) throws {
        try writer.write { db in
            try db.execute(sql: "UPDATE message SET text = ?, status = ?, error = ?, updatedAt = ? WHERE id = ?", arguments: [text, status.rawValue, error, Date(), messageId.description])
        }
    }

    public func appendProposal(conversationId: EntityID, payload: String) throws {
        let now = Date()
        let proposal = Message(
            id: EntityID(), conversationId: conversationId, role: .assistant, text: "", status: .complete,
            createdAt: now, updatedAt: now, kind: .proposal, payload: payload, proposalState: .pending
        )
        try writer.write { try proposal.insert($0) }
    }

    public func discardEmptyTurn(messageId: EntityID) throws {
        try writer.write { db in
            try db.execute(sql: "DELETE FROM message WHERE id = ? AND kind = 'text' AND text = ''", arguments: [messageId.description])
        }
    }

    @discardableResult
    public func acceptProposal(messageId: EntityID, ledgerId: EntityID, timeZone: TimeZone = .current, place: Candidate? = nil) throws -> Expense {
        try syncWrite { db in
            guard let message = try Message.fetchOne(db, key: messageId.description), message.kind == .proposal,
                  message.proposalState == .pending, let payload = message.payload,
                  let conversation = try Conversation.fetchOne(db, key: message.conversationId.description) else { throw ProposalError.notPending }
            switch conversation.scope {
            case .ledger: guard conversation.ledgerId == ledgerId else { throw ProposalError.notPending }
            case .home:
                guard message.targetLedgerId == ledgerId else { throw ProposalError.notPending }
                try Self.requireActiveLedger(db, ledgerId)
            }
            let proposal = try ExpenseProposal.decode(payload)
            let attached = try Receipt.fetchOne(db, sql: "SELECT receipt.* FROM receipt JOIN receiptInput i ON i.receiptId = receipt.id JOIN agentRun r ON r.userMessageId = i.messageId WHERE r.id = ?", arguments: [message.agentRunId?.description])
            let referenced = try Self.proposalReceipt(db, id: proposal.receiptId, conversationId: message.conversationId, ledgerId: ledgerId)
            if let attached, let referenced, attached.id != referenced.id { throw ProposalError.malformed }
            let receipt = attached ?? referenced
            if let receipt, receipt.expenseId != nil { throw ProposalError.notPending }
            let participants = try Participant
                .filter(Column("ledgerId") == ledgerId.description && Column("deletedAt") == nil)
                .order(Column("createdAt"))
                .fetchAll(db)
                .map { (id: $0.id, name: $0.name) }
            let draft = try proposal.draft(ledgerId: ledgerId, participants: participants, now: message.createdAt, timeZone: timeZone)
            var expense = try Self.insertExpense(db, draft, actorId: actorId)
            if let place {
                let placeRow = try Self.upsertPlace(db, ledgerId: ledgerId, candidate: place)
                try db.execute(sql: "UPDATE expense SET placeId = ? WHERE id = ?", arguments: [placeRow.id.description, expense.id.description])
                expense.placeId = placeRow.id
            } else if let hint = proposal.place {
                let json = String(data: try JSONEncoder().encode(hint), encoding: .utf8)
                try db.execute(sql: "UPDATE expense SET placeQuery = ? WHERE id = ?", arguments: [json, expense.id.description])
                expense.placeQuery = json
            }
            try db.execute(
                sql: "UPDATE message SET proposalState = 'accepted', expenseId = ?, updatedAt = ? WHERE id = ?",
                arguments: [expense.id.description, Date(), messageId.description]
            )
            if let receipt {
                try db.execute(sql: "UPDATE receipt SET expenseId = ? WHERE id = ?", arguments: [expense.id.description, receipt.id.description])
                try SyncLog.touch(db, .receipt, receipt.id)
            }
            return expense
        }
    }

    public func setProposalTarget(messageId: EntityID, ledgerId: EntityID) throws {
        try writer.write { db in
            guard let message = try Message.fetchOne(db, key: messageId.description), message.kind == .proposal, message.proposalState == .pending,
                  let conversation = try Conversation.fetchOne(db, key: message.conversationId.description), conversation.scope == .home
            else { throw ProposalError.notPending }
            try Self.requireActiveLedger(db, ledgerId)
            try db.execute(sql: "UPDATE message SET targetLedgerId = ?, updatedAt = ? WHERE id = ?", arguments: [ledgerId.description, Date(), messageId.description])
        }
    }

    @discardableResult
    public func acceptLedgerProposal(messageId: EntityID, myName: String? = nil) throws -> Ledger {
        try syncWrite { db in
            guard let message = try Message.fetchOne(db, key: messageId.description), message.kind == .ledgerProposal,
                  message.proposalState == .pending, let payload = message.payload,
                  let conversation = try Conversation.fetchOne(db, key: message.conversationId.description), conversation.scope == .home
            else { throw ProposalError.notPending }
            let proposal = try LedgerProposal.decode(payload)
            let (ledger, _) = try Self.insertLedger(db, actorId: actorId, name: proposal.name, type: proposal.cover ?? "trip", currency: proposal.currency,
                                                    settlementCurrency: proposal.settlementCurrency, note: proposal.note,
                                                    startsOn: proposal.startsOn, endsOn: proposal.endsOn, members: proposal.members,
                                                    myName: myName ?? (try Profile.fetchOne(db, key: actorId.description) == nil ? proposal.myName : nil))
            let now = Date()
            _ = try Self.openConversation(db, scope: .ledger(ledger.id), reference: (conversation.id, now))
            try db.execute(sql: "UPDATE message SET proposalState = 'accepted', targetLedgerId = ?, updatedAt = ? WHERE id = ?",
                           arguments: [ledger.id.description, now, messageId.description])
            return ledger
        }
    }

    static func resolveLedger(_ db: Database, named name: String) throws -> EntityID {
        let key = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let matches = try Ledger.filter(Column("deletedAt") == nil && Column("archivedAt") == nil).fetchAll(db)
            .filter { $0.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == key }
        guard let first = matches.first else { throw ProposalError.unknownLedger(name) }
        guard matches.count == 1 else { throw ProposalError.ambiguousLedger(name) }
        return first.id
    }

    static func requireActiveLedger(_ db: Database, _ id: EntityID) throws {
        guard let ledger = try Ledger.fetchOne(db, key: id.description), ledger.deletedAt == nil, ledger.archivedAt == nil else {
            throw ProposalError.ledgerUnavailable
        }
    }

    public func acceptRepayment(messageId: EntityID, ledgerId: EntityID) throws {
        try syncWrite { db in
            guard let message = try Message.fetchOne(db, key: messageId.description), message.kind == .repayment,
                  message.proposalState == .pending, let payload = message.payload,
                  let conversation = try Conversation.fetchOne(db, key: message.conversationId.description),
                  conversation.ledgerId == ledgerId else { throw ProposalError.notPending }
            let participants = try Participant.filter(Column("ledgerId") == ledgerId.description && Column("deletedAt") == nil).fetchAll(db)
            let resolved = try RepaymentProposal.decode(payload).resolve(participants: participants.map { ($0.id, $0.name) })
            try Self.insertTransfer(db, ledgerId: ledgerId, from: resolved.from, to: resolved.to, amount: resolved.amount,
                                    occurredAt: message.createdAt, note: resolved.note, actorId: actorId)
            try db.execute(sql: "UPDATE message SET proposalState = 'accepted', updatedAt = ? WHERE id = ?", arguments: [Date(), messageId.description])
        }
    }

    public func dismissProposal(messageId: EntityID) throws {
        try writer.write { db in
            try db.execute(
                sql: "UPDATE message SET proposalState = 'dismissed', updatedAt = ? WHERE id = ? AND proposalState = 'pending'",
                arguments: [Date(), messageId.description]
            )
        }
    }

    public func observeMessages(conversationId: EntityID) -> ValueObservation<ValueReducers.Fetch<[Message]>> {
        ValueObservation.tracking { db in
            try Message.filter(Column("conversationId") == conversationId.description).order(Column("createdAt")).fetchAll(db)
        }
    }

    static func failInterruptedStreams(_ db: Database) throws {
        try db.execute(sql: "UPDATE message SET status = 'failed', error = 'interrupted', updatedAt = ? WHERE status = 'streaming'", arguments: [Date()])
        try interruptRunningAgents(db)
    }
}
