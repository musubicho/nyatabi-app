import Foundation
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

    static func resume() {
        guard polling == nil, (try? AppServices.store.handedOffRuns().isEmpty) == false else { return }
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

    static func cancel(_ run: AgentRunRecord) async {
        if let token = AISource.sessionToken { try? await AppServices.relay.dropCapsule(sessionToken: token, runId: run.id) }
        try? AppServices.store.replayCapsule(runId: run.id, ops: Data("[]".utf8), status: "aborted", reason: nil)
        NotificationCenter.default.post(name: .capsuleSettled, object: nil)
    }

    private static func settle(_ run: AgentRunRecord) async {
        guard let token = AISource.sessionToken else { return }
        do {
            guard let capsule = try await AppServices.relay.capsule(sessionToken: token, runId: run.id) else {
                try AppServices.store.replayCapsule(runId: run.id, ops: Data("[]".utf8), status: "failed", reason: "interrupted")
                NotificationCenter.default.post(name: .capsuleSettled, object: nil)
                return
            }
            guard capsule.status != "running" else { return }
            try AppServices.store.replayCapsule(runId: run.id, ops: capsule.ops, status: capsule.status, reason: capsule.reason)
            try? await AppServices.relay.dropCapsule(sessionToken: token, runId: run.id)
            NotificationCenter.default.post(name: .capsuleSettled, object: nil)
        } catch {}
    }
}
