import Foundation
import GRDB
import LedgerDomain

public enum ConversationKind: String, Sendable, Codable {
    case home, ledger
}

public enum ConversationSource: String, Sendable, Codable {
    case local, cloud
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
    public var source: ConversationSource = .local
}

public enum MessageRole: String, Sendable, Codable {
    case user, assistant
}

public enum MessageStatus: String, Sendable, Codable {
    case streaming, complete, failed
}

// Decoded strictly: the relay keeps kinds a device does not list in its hello (SyncOutbound.hello) away from it.
public enum MessageKind: String, Sendable, Codable, CaseIterable {
    case executionLocation, text, proposal, expenseChanges, repayment, ledgerProposal, planProposal, planChanges, booking, compaction, memoryUsed, memoryWritten, nearbyResult, weatherNotice
    // A pick card from an ask_* tool; proposalState pending until the next user message accepts or dismisses it.
    case choice
    // A propose_backfill card: footprint stays with no spend yet, filled in by the user.
    case expenseBackfill
    // An open_screen card: a button to a screen in the app. Nothing to confirm, so it has no proposal state.
    case openScreen
    // A propose_settings_change card: app settings the user applies with one tap. The app writes them; the message only records the answer.
    case settingsChange
    // A propose_import card: an attached file's rows as expenses and plans, written in one transaction (acceptImport).
    case importProposal
    // A feedback card: a problem report the user sends to the developers with one tap. Pending until sent; the message records the answer.
    case feedback
    // A propose_action card: one app action (export, a link, mark done, reopen) run by the app on the tap; the message records the answer.
    case actionProposal
    // A show_card card: the assistant's TSX program, its data and last tree (UICardPayload). Pending while it can be used, accepted once
    // submitted, dismissed when the chat moves on; only the device that made it runs it.
    case uiCard
    // tools.run with a direct operation the app already ran (OperationDonePayload): pending while the user can undo it, accepted once the next
    // user message settles it, dismissed when undone.
    case operationDone
    // tools.run with a confirm operation that has no card of its own: a generic card the app runs on the tap; pending until confirmed or dismissed.
    case operationProposal
}

public enum ProposalState: String, Sendable, Codable {
    case pending, accepted, dismissed
    // Only on the in-memory card drawn while the model is still writing the tool call; never stored.
    case drafting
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
    // JSON object, path in the card → ResolvedPlace; see resolvedPlace(_:).
    public var resolvedPlaces: String?

    public static let draftId = EntityID(rawValue: 2)

    public func resolvedPlace(_ path: String) -> ResolvedPlace? {
        guard let resolvedPlaces, let all = try? JSONDecoder().decode([String: ResolvedPlace].self, from: Data(resolvedPlaces.utf8)) else { return nil }
        return all[path].flatMap { $0.isValid ? $0 : nil }
    }

    public static func draft(conversationId: EntityID, kind: MessageKind, payload: String?, targetLedgerId: EntityID?) -> Message {
        let now = Date()
        return Message(id: draftId, conversationId: conversationId, role: .assistant, text: "", status: .streaming,
                       createdAt: now, updatedAt: now, kind: kind, payload: payload, proposalState: .drafting, targetLedgerId: targetLedgerId)
    }
}

extension LedgerStore {
    public func openConversation(ledgerId: EntityID) throws -> Conversation {
        try openConversation(scope: .ledger(ledgerId))
    }

    public func openConversation(scope: ConversationScope) throws -> Conversation {
        try writer.write { try Self.openConversation($0, scope: scope) }
    }

    static func openConversation(_ db: Database, scope: ConversationScope, source: ConversationSource = .local,
                                 reference: (id: EntityID, until: Date)? = nil) throws -> Conversation {
        if let existing = try findConversation(db, scope: scope, source: source) { return existing }
        let now = Date()
        var conversation = Conversation(id: EntityID(), createdAt: now, updatedAt: now, source: source)
        switch scope {
        case .home: conversation.scope = .home
        case .ledger(let id): conversation.ledgerId = id
        }
        conversation.referenceConversationId = reference?.id
        conversation.referenceUntil = reference?.until
        try conversation.insert(db)
        return conversation
    }

    public func appendUserTurn(conversationId: EntityID, text: String, places: [Candidate] = [], sources: [SharedSource] = [],
                               answer: ChoiceAnswer? = nil) throws -> (user: Message, assistant: Message) {
        let now = Date()
        let user = Message(id: EntityID(), conversationId: conversationId, role: .user, text: text, status: .complete, createdAt: now, updatedAt: now,
                           payload: try MessageAttachments(places: places, sources: sources, answer: answer).payload)
        let assistant = Message(id: EntityID(), conversationId: conversationId, role: .assistant, text: "", status: .streaming, createdAt: now.addingTimeInterval(0.001), updatedAt: now)
        try writer.write { db in
            try Self.settleChoices(db, conversationId, answer: answer)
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

    @discardableResult
    public func appendProposal(conversationId: EntityID, payload: String, kind: MessageKind = .proposal) throws -> EntityID {
        let now = Date()
        let proposal = Message(
            id: EntityID(), conversationId: conversationId, role: .assistant, text: "", status: .complete,
            createdAt: now, updatedAt: now, kind: kind, payload: payload, proposalState: .pending
        )
        try writer.write { try proposal.insert($0) }
        return proposal.id
    }

    public func discardEmptyTurn(messageId: EntityID) throws {
        try writer.write { db in
            try db.execute(sql: "DELETE FROM message WHERE id = ? AND kind = 'text' AND text = ''", arguments: [messageId.description])
        }
    }

    @discardableResult
    public func acceptProposal(messageId: EntityID, ledgerId: EntityID, timeZone: TimeZone = .current, place: Candidate? = nil,
                               plan: ProposalPlanChoice? = nil) throws -> Expense {
        try syncWrite { db in
            guard let message = try Message.fetchOne(db, key: messageId.description), message.kind == .proposal,
                  message.proposalState == .pending, let payload = message.payload,
                  let conversation = try Conversation.fetchOne(db, key: message.conversationId.description) else { throw ProposalError.notPending(.proposalCard) }
            switch conversation.scope {
            case .ledger: guard conversation.ledgerId == ledgerId else { throw ProposalError.notPending(.proposalLedger) }
            case .home:
                guard message.targetLedgerId == ledgerId else { throw ProposalError.notPending(.proposalTarget) }
                try Self.requireActiveLedger(db, ledgerId)
            }
            let expense = try insertAcceptedExpense(db, payload: payload, createdAt: message.createdAt, ledgerId: ledgerId, timeZone: timeZone,
                                                    place: place, plan: plan)
            try db.execute(
                sql: "UPDATE message SET proposalState = 'accepted', expenseId = ?, updatedAt = ? WHERE id = ?",
                arguments: [expense.id.description, Date(), messageId.description]
            )
            return expense
        }
    }

    func insertAcceptedExpense(_ db: Database, payload: String, createdAt: Date, ledgerId: EntityID, timeZone: TimeZone, place: Candidate?,
                               plan: ProposalPlanChoice?, ids: CardIDs = .fresh) throws -> Expense {
        let proposal = try ExpenseProposal.decode(payload)
        let planId = switch plan {
        case .plan(let id): (try? Self.validatePlan(db, id, ledgerId: ledgerId)) == nil ? nil : id
        case .declined: nil as EntityID?
        case nil: proposal.matchPlan(in: try Self.fetchPlans(db, ledgerId: ledgerId))?.id
        }
        return try insertProposalExpense(db, proposal: proposal, now: createdAt, ledgerId: ledgerId, planId: planId, timeZone: timeZone, place: place,
                                         ids: ids, slot: 0)
    }

    func insertProposalExpense(_ db: Database, proposal: ExpenseProposal, now: Date, ledgerId: EntityID, planId: EntityID?,
                               receipt: Receipt? = nil, timeZone: TimeZone, place: Candidate? = nil, ids: CardIDs = .fresh, slot: Int = 0) throws -> Expense {
        let participants = try Participant
            .filter(Column("ledgerId") == ledgerId.description && Column("deletedAt") == nil)
            .order(Column("createdAt"))
            .fetchAll(db)
        var draft = ids.guests(in: try proposal.draft(ledgerId: ledgerId, participants: participants, now: now, timeZone: timeZone))
        draft.planId = planId
        if proposal.fromPoll != nil, let place { draft.merchant = place.name }
        return try insertReceiptExpense(db, draft, receipt: receipt, place: place, hint: proposal.place, id: ids.id(slot))
    }

    func insertReceiptExpense(_ db: Database, _ draft: ExpenseDraft, receipt: Receipt?, place: Candidate? = nil, hint: PlaceHint? = nil,
                              id: EntityID = EntityID()) throws -> Expense {
        var expense = try Self.insertExpense(db, draft, actorId: actorId, id: id)
        if let place {
            let placeRow = try Self.upsertPlace(db, ledgerId: draft.ledgerId, candidate: place)
            try db.execute(sql: "UPDATE expense SET placeId = ? WHERE id = ?", arguments: [placeRow.id.description, expense.id.description])
            expense.placeId = placeRow.id
        } else if let hint {
            let json = String(data: try JSONEncoder().encode(hint), encoding: .utf8)
            try db.execute(sql: "UPDATE expense SET placeQuery = ? WHERE id = ?", arguments: [json, expense.id.description])
            expense.placeQuery = json
        }
        if let receipt {
            try db.execute(sql: "UPDATE receipt SET expenseId = ? WHERE id = ?", arguments: [expense.id.description, receipt.id.description])
            try db.execute(sql: "DELETE FROM receiptReading WHERE receiptId = ?", arguments: [receipt.id])
            try SyncLog.touch(db, .receipt, receipt.id)
        }
        return expense
    }

    @discardableResult
    public func saveReceiptExpense(_ draft: ExpenseDraft, receiptId: EntityID, place: PlaceHint? = nil) throws -> Expense {
        try syncWrite { db in
            guard let receipt = try Receipt.fetchOne(db, key: receiptId.description), receipt.isUnprocessed,
                  receipt.ledgerId == draft.ledgerId else { throw ProposalError.notPending(.receiptProcessed) }
            let hint = try place ?? Self.receiptReading(db, receiptId: receiptId)?.draft.flatMap { try? ExpenseProposal.decode($0).place }
            return try insertReceiptExpense(db, draft, receipt: receipt, hint: hint)
        }
    }

    @discardableResult
    public func acceptReceiptReading(receiptId: EntityID, timeZone: TimeZone = .current, place: Candidate? = nil,
                                     plan: ProposalPlanChoice? = nil) throws -> Expense {
        try syncWrite { db in
            guard let receipt = try Receipt.fetchOne(db, key: receiptId.description), receipt.isUnprocessed,
                  let reading = try Self.receiptReading(db, receiptId: receiptId), reading.status == .ready,
                  let payload = reading.draft else { throw ProposalError.notPending(.receiptReadingNotReady) }
            let proposal = try ExpenseProposal.decode(payload)
            let planId = switch plan {
            case .plan(let id): (try? Self.validatePlan(db, id, ledgerId: receipt.ledgerId)) == nil ? nil : id
            case .declined: nil as EntityID?
            case nil: proposal.matchPlan(in: try Self.fetchPlans(db, ledgerId: receipt.ledgerId))?.id
            }
            return try insertProposalExpense(db, proposal: proposal, now: reading.updatedAt, ledgerId: receipt.ledgerId, planId: planId,
                                             receipt: receipt, timeZone: timeZone, place: place)
        }
    }

    public func setProposalTarget(messageId: EntityID, ledgerId: EntityID) throws {
        try writer.write { db in
            guard let message = try Message.fetchOne(db, key: messageId.description), message.kind == .proposal, message.proposalState == .pending,
                  let conversation = try Conversation.fetchOne(db, key: message.conversationId.description), conversation.scope == .home
            else { throw ProposalError.notPending(.targetCard) }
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
            else { throw ProposalError.notPending(.ledgerProposalCard) }
            let proposal = try LedgerProposal.decode(payload)
            let (ledger, _) = try Self.insertLedger(db, actorId: actorId, name: proposal.name, type: proposal.cover ?? "trip", currency: proposal.currency,
                                                    settlementCurrency: proposal.settlementCurrency, note: proposal.note,
                                                    startsOn: proposal.startsOn, endsOn: proposal.endsOn, members: proposal.members,
                                                    myName: myName ?? (try Profile.fetchOne(db, key: actorId.description) == nil ? proposal.myName : nil),
                                                    timeZone: proposal.timeZone)
            for stay in proposal.stays ?? [] {
                try Self.insertPlan(db, PlanDraft(ledgerId: ledger.id, kind: .lodging, title: stay.area, startDate: stay.checkIn, endDate: stay.checkOut),
                                    actorId: actorId)
            }
            let now = Date()
            _ = try Self.openConversation(db, scope: .ledger(ledger.id), source: conversation.source, reference: (conversation.id, now))
            try db.execute(sql: "UPDATE message SET proposalState = 'accepted', targetLedgerId = ?, updatedAt = ? WHERE id = ?",
                           arguments: [ledger.id.description, now, messageId.description])
            return ledger
        }
    }

    static func requireActiveLedger(_ db: Database, _ id: EntityID) throws {
        guard let ledger = try Ledger.fetchOne(db, key: id.description), ledger.deletedAt == nil, ledger.archivedAt == nil else {
            throw ProposalError.ledgerUnavailable(.inactiveLedger)
        }
    }

    public func acceptRepayment(messageId: EntityID, ledgerId: EntityID) throws {
        try syncWrite { db in
            guard let message = try Message.fetchOne(db, key: messageId.description), message.kind == .repayment,
                  message.proposalState == .pending, let payload = message.payload,
                  let conversation = try Conversation.fetchOne(db, key: message.conversationId.description),
                  conversation.ledgerId == ledgerId else { throw ProposalError.notPending(.repaymentCard) }
            try insertAcceptedRepayment(db, payload: payload, createdAt: message.createdAt, ledgerId: ledgerId)
            try db.execute(sql: "UPDATE message SET proposalState = 'accepted', updatedAt = ? WHERE id = ?", arguments: [Date(), messageId.description])
        }
    }

    func insertAcceptedRepayment(_ db: Database, payload: String, createdAt: Date, ledgerId: EntityID, ids: CardIDs = .fresh) throws {
        let participants = try Participant.filter(Column("ledgerId") == ledgerId.description && Column("deletedAt") == nil).fetchAll(db)
        let resolved = try RepaymentProposal.decode(payload).resolve(participants: participants.map { ($0.id, $0.name) })
        try Self.insertTransfer(db, ledgerId: ledgerId, from: resolved.from, to: resolved.to, amount: resolved.amount,
                                occurredAt: createdAt, note: resolved.note, actorId: actorId, id: ids.id(0))
    }

    public func acceptPlans(messageId: EntityID, ledgerId: EntityID, selected: [Int]) throws -> [Plan] {
        try syncWrite { db in
            guard let message = try Message.fetchOne(db, key: messageId.description), message.kind == .planProposal,
                  message.proposalState == .pending, let payload = message.payload,
                  let conversation = try Conversation.fetchOne(db, key: message.conversationId.description),
                  conversation.ledgerId == ledgerId else { throw ProposalError.notPending(.plansCard) }
            let plans = try insertAcceptedPlans(db, payload: payload, ledgerId: ledgerId, selected: selected)
            try db.execute(sql: "UPDATE message SET proposalState = 'accepted', updatedAt = ? WHERE id = ?", arguments: [Date(), messageId.description])
            return plans
        }
    }

    func insertAcceptedPlans(_ db: Database, payload: String, ledgerId: EntityID, selected: [Int], ids: CardIDs = .fresh) throws -> [Plan] {
        let items = try PlanProposal.decode(payload).plans
        return try Set(selected).sorted().filter(items.indices.contains).map {
            try Self.insertPlan(db, items[$0].draft(ledgerId: ledgerId), actorId: actorId, id: ids.id($0))
        }
    }

    // The app has written the card's settings; this records the answer. A card that is not pending was answered already.
    public func acceptSettingsChange(messageId: EntityID) throws {
        try writer.write { db in
            try db.execute(sql: "UPDATE message SET proposalState = 'accepted', updatedAt = ? WHERE id = ? AND kind = 'settingsChange' AND proposalState = 'pending'",
                           arguments: [Date(), messageId.description])
            guard db.changesCount == 1 else { throw ProposalError.notPending(.settingsChangeCard) }
        }
    }

    // The report reached the server; this records it. A card that is not pending was sent or dismissed already.
    public func markFeedbackSent(messageId: EntityID) throws {
        try writer.write { db in
            try db.execute(sql: "UPDATE message SET proposalState = 'accepted', updatedAt = ? WHERE id = ? AND kind = 'feedback' AND proposalState = 'pending'",
                           arguments: [Date(), messageId.description])
            guard db.changesCount == 1 else { throw ProposalError.notPending(.feedbackCard) }
        }
    }

    // The app has run the card's action. A repeatable action (export, a link) may run again from an answered card, and a
    // card dismissed while its action was starting stays dismissed, so only a pending card changes state.
    public func acceptAction(messageId: EntityID) throws {
        try writer.write { db in
            guard let message = try Message.fetchOne(db, key: messageId.description), message.kind == .actionProposal else {
                throw ProposalError.malformed(.actionCard)
            }
            guard message.proposalState == .pending else { return }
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

    static func findConversation(_ db: Database, scope: ConversationScope, source: ConversationSource) throws -> Conversation? {
        let request = Conversation.filter(Column("source") == source.rawValue)
        return switch scope {
        case .home: try request.filter(Column("scope") == ConversationKind.home.rawValue).fetchOne(db)
        case .ledger(let id): try request.filter(Column("scope") == ConversationKind.ledger.rawValue && Column("ledgerId") == id.description).fetchOne(db)
        }
    }

    static func failInterruptedStreams(_ db: Database) throws {
        try db.execute(sql: "UPDATE message SET status = 'failed', error = 'interrupted', updatedAt = ? WHERE status = 'streaming' AND conversationId IN (SELECT id FROM conversation WHERE source = 'local')", arguments: [Date()])
        try interruptRunningAgents(db)
        try interruptReceiptReadings(db)
    }
}
