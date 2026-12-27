import AgentClient
import AppDiagnostics
import Foundation
import LedgerAgent
import LedgerDomain
import LedgerPersistence
import LedgerSync
import MapKit

// Runs Musubi on this phone for the member's own mentions, retries and poll enrichments, and posts what it wrote to the group.
// The server only relays the model call (charging the asker, or the group's points pool) and stores the reply.
@MainActor
final class GroupAgentRunner {
    struct Job: Sendable {
        var ledgerId: EntityID
        var title: String
        var participantId: String
        var triggerId: EntityID
        var request: String?
        var pollId: EntityID?
    }

    static let shared = GroupAgentRunner()

    // The request the server's enrich run used; the harness reads it as the member's ask under their poll.
    static let enrichRequest = "Add places to this poll: call find_poll_places, then add_poll_places."
    private static let locationMaxAge: TimeInterval = 5 * 60

    private var running: Set<EntityID> = []
    private var activeRuns: Set<String> = []
    private let pending = GroupAgentPendingRuns.shared

    // At launch and on foreground: a run the app was killed or suspended in never posted, so its points go back.
    func refundLeftovers() {
        guard let token = AISource.sessionToken else { return }
        let group = AppServices.group, active = activeRuns
        Task {
            await pending.sweep(now: Date(), active: active, refund: { run in
                guard let runId = EntityID(run.runId) else { return true }
                return try await Self.refund(runId, token: token)
            }, typingOff: { run in
                guard let ledgerId = EntityID(run.ledgerId) else { return }
                await group.setAgentTyping(ledgerId: ledgerId, participantId: run.participantId, on: false)
            })
        }
    }

    // True once the server refunded it or refused (already posted, over an hour old, someone else's).
    private static func refund(_ runId: EntityID, token: String) async throws -> Bool {
        do {
            try await AppServices.relay.refundAgentRun(sessionToken: token, runId: runId)
        } catch let error as ServerCodedError where ["FORBIDDEN", "NOT_FOUND"].contains(error.serverCode ?? "") {
            return true
        }
        return true
    }

    // The member sent a message mentioning Musubi: once the server has it, Musubi answers it here.
    func mention(ledgerId: EntityID, title: String, draftId: EntityID, participantId: String) {
        let job = Job(ledgerId: ledgerId, title: title, participantId: participantId, triggerId: draftId)
        guard start(job) else { return }
        Task {
            guard await AppServices.group.delivered(draftId) else { return finished(job) }
            await run(job)
        }
    }

    func retry(ledgerId: EntityID, title: String, triggerId: EntityID, participantId: String) {
        let job = Job(ledgerId: ledgerId, title: title, participantId: participantId, triggerId: triggerId)
        guard start(job) else { return }
        Task { await run(job) }
    }

    // Adds places to the member's own open poll (Pro; the server checks).
    func enrich(ledgerId: EntityID, title: String, pollId: EntityID, participantId: String) {
        let job = Job(ledgerId: ledgerId, title: title, participantId: participantId, triggerId: pollId, request: Self.enrichRequest, pollId: pollId)
        guard start(job) else { return }
        Task { await run(job) }
    }

    func isRunning(_ triggerId: EntityID) -> Bool { running.contains(triggerId) }

    private func start(_ job: Job) -> Bool {
        guard !running.contains(job.triggerId) else { return false }
        guard AISource.groupAgentReady else {
            AppServices.group.reportAgentError(GroupAgentError(ledgerId: job.ledgerId, triggerId: job.triggerId,
                                                               code: AccountModel.shared.isSignedIn ? .cloudRequired : .signInRequired))
            return false
        }
        running.insert(job.triggerId)
        return true
    }

    private func finished(_ job: Job) {
        running.remove(job.triggerId)
    }

    private func run(_ job: Job) async {
        let group = AppServices.group
        let runId = EntityID()
        await group.setAgentTyping(ledgerId: job.ledgerId, participantId: job.participantId, on: true)
        let control = RunControl()
        let background = ReplyBackgroundTask.begin(title: job.title, hidesDetails: true) { control.stop() }
        let permission = AIPrivacy.shared.register { control.stop() }
        let outcome: Result<Void, Error>
        do {
            guard let token = AISource.sessionToken else { throw RelayError.notSignedIn }
            try await AIPrivacy.shared.require()
            let input = try await capsule(job)
            let built = try await makeSession(job, runId: runId, token: token)
            control.session = built
            if control.stopped { throw CancellationError() }
            activeRuns.insert(runId.description)
            pending.begin(GroupAgentPendingRun(runId: runId.description, ledgerId: job.ledgerId.description, participantId: job.participantId, startedAt: Date()))
            let reply = try await NetworkDiagnostics.$operationID.withValue(runId.description) {
                try await built.runGroupTurn(runID: runId.description, input: input,
                                             environment: HarnessEnvironment(actorId: AppServices.store.actorId.description, locale: .reply))
            }
            switch reply.result {
            case .complete:
                let post = try GroupAgentPost(ledgerId: job.ledgerId, runId: runId, triggerId: job.triggerId, reply: reply.rows, enriching: job.pollId)
                if !post.isEmpty { try await group.postAgentReply(post) }
                pending.end(runId: runId.description)
                try? AppServices.store.queueMemoryJobs(reply.memoryJobs)
                outcome = .success(())
            case .aborted:
                outcome = .failure(CancellationError())
            case .failed(let message):
                outcome = .failure(GroupAgentRunFailure(text: message))
            }
        } catch {
            outcome = .failure(error)
        }
        AIPrivacy.shared.unregister(permission)
        await control.session?.close()
        await group.setAgentTyping(ledgerId: job.ledgerId, participantId: job.participantId, on: false)
        background?.finish(success: (try? outcome.get()) != nil)
        finished(job)
        defer { activeRuns.remove(runId.description) }
        guard case let .failure(error) = outcome else { return }
        await NetworkDiagnostics.shared.record(.init("group.agent.run", operationID: runId.description), phase: "failed", error: error)
        group.reportAgentError(GroupAgentError(ledgerId: job.ledgerId, triggerId: job.triggerId, code: Self.code(error)))
        // A refund that can't reach the server now stays pending for refundLeftovers.
        if let token = AISource.sessionToken, (try? await Self.refund(runId, token: token)) == true { pending.end(runId: runId.description) }
    }

    static func code(_ error: Error) -> GroupAgentError.Code {
        let text = (error as? GroupAgentRunFailure)?.text ?? (error as? ServerCodedError)?.serverCode ?? ""
        if text.contains("AI_QUOTA_EXCEEDED") { return .quotaExceeded }
        if case RelayError.notSignedIn = error { return .signInRequired }
        return .failed
    }

    // GroupCapsuleInput: the ledger's facts, the trigger with up to 50 earlier messages, the asker's memories and name.
    private func capsule(_ job: Job) async throws -> Data {
        let group = AppServices.group, store = AppServices.store
        guard let trigger = try group.store.message(id: job.triggerId) else { throw GroupAgentCapsuleError.triggerMissing }
        let history = try await group.agentHistory(ledgerId: job.ledgerId, through: trigger, count: GroupAgentCapsule.historyLimit)
        let messages = try GroupAgentCapsule.transcript(history, triggerId: trigger.id)
        let ledger = job.ledgerId.description
        let facts = try JSONSerialization.jsonObject(with: store.harnessCall(target: "reader", method: "ledgerFacts",
                                                                             arguments: JSONSerialization.data(withJSONObject: [ledger])),
                                                     options: .fragmentsAllowed)
        guard !(facts is NSNull) else { throw GroupAgentCapsuleError.triggerMissing }
        let memories = (try? store.harnessMemories(ledgerId: ledger)) ?? []
        var input: [String: Any] = [
            "conversationId": ledger, "ledgerId": ledger, "triggerId": trigger.id.description, "facts": facts, "messages": messages,
            "memories": memories, "profile": ["displayName": trigger.senderName], "timeZone": TimeZone.current.identifier,
        ]
        if let request = job.request { input["request"] = request }
        return try JSONSerialization.data(withJSONObject: input)
    }

    private func makeSession(_ job: Job, runId: EntityID, token: String) async throws -> HarnessSession {
        let relay = AppServices.relay
        if relay.isSandbox { throw RelayError.sandbox }
        let config = try await relay.agentConfig(sessionToken: token)
        let transport = HarnessRelay(url: relay.baseURL.appending(path: "api/agent/model"), token: token, runId: runId.description,
                                     conversationId: job.ledgerId.description, turnId: job.triggerId.description, timeZone: TimeZone.current.identifier,
                                     headers: [RelayClient.appVersionHeader: RelayClient.appVersion], poolLedgerId: job.ledgerId.description)
        let store = AppServices.store, ledgerId = job.ledgerId.description
        let ports: HarnessSession.Ports = { target, method, arguments in
            try await NetworkDiagnostics.$operationID.withValue(runId.description) {
                switch (target, method) {
                case ("location", "request"):
                    return try JSONEncoder().encode(await Self.freshLocation())
                case ("nearby", "search"):
                    return try await NearbySearch.live(arguments, conversationId: ledgerId, runId: runId.description)
                case ("places", "searchApple"):
                    let request = (try JSONSerialization.jsonObject(with: arguments) as? [Any])?.first as? [String: Any] ?? [:]
                    return try await Self.searchApple(request)
                case ("memory", "route"):
                    let args = try JSONSerialization.jsonObject(with: arguments) as? [Any] ?? []
                    return try await relay.routeMemory(sessionToken: token, runId: runId, message: JSONSerialization.data(withJSONObject: args.first ?? [:]))
                default:
                    return try store.harnessCall(target: target, method: method, arguments: arguments)
                }
            }
        }
        return try HarnessSession(model: config.model, apiKey: "cloud", relay: transport, channel: AppServices.agentChannel,
                                  memoryEnabled: config.memoryEnabled, ports: ports)
    }

    // The asker's own location, only when it is at most five minutes old (as the server's runs read members' shared fixes).
    private static func freshLocation() async -> UserLocationContext {
        let location = await ChatLocationProvider.shared.automatic()
        guard location.status == .available, let capturedAt = location.capturedAt,
              Date().timeIntervalSince1970 * 1000 - capturedAt <= locationMaxAge * 1000 else { return UserLocationContext(status: .unavailable) }
        return location
    }

    // Harness ApplePlaceSearch → { status, places: [{ name, address, latitude, longitude }] }, as find_backup_places reads it.
    private static func searchApple(_ request: [String: Any]) async throws -> Data {
        guard let query = request["query"] as? String, let latitude = request["latitude"] as? Double, let longitude = request["longitude"] as? Double else {
            return try JSONSerialization.data(withJSONObject: ["status": "unavailable", "places": []])
        }
        let search = MKLocalSearch.Request()
        search.naturalLanguageQuery = query
        search.region = MKCoordinateRegion(center: CLLocationCoordinate2D(latitude: latitude, longitude: longitude), latitudinalMeters: 5_000, longitudinalMeters: 5_000)
        search.resultTypes = .pointOfInterest
        let trace = NetworkDiagnostics.Request("maps.backupSearch")
        do {
            let items = try await MKLocalSearch(request: search).start().mapItems
            await NetworkDiagnostics.shared.record(trace, phase: "completed")
            let places: [[String: Any]] = items.prefix(10).compactMap { item in
                guard let name = item.name?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty else { return nil }
                let coordinate = item.location.coordinate
                return ["name": name, "address": item.address?.fullAddress ?? "", "latitude": coordinate.latitude, "longitude": coordinate.longitude]
            }
            return try JSONSerialization.data(withJSONObject: ["status": "ok", "places": places])
        } catch {
            await NetworkDiagnostics.shared.record(trace, phase: "failed", error: error)
            return try JSONSerialization.data(withJSONObject: ["status": "unavailable", "places": []])
        }
    }
}

// Stops a run from the background-task expiry or a withdrawn AI consent, before or during its model call.
@MainActor
private final class RunControl {
    var session: HarnessSession?
    private(set) var stopped = false

    func stop() {
        stopped = true
        let session = session
        Task { await session?.cancel() }
    }
}

struct GroupAgentRunFailure: Error {
    var text: String
}
