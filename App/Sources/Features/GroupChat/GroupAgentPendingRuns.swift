import Foundation

struct GroupAgentPendingRun: Codable, Equatable {
    var runId: String
    var ledgerId: String
    var participantId: String
    var startedAt: Date
}

// Group runs that may have spent points but have not posted. Kept on disk: when the app is killed mid run, the next launch or foreground
// refunds them, since nobody saw a reply.
@MainActor
final class GroupAgentPendingRuns {
    static let shared = GroupAgentPendingRuns(defaults: .standard)
    // The server refunds only runs younger than this.
    static let refundWindow: TimeInterval = 60 * 60

    private let defaults: UserDefaults
    private let key = "groupAgent.pendingRuns"
    private var sweeping = false

    init(defaults: UserDefaults) {
        self.defaults = defaults
    }

    var runs: [GroupAgentPendingRun] {
        get { defaults.data(forKey: key).flatMap { try? JSONDecoder().decode([GroupAgentPendingRun].self, from: $0) } ?? [] }
        set { defaults.set(try? JSONEncoder().encode(newValue), forKey: key) }
    }

    func begin(_ run: GroupAgentPendingRun) {
        runs = runs.filter { $0.runId != run.runId } + [run]
    }

    func end(runId: String) {
        runs = runs.filter { $0.runId != runId }
    }

    // `refund` returns true once the server refunded or refused the run (already posted, too old); it throws when it could not be asked,
    // and the run stays for the next sweep. `active` are runs still going in this process.
    func sweep(now: Date, active: Set<String>, refund: (GroupAgentPendingRun) async throws -> Bool,
               typingOff: (GroupAgentPendingRun) async -> Void) async {
        guard !sweeping else { return }
        sweeping = true
        defer { sweeping = false }
        for run in runs where !active.contains(run.runId) {
            await typingOff(run)
            if now.timeIntervalSince(run.startedAt) < Self.refundWindow {
                guard (try? await refund(run)) == true else { continue }
            }
            end(runId: run.runId)
        }
    }
}
