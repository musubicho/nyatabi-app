import Foundation
import GRDB
import LedgerDomain
import LedgerPersistence

@MainActor enum AcceptedPlaces {
    // attached: the places the agent attached by ref, by plan index; they win over the route and the name search.
    // runId: the message the card came from; its send-time position helps only plans that start within two hours of it.
    static func fill(_ plans: [Plan], items: [PlanProposal.Item], selected: [Int], resolved: [Int: Candidate], attached: [Int: ResolvedPlace] = [:],
                     runId: EntityID? = nil, ledgerId: EntityID, store: LedgerStore) {
        let indices = Set(selected).sorted().filter(items.indices.contains)
        Task {
            var missed = 0
            for (plan, index) in zip(plans, indices) {
                guard let place = items[index].place else { continue }
                let match = if let exact = await PlaceSearch.attached(attached[index], name: place.name) { exact } else if let hit = resolved[index] { hit } else {
                    await search(PlaceHint(name: place.name, area: place.area), plan: plan, runId: runId, ledgerId: ledgerId, store: store)
                }
                guard let match else { missed += 1; continue }
                guard let current = try? await store.writer.read({ try Plan.fetchOne($0, key: plan.id.description) }),
                      current.deletedAt == nil, current.placeId == nil else { continue }
                _ = try? store.savePlan(id: plan.id, current.draft, place: match, endPlace: nil)
            }
            reportMissed(missed)
        }
    }

    // attached: the places the agent attached by ref, by change index. A chain's branches share a name, so the branch and street
    // address in the hint narrow the search to one shop; without them a name with several matches writes nothing.
    static func relocate(_ relocations: [PlanRelocation], attached: [Int: ResolvedPlace] = [:], ledgerId: EntityID, store: LedgerStore) {
        Task {
            var missed = 0
            for relocation in relocations {
                let exact = await PlaceSearch.attached(attached[relocation.change], name: relocation.hint.name)
                let found = if let exact { exact } else { relocationMatch(await PlaceSearch.search(hint: relocation.hint, ledgerId: ledgerId, occurredAt: Date()),
                                                                          hint: relocation.hint) }
                guard let match = found else { missed += 1; continue }
                if let alternativeId = relocation.alternativeId {
                    guard let current = try? await store.writer.read({ try PlanAlternative.fetchOne($0, key: alternativeId.description) }),
                          current.deletedAt == nil else { continue }
                    _ = try? store.updatePlanAlternative(id: current.id, current.draft, place: match, endPlace: nil)
                    continue
                }
                guard let current = try? await store.writer.read({ try Plan.fetchOne($0, key: relocation.planId.description) }),
                      current.deletedAt == nil else { continue }
                _ = try? store.savePlan(id: current.id, current.draft, place: match, endPlace: nil)
            }
            reportMissed(missed)
        }
    }

    // A relocate the user asked for by street address takes the pin at that address when no shop there matches the name.
    static func relocationMatch(_ found: [Candidate], hint: PlaceHint) -> Candidate? {
        if let match = PlaceMatching.confident(found) { return match }
        let address = (hint.address ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return !address.isEmpty && found.count == 1 ? found[0] : nil
    }

    static func fill(booking plan: Plan, hint: PlaceHint?, attached: ResolvedPlace? = nil, runId: EntityID? = nil, ledgerId: EntityID, store: LedgerStore) {
        guard let hint else { return }
        Task {
            let exact = await PlaceSearch.attached(attached, name: hint.name)
            let found = if let exact { exact } else { await search(hint, plan: plan, runId: runId, ledgerId: ledgerId, store: store) }
            guard let match = found else { return reportMissed(1) }
            guard let current = try? await store.writer.read({ try Plan.fetchOne($0, key: plan.id.description) }),
                  current.deletedAt == nil else { return }
            _ = try? store.savePlan(id: current.id, current.draft, place: match, endPlace: nil)
        }
    }

    // A plan with a start time searches around that time, so the send-time position counts when the plan is about now; one without a time never uses it.
    private static func search(_ hint: PlaceHint, plan: Plan, runId: EntityID?, ledgerId: EntityID, store: LedgerStore) async -> Candidate? {
        let zone = (try? await store.writer.read { try Ledger.fetchOne($0, key: ledgerId.description) })?.timeZone ?? TimeZone.current.identifier
        let moment = searchMoment(plan, timeZone: zone, runId: runId)
        return PlaceMatching.confident(await PlaceSearch.search(hint: hint, ledgerId: ledgerId, occurredAt: moment.occurredAt, runId: moment.runId))
    }

    static func searchMoment(_ plan: Plan, timeZone: String, runId: EntityID?, now: Date = Date()) -> (occurredAt: Date, runId: EntityID?) {
        // startInstant needs both a date and a time.
        guard let start = plan.draft.startInstant(defaultTimeZone: timeZone) else { return (now, nil) }
        return (start, runId)
    }

    private static func reportMissed(_ count: Int) {
        guard count > 0 else { return }
        Toast.show(String(localized: "Couldn't find \(count) places"), detail: String(localized: "Add them from the trip map."))
    }
}
