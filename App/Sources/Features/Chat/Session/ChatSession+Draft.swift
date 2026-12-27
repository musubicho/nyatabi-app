import Foundation
import GRDB
import LedgerDomain
import LedgerPersistence

extension ChatSession {
    // A call the model starts writing names its tool (payload nil): the status says what it prepares. The card opens only with a
    // frame that has what it leads with (the harness holds back thinner ones), so it never opens blank.
    func showDraft(tool: String, payload: String?) {
        draftTool = tool
        holdsNearbyDraft = false
        if let payload, let kind = Self.cardKind(tool) {
            let message = Message.draft(conversationId: conversation.id, kind: kind, payload: payload, targetLedgerId: scope.ledger?.id ?? homeTarget(kind, payload))
            // A half-written name or amount can't be drawn yet; keep the last frame that could.
            if message.payload != draftCard?.payload, renders(message) { draftCard = message }
        }
        onStreamingStateChange?()
    }

    func handOffDraft() {
        draftTool = nil
        draftCard = nil
        holdsNearbyDraft = false
    }

    func clearDraft() {
        draftTool = nil
        draftCard = nil
        holdsNearbyDraft = false
        onStreamingStateChange?()
    }

    // The nearby card is stored when the search returns but shown only under the finished reply, so its draft stays until that hand-off.
    // A run that ends without a card gets no hand-off; the draft then clears once the final message update has had time to land.
    func endDraft() {
        guard draftCard?.kind == .nearbyResult else { return clearDraft() }
        holdsNearbyDraft = true
        onStreamingStateChange?()
        guard !isStreaming else { return }
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(500))
            guard let self, holdsNearbyDraft, !isStreaming else { return }
            clearDraft()
        }
    }

    // A home expense card names its ledger; its draft draws against that ledger once the name matches exactly one ongoing one,
    // as the harness resolves it.
    private func homeTarget(_ kind: MessageKind, _ payload: String) -> EntityID? {
        guard kind == .proposal,
              let ledgers = try? store.writer.read({ try Ledger.filter(Column("deletedAt") == nil && Column("archivedAt") == nil).fetchAll($0) }) else { return nil }
        return Self.homeTarget(payload: payload, ongoing: ledgers)
    }

    static func homeTarget(payload: String, ongoing ledgers: [Ledger]) -> EntityID? {
        guard let name = ((try? JSONSerialization.jsonObject(with: Data(payload.utf8))) as? [String: Any])?["ledger"] as? String else { return nil }
        let key = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let matches = ledgers.filter { $0.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == key }
        return !key.isEmpty && matches.count == 1 ? matches[0].id : nil
    }

    static func cardKind(_ tool: String) -> MessageKind? {
        switch tool {
        case "propose_expense": .proposal
        case "propose_expense_changes": .expenseChanges
        case "propose_repayment": .repayment
        case "propose_ledger": .ledgerProposal
        case "propose_plans": .planProposal
        case "propose_plan_changes": .planChanges
        case "propose_booking": .booking
        case "search_nearby_places": .nearbyResult
        default: nil
        }
    }

    private func renders(_ message: Message) -> Bool {
        let payload = message.payload ?? ""
        switch message.kind {
        case .planProposal: return (try? PlanProposal.decode(payload)) != nil
        case .planChanges: return (try? PlanChangeProposal.decode(payload)) != nil
        case .ledgerProposal: return (try? LedgerProposal.decode(payload)) != nil
        case .nearbyResult: return NearbyCard.draftCost(payload) != nil
        case .repayment:
            guard let ledger = targetLedger(for: message), let participants = try? store.participants(ledgerId: ledger.id) else { return false }
            return (try? RepaymentProposal.decode(payload).resolve(participants: participants.map { ($0.id, $0.name) })) != nil
        case .booking:
            guard let proposal = try? BookingProposal.decode(payload) else { return false }
            guard let payment = proposal.payment else { return true }
            guard let ledger = targetLedger(for: message), let json = try? JSONEncoder().encode(payment) else { return false }
            return (try? ProposalPreview.make(payload: String(decoding: json, as: UTF8.self), createdAt: message.createdAt, ledger: ledger, store: store).get()) != nil
        case .proposal:
            guard let ledger = targetLedger(for: message) else { return false }
            return (try? ProposalPreview.make(payload: payload, createdAt: message.createdAt, ledger: ledger, store: store, drafting: true).get()) != nil
        default:
            return false
        }
    }
}
