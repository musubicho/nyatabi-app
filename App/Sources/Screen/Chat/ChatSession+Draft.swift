import Foundation
import LedgerDomain
import LedgerPersistence

extension ChatSession {
    func showDraft(tool: String, payload: String?) {
        draftTool = tool
        guard let kind = Self.cardKind(tool) else { return }
        if let payload {
            let message = Message.draft(conversationId: conversation.id, kind: kind, payload: payload, targetLedgerId: scope.ledger?.id)
            // A half-written name or amount can't be drawn yet; keep the last frame that could.
            if message.payload != draftCard?.payload, renders(message) { draftCard = message }
        } else if draftCard == nil {
            draftCard = Message.draft(conversationId: conversation.id, kind: kind, payload: nil, targetLedgerId: scope.ledger?.id)
        }
        onStreamingStateChange?()
    }

    func handOffDraft() {
        draftTool = nil
        draftCard = nil
    }

    func clearDraft() {
        draftTool = nil
        draftCard = nil
        onStreamingStateChange?()
    }

    static func cardKind(_ tool: String) -> MessageKind? {
        switch tool {
        case "propose_expense": .proposal
        case "propose_repayment": .repayment
        case "propose_ledger": .ledgerProposal
        case "propose_plans": .planProposal
        case "propose_plan_changes": .planChanges
        case "propose_booking": .booking
        default: nil
        }
    }

    private func renders(_ message: Message) -> Bool {
        let payload = message.payload ?? ""
        switch message.kind {
        case .planProposal: return (try? PlanProposal.decode(payload)) != nil
        case .planChanges: return (try? PlanChangeProposal.decode(payload)) != nil
        case .ledgerProposal: return (try? LedgerProposal.decode(payload)) != nil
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
