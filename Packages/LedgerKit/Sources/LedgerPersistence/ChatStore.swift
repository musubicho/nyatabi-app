import Foundation
import GRDB
import LedgerDomain

public enum ConversationKind: String, Sendable, Codable {
    case home, ledger
}

public enum ConversationScope: Hashable, Sendable {
    case home
    case ledger(UUID)
}

public struct Conversation: Hashable, Sendable, Codable, Identifiable, FetchableRecord, PersistableRecord {
    public var id: UUID
    public var ledgerId: UUID?
    public var scope: ConversationKind = .ledger
    public var referenceConversationId: UUID?
    public var referenceUntil: Date?
    public var createdAt: Date
    public var updatedAt: Date

    public static func databaseUUIDEncodingStrategy(for column: String) -> DatabaseUUIDEncodingStrategy { .uppercaseString }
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
    public var id: UUID
    public var conversationId: UUID
    public var role: MessageRole
    public var text: String
    public var status: MessageStatus
    public var error: String?
    public var createdAt: Date
    public var updatedAt: Date
    public var kind: MessageKind = .text
    public var payload: String?
    public var proposalState: ProposalState?
    public var expenseId: UUID?
    public var agentRunId: UUID?
    public var agentMessageId: String?
    public var targetLedgerId: UUID?

    public static func databaseUUIDEncodingStrategy(for column: String) -> DatabaseUUIDEncodingStrategy { .uppercaseString }
}

extension LedgerStore {
    public func openConversation(ledgerId: UUID) throws -> Conversation {
        try openConversation(scope: .ledger(ledgerId))
    }

    public func openConversation(scope: ConversationScope) throws -> Conversation {
        try writer.write { try Self.openConversation($0, scope: scope) }
    }

    static func openConversation(_ db: Database, scope: ConversationScope, reference: (id: UUID, until: Date)? = nil) throws -> Conversation {
        let existing = switch scope {
        case .home: try Conversation.filter(Column("scope") == ConversationKind.home.rawValue).fetchOne(db)
        case .ledger(let id): try Conversation.filter(Column("scope") == ConversationKind.ledger.rawValue && Column("ledgerId") == id.uuidString).fetchOne(db)
        }
        if let existing { return existing }
        let now = Date()
        var conversation = Conversation(id: UUID(), createdAt: now, updatedAt: now)
        switch scope {
        case .home: conversation.scope = .home
        case .ledger(let id): conversation.ledgerId = id
        }
        conversation.referenceConversationId = reference?.id
        conversation.referenceUntil = reference?.until
        try conversation.insert(db)
        return conversation
    }

    public func referenceExcerpt(conversationId: UUID, until: Date) throws -> String? {
        let messages = try writer.read { db in
            try Message.filter(Column("conversationId") == conversationId.uuidString && Column("status") == MessageStatus.complete.rawValue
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

    public func appendUserTurn(conversationId: UUID, text: String) throws -> (user: Message, assistant: Message) {
        let now = Date()
        let user = Message(id: UUID(), conversationId: conversationId, role: .user, text: text, status: .complete, createdAt: now, updatedAt: now)
        let assistant = Message(id: UUID(), conversationId: conversationId, role: .assistant, text: "", status: .streaming, createdAt: now.addingTimeInterval(0.001), updatedAt: now)
        try writer.write { db in
            try user.insert(db)
            try assistant.insert(db)
            try db.execute(sql: "UPDATE conversation SET updatedAt = ? WHERE id = ?", arguments: [now, conversationId.uuidString])
        }
        return (user, assistant)
    }

    public func restartAssistantTurn(messageId: UUID) throws {
        try writer.write { db in
            try db.execute(sql: "UPDATE message SET text = '', status = 'streaming', error = NULL, updatedAt = ? WHERE id = ?", arguments: [Date(), messageId.uuidString])
        }
    }

    public func updateAssistantTurn(messageId: UUID, text: String, status: MessageStatus, error: String? = nil) throws {
        try writer.write { db in
            try db.execute(sql: "UPDATE message SET text = ?, status = ?, error = ?, updatedAt = ? WHERE id = ?", arguments: [text, status.rawValue, error, Date(), messageId.uuidString])
        }
    }

    public func appendProposal(conversationId: UUID, payload: String) throws {
        let now = Date()
        let proposal = Message(
            id: UUID(), conversationId: conversationId, role: .assistant, text: "", status: .complete,
            createdAt: now, updatedAt: now, kind: .proposal, payload: payload, proposalState: .pending
        )
        try writer.write { try proposal.insert($0) }
    }

    public func discardEmptyTurn(messageId: UUID) throws {
        try writer.write { db in
            try db.execute(sql: "DELETE FROM message WHERE id = ? AND kind = 'text' AND text = ''", arguments: [messageId.uuidString])
        }
    }

    @discardableResult
    public func acceptProposal(messageId: UUID, ledgerId: UUID, timeZone: TimeZone = .current, place: Candidate? = nil) throws -> Expense {
        try syncWrite { db in
            guard let message = try Message.fetchOne(db, key: messageId.uuidString), message.kind == .proposal,
                  message.proposalState == .pending, let payload = message.payload,
                  let conversation = try Conversation.fetchOne(db, key: message.conversationId.uuidString) else { throw ProposalError.notPending }
            switch conversation.scope {
            case .ledger: guard conversation.ledgerId == ledgerId else { throw ProposalError.notPending }
            case .home:
                guard message.targetLedgerId == ledgerId else { throw ProposalError.notPending }
                try Self.requireActiveLedger(db, ledgerId)
            }
            let receipt = try Receipt.fetchOne(db, sql: "SELECT receipt.* FROM receipt JOIN receiptInput i ON i.receiptId = receipt.id JOIN agentRun r ON r.userMessageId = i.messageId WHERE r.id = ?", arguments: [message.agentRunId?.uuidString])
            if let receipt, receipt.expenseId != nil { throw ProposalError.notPending }
            let participants = try Participant
                .filter(Column("ledgerId") == ledgerId.uuidString && Column("deletedAt") == nil)
                .order(Column("createdAt"))
                .fetchAll(db)
                .map { (id: $0.id, name: $0.name) }
            let proposal = try ExpenseProposal.decode(payload)
            let draft = try proposal.draft(ledgerId: ledgerId, participants: participants, now: message.createdAt, timeZone: timeZone)
            var expense = try Self.insertExpense(db, draft, actorId: actorId)
            if let place {
                let placeRow = try Self.upsertPlace(db, ledgerId: ledgerId, candidate: place)
                try db.execute(sql: "UPDATE expense SET placeId = ? WHERE id = ?", arguments: [placeRow.id.uuidString, expense.id.uuidString])
                expense.placeId = placeRow.id
            } else if let hint = proposal.place {
                let json = String(data: try JSONEncoder().encode(hint), encoding: .utf8)
                try db.execute(sql: "UPDATE expense SET placeQuery = ? WHERE id = ?", arguments: [json, expense.id.uuidString])
                expense.placeQuery = json
            }
            try db.execute(
                sql: "UPDATE message SET proposalState = 'accepted', expenseId = ?, updatedAt = ? WHERE id = ?",
                arguments: [expense.id.uuidString, Date(), messageId.uuidString]
            )
            if let receipt {
                try db.execute(sql: "UPDATE receipt SET expenseId = ? WHERE id = ?", arguments: [expense.id.uuidString, receipt.id.uuidString])
                try SyncLog.touch(db, .receipt, receipt.id)
            }
            return expense
        }
    }

    public func setProposalTarget(messageId: UUID, ledgerId: UUID) throws {
        try writer.write { db in
            guard let message = try Message.fetchOne(db, key: messageId.uuidString), message.kind == .proposal, message.proposalState == .pending,
                  let conversation = try Conversation.fetchOne(db, key: message.conversationId.uuidString), conversation.scope == .home
            else { throw ProposalError.notPending }
            try Self.requireActiveLedger(db, ledgerId)
            try db.execute(sql: "UPDATE message SET targetLedgerId = ?, updatedAt = ? WHERE id = ?", arguments: [ledgerId.uuidString, Date(), messageId.uuidString])
        }
    }

    @discardableResult
    public func acceptLedgerProposal(messageId: UUID, myName: String? = nil) throws -> Ledger {
        try syncWrite { db in
            guard let message = try Message.fetchOne(db, key: messageId.uuidString), message.kind == .ledgerProposal,
                  message.proposalState == .pending, let payload = message.payload,
                  let conversation = try Conversation.fetchOne(db, key: message.conversationId.uuidString), conversation.scope == .home
            else { throw ProposalError.notPending }
            let proposal = try LedgerProposal.decode(payload)
            let (ledger, _) = try Self.insertLedger(db, actorId: actorId, name: proposal.name, type: "trip", currency: proposal.currency,
                                                    settlementCurrency: proposal.settlementCurrency, note: proposal.note,
                                                    startsOn: proposal.startsOn, endsOn: proposal.endsOn, members: proposal.members,
                                                    myName: myName ?? (try Profile.fetchOne(db, key: actorId.uuidString) == nil ? proposal.myName : nil))
            let now = Date()
            _ = try Self.openConversation(db, scope: .ledger(ledger.id), reference: (conversation.id, now))
            try db.execute(sql: "UPDATE message SET proposalState = 'accepted', targetLedgerId = ?, updatedAt = ? WHERE id = ?",
                           arguments: [ledger.id.uuidString, now, messageId.uuidString])
            return ledger
        }
    }

    static func resolveLedger(_ db: Database, named name: String) throws -> UUID {
        let key = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let matches = try Ledger.filter(Column("deletedAt") == nil && Column("archivedAt") == nil).fetchAll(db)
            .filter { $0.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == key }
        guard let first = matches.first else { throw ProposalError.unknownLedger(name) }
        guard matches.count == 1 else { throw ProposalError.ambiguousLedger(name) }
        return first.id
    }

    static func requireActiveLedger(_ db: Database, _ id: UUID) throws {
        guard let ledger = try Ledger.fetchOne(db, key: id.uuidString), ledger.deletedAt == nil, ledger.archivedAt == nil else {
            throw ProposalError.ledgerUnavailable
        }
    }

    public func acceptRepayment(messageId: UUID, ledgerId: UUID) throws {
        try syncWrite { db in
            guard let message = try Message.fetchOne(db, key: messageId.uuidString), message.kind == .repayment,
                  message.proposalState == .pending, let payload = message.payload,
                  let conversation = try Conversation.fetchOne(db, key: message.conversationId.uuidString),
                  conversation.ledgerId == ledgerId else { throw ProposalError.notPending }
            let participants = try Participant.filter(Column("ledgerId") == ledgerId.uuidString && Column("deletedAt") == nil).fetchAll(db)
            let resolved = try RepaymentProposal.decode(payload).resolve(participants: participants.map { ($0.id, $0.name) })
            try Self.insertTransfer(db, ledgerId: ledgerId, from: resolved.from, to: resolved.to, amount: resolved.amount,
                                    occurredAt: message.createdAt, note: resolved.note, actorId: actorId)
            try db.execute(sql: "UPDATE message SET proposalState = 'accepted', updatedAt = ? WHERE id = ?", arguments: [Date(), messageId.uuidString])
        }
    }

    public func dismissProposal(messageId: UUID) throws {
        try writer.write { db in
            try db.execute(
                sql: "UPDATE message SET proposalState = 'dismissed', updatedAt = ? WHERE id = ? AND proposalState = 'pending'",
                arguments: [Date(), messageId.uuidString]
            )
        }
    }

    public func observeMessages(conversationId: UUID) -> ValueObservation<ValueReducers.Fetch<[Message]>> {
        ValueObservation.tracking { db in
            try Message.filter(Column("conversationId") == conversationId.uuidString).order(Column("createdAt")).fetchAll(db)
        }
    }

    static func failInterruptedStreams(_ db: Database) throws {
        try db.execute(sql: "UPDATE message SET status = 'failed', error = 'interrupted', updatedAt = ? WHERE status = 'streaming'", arguments: [Date()])
        try interruptRunningAgents(db)
    }
}
