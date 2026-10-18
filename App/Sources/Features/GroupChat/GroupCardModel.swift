import CoreLocation
import Foundation
import LedgerDomain
import LedgerPersistence
import LedgerSync

@MainActor final class GroupCardModel {
    enum PlaceLookup { case searching, candidates([Candidate]) }
    typealias Resolve = @MainActor (_ ledgerId: EntityID, _ id: EntityID, _ state: GroupCardResolution) async throws -> Void

    var onChange: @MainActor (EntityID) -> Void = { _ in }
    private(set) var accepting: Set<EntityID> = []
    private(set) var resolving: Set<EntityID> = []
    private(set) var abandoned: Set<EntityID> = []
    private(set) var placeLookups: [EntityID: PlaceLookup] = [:]
    private(set) var placeOverrides: [EntityID: ProposalPlaceChoice] = [:]
    private(set) var planOverrides: [EntityID: ProposalPlanChoice] = [:]
    private(set) var routes: [EntityID: PlanRouteModel] = [:]
    var errors: [EntityID: String] = [:]
    private let resolve: Resolve

    init(resolve: @escaping Resolve = { try await AppServices.group.resolve(ledgerId: $0, id: $1, state: $2) }) {
        self.resolve = resolve
    }

    func accept(_ message: GroupMessage, prepare: @MainActor () async throws -> Bool = { true }, dismissWhen stale: (Error) -> Bool = { _ in false },
                write: @MainActor () throws -> Void) async throws {
        guard accepting.insert(message.id).inserted else { return }
        onChange(message.id)
        do {
            guard try await prepare() else { return finish(message.id) }
            try Self.writeOnce(write)
        } catch {
            finish(message.id)
            if stale(error) { try? await dismiss(message) }
            throw error
        }
        finish(message.id)
        await resolveAccepted(message)
    }

    private static func writeOnce(_ write: @MainActor () throws -> Void) throws {
        do { try write() } catch GroupCardError.alreadyAccepted { return }
    }

    func dismiss(_ message: GroupMessage) async throws {
        try await resolve(message.ledgerId, message.id, .dismissed)
    }

    func revise(_ message: GroupMessage, then compose: @MainActor () -> Void) async throws {
        do {
            try await dismiss(message)
        } catch {
            compose()
            throw error
        }
        compose()
    }

    static func isSettled(_ error: Error, acceptedLocally: Bool) -> Bool {
        guard acceptedLocally, case ProposalError.notPending = error else { return false }
        return true
    }

    @discardableResult
    func resolveAccepted(_ message: GroupMessage) async -> Bool {
        guard message.cardState == .pending, !abandoned.contains(message.id), resolving.insert(message.id).inserted else { return false }
        defer { resolving.remove(message.id) }
        do {
            try await resolve(message.ledgerId, message.id, .accepted)
            return true
        } catch GroupSyncError.rejected(let code) where ["FORBIDDEN", "LEDGER_COMPLETED"].contains(code) {
            abandoned.insert(message.id)
            return false
        } catch {
            return false
        }
    }

    func unresolved(_ messages: [GroupMessage], userId: String?, acceptedLocally: (EntityID) -> Bool) -> [GroupMessage] {
        guard let userId else { return [] }
        return messages.filter { message in
            message.kind == .agentCard && message.cardState == .pending && message.agent?.invokedByUserId == userId
                && !resolving.contains(message.id) && !abandoned.contains(message.id) && acceptedLocally(message.id)
        }
    }

    func retry(_ messages: [GroupMessage], userId: String?, acceptedLocally: (EntityID) -> Bool) {
        for message in unresolved(messages, userId: userId, acceptedLocally: acceptedLocally) {
            Task { await resolveAccepted(message) }
        }
    }

    func selectPlace(_ candidate: Candidate?, for id: EntityID) {
        placeOverrides[id] = candidate.map(ProposalPlaceChoice.candidate) ?? .declined
        onChange(id)
    }

    func selectPlan(_ plan: Plan?, for id: EntityID) {
        planOverrides[id] = plan.map { .plan($0.id) } ?? .declined
        onChange(id)
    }

    func candidates(_ id: EntityID) -> [Candidate]? {
        guard case .candidates(let list) = placeLookups[id] else { return nil }
        return list
    }

    func searchPlaces(_ message: GroupMessage, hint: PlaceHint, occurredAt: Date) {
        guard placeLookups[message.id] == nil else { return }
        placeLookups[message.id] = .searching
        Task { [weak self] in
            let results = await PlaceSearch.search(hint: hint, ledgerId: message.ledgerId, occurredAt: occurredAt)
            guard let self else { return }
            placeLookups[message.id] = .candidates(results)
            onChange(message.id)
        }
    }

    func pinPlace(_ message: GroupMessage, _ candidate: Candidate) {
        guard placeLookups[message.id] == nil else { return }
        placeLookups[message.id] = .candidates([candidate])
    }

    func searchPlace(_ message: GroupMessage, named name: String, near coordinate: CLLocationCoordinate2D) {
        guard placeLookups[message.id] == nil else { return }
        placeLookups[message.id] = .searching
        Task { [weak self] in
            let results = await PlaceSearch.search(named: name, near: coordinate)
            guard let self else { return }
            placeLookups[message.id] = .candidates(results)
            onChange(message.id)
        }
    }

    func route(_ message: GroupMessage, items: [PlanProposal.Item], ledger: Ledger, store: LedgerStore) -> PlanRouteModel {
        if let route = routes[message.id] { return route }
        let route = PlanRouteModel(messageId: message.id, items: items, ledger: ledger, store: store, saves: false)
        routes[message.id] = route
        return route
    }

    private func finish(_ id: EntityID) {
        accepting.remove(id)
        onChange(id)
    }
}
