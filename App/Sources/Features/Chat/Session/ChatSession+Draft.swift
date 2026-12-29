import Foundation
import GRDB
import LedgerDomain
import LedgerPersistence

extension ChatSession {
    // The first card is drawn by the status row the bubble morphs into; each later one by a row of its own, under it.
    var draftCard: Message? { drafts.min { $0.key < $1.key }?.value }
    var queuedDrafts: [Message] { drafts.sorted { $0.key < $1.key }.dropFirst().map(\.value) }

    // Each place keeps one id, so a card's row stays the same row while it streams.
    static func draftId(at index: Int) -> EntityID {
        index == 0 ? Message.draftId : EntityID(rawValue: -Int64(index))
    }

    func apply(_ update: ToolDraftUpdate) {
        switch update {
        case .show(let tool, let payload, let index): showDraft(tool: tool, payload: payload, index: index)
        case .drop(let index):
            drafts[index] = nil
            onStreamingStateChange?()
        case .end: endDraft()
        }
    }

    // A call the model starts writing names its tool (payload nil): the status says what it prepares. A card opens only with a
    // frame that has what it leads with (the harness holds back thinner ones), so it never opens blank. A script that creates
    // several cards draws each at its place among them.
    func showDraft(tool: String, payload: String?, index: Int = 0) {
        draftTool = tool
        holdsNearbyDraft = false
        if let payload, tool == "show_card" {
            showCardDraft(payload, index: index)
        } else if let payload, let kind = Self.cardKind(tool) {
            var message = Message.draft(conversationId: conversation.id, kind: kind, payload: payload, targetLedgerId: scope.ledger?.id ?? homeTarget(kind, payload))
            message.id = Self.draftId(at: index)
            // A half-written name or amount can't be drawn yet; keep the last frame that could.
            if message.payload != drafts[index]?.payload, renders(message) { drafts[index] = message }
        }
        onStreamingStateChange?()
    }

    // A show_card frame is the half-written card compiled; it is drawn once its program renders with placeholder data.
    private func showCardDraft(_ payload: String, index: Int) {
        guard let draft = try? JSONDecoder().decode(UICardDrafts.Draft.self, from: Data(payload.utf8)) else { return }
        Task { [weak self] in
            guard let self, let card = await cardDrafts.render(draft, index: index), draftTool == "show_card" else { return }
            var message = Message.draft(conversationId: conversation.id, kind: .uiCard, payload: card, targetLedgerId: nil)
            message.id = Self.draftId(at: index)
            drafts[index] = message
            onStreamingStateChange?()
        }
    }

    // The stored card took over this draft; the next card, if any, now leads.
    func handOffDraft(_ id: EntityID) {
        guard let index = drafts.first(where: { $0.value.id == id })?.key else { return }
        drafts[index] = nil
        if drafts.isEmpty { draftTool = nil }
        holdsNearbyDraft = false
    }

    func clearDraft() {
        draftTool = nil
        drafts = [:]
        cardDrafts.reset()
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
