import AgentClient
import Foundation
import LedgerAgent
import LedgerPersistence
import LedgerDomain
import LedgerSync
import Synchronization

enum ShareReceiptReader {
    static func read(pages: [Data], note: String, context: ShareReceiptContext) async throws -> String {
        let credentials = try ShareCredentials.load()
        guard credentials.actorId == context.actorId else { throw ShareReceiptError.changed }
        let collected = Mutex((payload: Optional<String>.none, reply: ""))
        let runId = EntityID(), turnId = EntityID(), conversationId = EntityID()
        let relay = RelayClient(baseURL: credentials.relayURL, actorId: credentials.actorId, compatibilityDefaults: UserDefaults(suiteName: ShareInbox.group))
        let session = try await session(credentials, relay: relay, runId: runId, turnId: turnId, conversationId: conversationId,
                                        context: context) { event in
            switch event {
            case .receiptDraft(let data): collected.withLock { $0.payload = String(decoding: data, as: UTF8.self) }
            case .agent(let event):
                if case .segment(_, _, let segment) = event.kind { collected.withLock { $0.reply += segment } }
            default: break
            }
        }
        var status = "aborted"
        do {
            let (result, _) = try await withTaskCancellationHandler {
                try await session.assistLedgerForm(conversationID: conversationId.description, knowsMe: true, form: nil, text: note, history: AgentSnapshot(),
                                                   environment: HarnessEnvironment(actorId: context.actorId.description, locale: .reply),
                                                   kind: "receipt", ledgerID: context.ledger.id.description, images: pages.map { ("image/jpeg", $0) })
            } onCancel: { Task { await session.cancel() } }
            try Task.checkCancellation()
            try requireCurrent(credentials, ledgerId: context.ledger.id.description)
            switch result {
            case .complete: status = "complete"
            case .failed(let message): status = "failed"; throw ShareReceiptError.noDraft(AgentFailure.text(message))
            case .aborted: throw CancellationError()
            case .requiresExecutionLocation: throw ShareReceiptError.noDraft("")
            }
        } catch {
            await finish(session, credentials, relay: relay, runId: runId, turnId: turnId, status: status)
            throw error
        }
        await finish(session, credentials, relay: relay, runId: runId, turnId: turnId, status: status)
        let result = collected.withLock { $0 }
        guard let payload = result.payload else { throw ShareReceiptError.noDraft(result.reply) }
        return payload
    }

    static func requireCurrent(_ credentials: ShareCredentials, ledgerId: String) throws {
        guard try ShareCredentials.load().generation == credentials.generation, !LedgerLockPreferences.ids.contains(ledgerId) else {
            throw ShareReceiptError.changed
        }
    }

    private static func session(_ credentials: ShareCredentials, relay: RelayClient, runId: EntityID, turnId: EntityID, conversationId: EntityID,
                                context: ShareReceiptContext, onEvent: @escaping @Sendable (HarnessEvent) async throws -> Void) async throws -> HarnessSession {
        let model: AgentModel
        let token: String
        var transport: HarnessRelay?
        if credentials.source == "cloud" {
            guard try await relay.aiConsent(sessionToken: credentials.token).granted else { throw ShareReceiptError.permission }
            model = try await relay.agentConfig(sessionToken: credentials.token).model
            token = "cloud"
            transport = HarnessRelay(url: credentials.relayURL.appending(path: "api/agent/model"), token: credentials.token, runId: runId.description,
                                     conversationId: conversationId.description, turnId: turnId.description, timeZone: TimeZone.current.identifier,
                                     headers: [RelayClient.appVersionHeader: RelayClient.appVersion])
        } else {
            guard let chosen = credentials.model else { throw ShareReceiptError.setup }
            model = chosen
            if credentials.source == "lobehub", let clientId = credentials.clientId {
                let client = LobeHubClient(baseURL: chosen.baseURL, clientId: clientId,
                                           loadRefreshToken: { ShareCredentials.secret(ShareCredentials.refreshAccount) },
                                           saveRefreshToken: { try? ShareCredentials.setSecret($0, account: ShareCredentials.refreshAccount) })
                token = try await client.accessToken()
            } else { token = credentials.token }
        }
        try requireCurrent(credentials, ledgerId: context.ledger.id.description)
        return try HarnessSession(model: model, apiKey: token, relay: transport,
                                  authorizeHTTPRequest: {
                                      try requireCurrent(credentials, ledgerId: context.ledger.id.description)
                                      if credentials.source == "cloud" { try await relay.requireServerAccess() }
                                  },
                                  ports: { target, method, arguments in
            let ids = try JSONDecoder().decode([String].self, from: arguments)
            guard target == "reader", method == "ledgerFacts", ids == [context.ledger.id.description] else { throw ShareReceiptError.changed }
            return context.facts
        }, onEvent: onEvent)
    }

    private static func finish(_ session: HarnessSession, _ credentials: ShareCredentials, relay: RelayClient, runId: EntityID, turnId: EntityID, status: String) async {
        await session.close()
        guard credentials.source == "cloud" else { return }
        _ = try? await relay.finishTurn(sessionToken: credentials.token, turnId: turnId, runId: runId, status: status, ledgerId: nil,
                                       locale: Locale.reply.identifier(.bcp47), timeZone: TimeZone.current.identifier, memoryJob: nil)
    }
}
