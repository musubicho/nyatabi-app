import AgentClient
import AppDiagnostics
import Foundation
import LedgerAgent
import LedgerDomain
import LedgerPersistence
import LedgerSync
import UIKit

extension Notification.Name {
    static let capsuleSettled = Notification.Name("CloudCapsules.settled")
}

@MainActor
enum CloudCapsules {
    private static var polling: Task<Void, Never>?
    private static var reported: Set<EntityID> = []

    // settle() re-polls every 2 s; one record per run keeps a stuck capsule visible without flooding diagnostics.
    private static func recordFailure(_ operation: StaticString, _ run: AgentRunRecord, _ error: Error) async {
        guard reported.insert(run.id).inserted else { return }
        await NetworkDiagnostics.shared.record(.init(operation, operationID: run.id.description), phase: "failed", error: error)
    }

    static func resume() {
        guard !AppServices.relay.compatibility.requiresUpgrade, polling == nil, (try? AppServices.store.handedOffRuns().isEmpty) == false else { return }
        polling = Task {
            defer { polling = nil }
            while !Task.isCancelled {
                let runs = (try? AppServices.store.handedOffRuns()) ?? []
                if runs.isEmpty { return }
                for run in runs { await settle(run) }
                guard UIApplication.shared.applicationState == .active else { return }
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }

    static func suspend() {
        polling?.cancel()
    }

    static func cancel(_ run: AgentRunRecord) async {
        if let token = AISource.sessionToken { try? await AppServices.relay.dropCapsule(sessionToken: token, runId: run.id) }
        do { try AppServices.store.replayCapsule(runId: run.id, ops: Data("[]".utf8), status: "aborted", reason: nil) } catch {
            await recordFailure("agent.capsule.cancel", run, error)
        }
        NotificationCenter.default.post(name: .capsuleSettled, object: nil)
    }

    private static func settle(_ run: AgentRunRecord) async {
        guard let token = AISource.sessionToken else { return }
        do {
            guard let capsule = try await AppServices.relay.capsule(sessionToken: token, runId: run.id) else {
                let reason = try AppServices.store.pausedAgentRun(conversationId: run.conversationId) == nil ? "interrupted" : "executionExpired"
                try AppServices.store.replayCapsule(runId: run.id, ops: Data("[]".utf8), status: "failed", reason: reason)
                NotificationCenter.default.post(name: .capsuleSettled, object: nil)
                return
            }
            guard capsule.status != "running" else { return }
            if ["requires_execution_location", "claimed"].contains(capsule.status), let boundary = capsule.boundary {
                let generation = capsule.status == "claimed" ? capsule.generation - 1 : capsule.generation
                if try AppServices.store.pausedAgentRun(conversationId: run.conversationId) != nil,
                   try AppServices.store.executionGeneration(runId: run.id) == generation { return }
                try AppServices.store.pauseAgentRun(boundary, generation: generation)
                NotificationCenter.default.post(name: .capsuleSettled, object: nil)
                return
            }
            try AppServices.store.replayCapsule(runId: run.id, ops: capsule.ops, status: capsule.status, reason: capsule.reason)
            try? await AppServices.relay.dropCapsule(sessionToken: token, runId: run.id)
            NotificationCenter.default.post(name: .capsuleSettled, object: nil)
        } catch {
            await recordFailure("agent.capsule", run, error)
        }
    }
}
