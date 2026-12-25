import AgentClient
import Foundation
import LedgerAgent
import LedgerDomain
import LedgerPersistence
import LedgerSync

struct CloudQuota: Equatable {
    var subscribed: Bool
    var resetsAt: Date?
}

@MainActor
final class CloudAgent {
    private(set) var quota: CloudQuota?
    private(set) var isUnavailable = false
    private let store: LedgerStore
    private var memoryJob: Data?
    private var usedMemories: Data?

    init(store: LedgerStore) {
        self.store = store
    }

    func clearQuota() {
        quota = nil
    }

    func session(runId: EntityID, conversationId: EntityID, turnId: EntityID, ports: @escaping HarnessSession.Ports,
                 onUsage: (@Sendable (HarnessUsage) async -> Void)? = nil,
                 onEvent: @escaping @Sendable (HarnessEvent) async throws -> Void) async throws -> HarnessSession {
        guard !AppServices.isRestoring, try !store.backupRecoveryPending() else { throw RelayError.recoveryPending }
        try await AIPrivacy.shared.require()
        let relay = AppServices.relay
        if relay.isSandbox { throw RelayError.sandbox }
        guard let token = AISource.sessionToken else { throw RelayError.notSignedIn }
        let config = try await relay.agentConfig(sessionToken: token)
        if let conversation = try store.chatConversationKey(conversationId: conversationId) {
            try store.requireExecutionModel(runId: runId, model: config.model)
            try await AppServices.chat.prepareTurn(conversation: conversation, turnId: turnId)
        }
        memoryJob = nil
        usedMemories = nil
        quota = nil
        let transport = HarnessRelay(url: relay.baseURL.appending(path: "api/agent/model"), token: token, runId: runId.description,
                                     conversationId: conversationId.description, turnId: turnId.description, timeZone: TimeZone.current.identifier,
                                     headers: [RelayClient.appVersionHeader: RelayClient.appVersion])
        return try HarnessSession(model: config.model, apiKey: "cloud", relay: transport, channel: AppServices.agentChannel, memoryEnabled: config.memoryEnabled, ports: ports,
                                  onUsage: onUsage, onEvent: onEvent)
    }

    func handOff(run: AgentRunRecord, scope: HarnessScope, snapshot: Data) async throws {
        guard let token = AISource.sessionToken else { throw RelayError.notSignedIn }
        let environment = try JSONSerialization.jsonObject(with: JSONEncoder().encode(HarnessEnvironment(actorId: store.actorId.description, locale: .reply)))
        let scope: [String: Any] = switch scope {
        case .ledger(let id): ["kind": "ledger", "ledgerId": id, "defaultTargetId": NSNull()]
        case .home(let target): ["kind": "home", "ledgerId": NSNull(), "defaultTargetId": target ?? NSNull()]
        }
        let body = try JSONSerialization.data(withJSONObject: [
            "model": try JSONSerialization.jsonObject(with: store.executionModel(runId: run.id) ?? Data("null".utf8)),
            "generation": try store.executionGeneration(runId: run.id),
            "runId": run.id.description, "turnId": run.userMessageId.description, "conversationId": run.conversationId.description,
            "deviceId": store.actorId.description, "env": environment, "scope": scope, "snapshot": JSONSerialization.jsonObject(with: snapshot),
        ])
        try await AppServices.relay.handOff(sessionToken: token, body: body)
    }

    func port(target: String, method: String, arguments: Data, runId: EntityID, ledgerId: EntityID?, excludingLedgerIds: Set<String>) async throws -> Data? {
        // Personal memories can contain information learned in another ledger.
        if target == "store", method == "memories", !excludingLedgerIds.isEmpty { return Data("[]".utf8) }
        guard let token = AISource.sessionToken else { return nil }
        let args = try JSONSerialization.jsonObject(with: arguments) as? [Any] ?? []
        switch (target, method) {
        case ("memory", "route"):
            return try await AppServices.relay.routeMemory(sessionToken: token, runId: runId,
                                                           message: JSONSerialization.data(withJSONObject: args.first ?? [:]))
        case ("store", "memories"):
            return try await AppServices.relay.memoryContext(sessionToken: token, ledgerId: ledgerId)
        case ("store", "queueMemoryJob"):
            memoryJob = try args.dropFirst().first.map { try JSONSerialization.data(withJSONObject: $0) }
            return Data("null".utf8)
        default:
            return nil
        }
    }

    func memoriesUsed(_ memories: Data) {
        usedMemories = memories
    }

    func finish(conversationId: EntityID, run: AgentRunRecord, status: AgentRunStatus, ledgerId: EntityID?) async {
        defer { Task { await BillingModel.shared.refresh() } }
        if status == .complete, let usedMemories {
            try? store.insertMemoryNotice(conversationId: conversationId, runId: run.id, kind: .memoryUsed, items: Self.used(usedMemories))
        }
        guard let token = AISource.sessionToken else { return }
        let job = status == .complete ? memoryJob : nil
        memoryJob = nil
        usedMemories = nil
        let notices = try? await AppServices.relay.finishTurn(sessionToken: token, turnId: run.userMessageId, runId: run.id, status: status.rawValue,
                                                             ledgerId: ledgerId, locale: Locale.reply.identifier(.bcp47),
                                                             timeZone: TimeZone.current.identifier, memoryJob: job)
        guard let notices, (try? JSONSerialization.jsonObject(with: notices) as? [Any])?.isEmpty == false else { return }
        try? store.insertMemoryNotice(conversationId: conversationId, runId: run.id, kind: .memoryWritten, items: notices)
    }

    // Relay failures arrive as the harness's error text, "<status> <body>"; only the body carries the server's code.
    func failure(_ text: String) -> String {
        guard let start = text.firstIndex(of: "{"),
              let error = try? JSONDecoder().decode(RelayErrorEnvelope.self, from: Data(text[start...].utf8)).error else { return text }
        let resetsAt = error.details?.resetsAt.map { Date(timeIntervalSince1970: $0 / 1000) }
        switch error.code {
        case "AI_QUOTA_EXCEEDED":
            quota = CloudQuota(subscribed: resetsAt != nil, resetsAt: resetsAt)
            return resetsAt != nil ? "quotaExceededPro" : "quotaExceeded"
        case "AGENT_DISABLED", "AGENT_FORBIDDEN", "FORBIDDEN":
            isUnavailable = true
            return "unavailable"
        case "UNAUTHORIZED":
            if let token = AISource.sessionToken { AccountModel.shared.sessionRejected(token) }
            return "unauthorized"
        case "AI_CONSENT_REQUIRED":
            consentRefused()
            return "aiConsentRequired"
        case "AI_CONSENT_CHANGED":
            consentRefused()
            return "aiConsentChanged"
        default: return error.message
        }
    }

    // The stored grant was stale (withdrawn on another device, or the receivers changed): drop it and show the consent sheet again
    // right away; once allowed, the failed message can be retried.
    private func consentRefused() {
        AIPrivacy.shared.forgetCloudGrant()
        Task { _ = try? await AIPrivacy.shared.authorizeFromTop() }
    }

    private static func used(_ memories: Data) -> Data {
        let items = ((try? JSONSerialization.jsonObject(with: memories)) as? [[String: Any]] ?? []).map { memory in
            var item = memory
            item["op"] = "use"
            item["dimension"] = (memory["feature"] as? String)?.split(separator: ".").first.map(String.init) ?? ""
            return item
        }
        return (try? JSONSerialization.data(withJSONObject: items)) ?? Data("[]".utf8)
    }
}
