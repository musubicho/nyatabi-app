import Foundation
import GRDB
import LedgerDomain
import LedgerPersistence

@MainActor enum AcceptedPlaces {
    static func fill(_ plans: [Plan], items: [PlanProposal.Item], selected: [Int], resolved: [Int: Candidate], ledgerId: EntityID, store: LedgerStore) {
        let indices = Set(selected).sorted().filter(items.indices.contains)
        Task {
            var missed = 0
            for (plan, index) in zip(plans, indices) {
                guard let place = items[index].place else { continue }
                let match = if let hit = resolved[index] { hit } else {
                    PlaceMatching.confident(await PlaceSearch.search(hint: PlaceHint(name: place.name, area: place.area), ledgerId: ledgerId, occurredAt: Date()))
                }
                guard let match else { missed += 1; continue }
                guard let current = try? await store.writer.read({ try Plan.fetchOne($0, key: plan.id.description) }),
                      current.deletedAt == nil, current.placeId == nil else { continue }
                _ = try? store.savePlan(id: plan.id, current.draft, place: match, endPlace: nil)
            }
            reportMissed(missed)
        }
    }

    static func relocate(_ relocations: [PlanRelocation], ledgerId: EntityID, store: LedgerStore) {
        Task {
            var missed = 0
            for relocation in relocations {
                let found = await PlaceSearch.search(hint: PlaceHint(name: relocation.location), ledgerId: ledgerId, occurredAt: Date())
                guard let match = PlaceMatching.confident(found) else { missed += 1; continue }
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

    static func fill(booking plan: Plan, hint: PlaceHint?, ledgerId: EntityID, store: LedgerStore) {
        guard let hint else { return }
        Task {
            let found = await PlaceSearch.search(hint: hint, ledgerId: ledgerId, occurredAt: Date())
            guard let match = PlaceMatching.confident(found) else { return reportMissed(1) }
            guard let current = try? await store.writer.read({ try Plan.fetchOne($0, key: plan.id.description) }),
                  current.deletedAt == nil else { return }
            _ = try? store.savePlan(id: current.id, current.draft, place: match, endPlace: nil)
        }
    }

    private static func reportMissed(_ count: Int) {
        guard count > 0 else { return }
        Toast.show(String(localized: "Couldn't find \(count) places"), detail: String(localized: "Add them from the trip map."))
    }
}
