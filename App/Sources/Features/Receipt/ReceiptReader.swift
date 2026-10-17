import AgentClient
import Foundation
import LedgerAgent
import LedgerDomain
import LedgerPersistence
import LedgerSync
import Synchronization

struct ReceiptReadingResult: Sendable {
    var payload: String?
    var reply: String
}

struct ReceiptReadFailure: LocalizedError {
    let code: String
    var errorDescription: String? { AgentFailure.text(code) }
}

@MainActor
enum ReceiptReader {
    private enum Kind: String { case receipt, expense }

    static func read(pages: [Data], note: String, ledgerId: EntityID) async throws -> ReceiptReadingResult {
        #if DEBUG
        if let read = PromoMedia.receiptRead { return try await read(pages, note, ledgerId) }
        #endif
        return try await run(.receipt, form: nil, pages: pages, note: note, ledgerId: ledgerId)
    }

    static func fill(_ form: Data, pages: [Data], ledgerId: EntityID) async throws -> ReceiptReadingResult {
        try await run(.expense, form: form, pages: pages, note: "", ledgerId: ledgerId)
    }

    static func speak(_ text: String, ledgerId: EntityID) async throws -> ReceiptReadingResult {
        try await run(.expense, form: nil, pages: [], note: text, ledgerId: ledgerId, interactive: false)
    }

    private static func run(_ kind: Kind, form: Data?, pages: [Data], note: String, ledgerId: EntityID,
                            interactive: Bool = true) async throws -> ReceiptReadingResult {
        if let reason = AISource.unavailableReason { throw ReceiptReadFailure(code: reason) }
        let store = AppServices.store
        let cloud = AISource.isCloud ? CloudAgent(store: store) : nil
        let runId = EntityID(), turnId = EntityID(), conversationId = EntityID()
        let collected = Mutex(ReceiptReadingResult(payload: nil, reply: ""))
        let ports: HarnessSession.Ports = { target, method, arguments in
            guard target == "reader", method == "ledgerFacts" else { throw AgentError.invalidResponse(.noChat, "Receipt reading has no chat") }
            return try store.harnessCall(target: target, method: method, arguments: arguments)
        }
        let onEvent: @Sendable (HarnessEvent) async throws -> Void = { event in
            switch event {
            case .receiptDraft(let data), .expenseDraft(let data): collected.withLock { $0.payload = String(decoding: data, as: UTF8.self) }
            case .agent(let event):
                if case .segment(_, _, let segment) = event.kind { collected.withLock { $0.reply += $0.reply.isEmpty ? segment : "\n\n" + segment } }
            case .ledgerDraft, .planDraft, .compaction, .memoryUsed, .retrying: break
            }
        }
        if interactive {
            guard try await AIPrivacy.shared.authorizeFromTop() else { throw CancellationError() }
        } else {
            guard try await AIPrivacy.shared.disclosure().granted else { throw AIPrivacyError.required }
        }
        let session: HarnessSession
        if let cloud {
            session = try await cloud.session(runId: runId, conversationId: conversationId, turnId: turnId, ports: ports, onEvent: onEvent)
        } else {
            let (model, apiKey) = try await LocalAgent.credentials(conversationId: conversationId)
            session = try HarnessSession(model: model, apiKey: apiKey, authorizeHTTPRequest: try await AIPrivacy.shared.requestAuthorization(),
                                         ports: ports, onEvent: onEvent)
        }
        let permission = AIPrivacy.shared.register { Task { await session.cancel() } }
        var status = "aborted"
        do {
            let (result, _) = try await withTaskCancellationHandler {
                try await session.assistLedgerForm(
                    conversationID: conversationId.description, knowsMe: true, form: form, text: note, history: AgentSnapshot(),
                    environment: HarnessEnvironment(actorId: store.actorId.description, locale: .reply),
                    kind: kind.rawValue, ledgerID: ledgerId.description, images: pages.map { ("image/jpeg", $0) })
            } onCancel: {
                Task { await session.cancel() }
            }
            try Task.checkCancellation()
            switch result {
            case .complete: status = "complete"
            case .failed(let message):
                status = "failed"
                LocalAgent.recover(from: message)
                throw ReceiptReadFailure(code: cloud?.failure(message) ?? message)
            case .aborted: throw CancellationError()
            case .requiresExecutionLocation: throw AgentError.invalidResponse(.unexpectedBoundary, "Unexpected execution boundary")
            }
        } catch {
            await settle(session, permission, cloud: cloud, turnId: turnId, runId: runId, status: status, ledgerId: ledgerId)
            throw error
        }
        await settle(session, permission, cloud: cloud, turnId: turnId, runId: runId, status: status, ledgerId: ledgerId)
        return collected.withLock { $0 }
    }

    private static func settle(_ session: HarnessSession, _ permission: UUID, cloud: CloudAgent?, turnId: EntityID, runId: EntityID, status: String, ledgerId: EntityID) async {
        AIPrivacy.shared.unregister(permission)
        await session.close()
        guard cloud != nil else { return }
        // Photos are reserved per turn; settling releases them when the model never answered instead of holding them for 15 minutes.
        if let token = AISource.sessionToken {
            _ = try? await AppServices.relay.finishTurn(sessionToken: token, turnId: turnId, runId: runId, status: status, ledgerId: nil,
                                                        locale: Locale.reply.identifier(.bcp47), timeZone: TimeZone.current.identifier, memoryJob: nil)
        }
        await BillingModel.shared.refresh()
    }
}
