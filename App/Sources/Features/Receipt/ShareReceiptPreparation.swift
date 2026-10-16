import AgentClient
import Foundation
import LedgerDomain
import LedgerPersistence

@MainActor
enum ShareReceiptPreparation {
    static func refresh() {
        ShareCredentials.clear()
        guard !AppServices.isRestoring, !AppServices.needsDataRecovery else { return }
        let store = AppServices.store
        for saved in ShareInbox.readLedgers()?.ledgers ?? [] {
            guard let file = ShareReceiptContext.file(saved.id) else { continue }
            do {
                guard !LedgerLockPreferences.ids.contains(saved.id), let id = EntityID(saved.id),
                      let ledger = try store.writer.read({ try Ledger.fetchOne($0, key: id.description) }),
                      ledger.deletedAt == nil, ledger.archivedAt == nil,
                      try !store.writer.read({ try LedgerStore.isLedgerReadOnly($0, ledgerId: id) }),
                      let facts = try store.harnessLedgerFacts(ledgerId: saved.id) else { throw ProposalError.ledgerUnavailable(.shareReceiptLedger) }
                let context = try ShareReceiptContext(actorId: store.actorId, ledger: ledger, participants: store.participants(ledgerId: id),
                                                       rates: store.writer.read { try LedgerStore.fetchRates($0, ledgerId: id) },
                                                       facts: JSONSerialization.data(withJSONObject: facts),
                                                       plans: store.writer.read { try LedgerStore.fetchPlans($0, ledgerId: id) })
                try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                try JSONEncoder().encode(context).write(to: file, options: [.atomic, .completeFileProtection])
            } catch { try? FileManager.default.removeItem(at: file) }
        }
        guard AISource.unavailableReason == nil, AIPrivacy.shared.canPrepareReceiptSharing else { return }
        var credentials = ShareCredentials(actorId: store.actorId, source: AISource.current.rawValue, relayURL: AppServices.relayBaseURL, token: "")
        switch AISource.current {
        case .cloud:
            guard let token = AISource.sessionToken else { return }
            credentials.token = token
        case .local:
            guard AIPrivacy.shared.isAuthorized else { return }
            let settings = AgentSettings.load()
            credentials.model = try? settings.configuration(conversationId: EntityID(), systemPrompt: "").model
            credentials.token = settings.apiKey
        case .lobehub:
            guard AIPrivacy.shared.isAuthorized, let chosen = LobeHub.storedModel else { return }
            var model = AgentModel(id: chosen.id, api: .lobehub, baseURL: LobeHub.client.baseURL, contextWindow: chosen.contextWindow, maxTokens: chosen.maxOutput)
            model.name = chosen.name
            credentials.model = model
            credentials.clientId = LobeHub.clientId
        }
        try? credentials.save()
    }
}
