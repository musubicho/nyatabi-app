import Foundation

public enum TripChecklistItem: String, Hashable, Sendable, CaseIterable { case lodging, ideas, invite }

public struct TripChecklist: Hashable, Sendable {
    public var items: [TripChecklistItem]
    public var unbookedLodging: [Plan]
    public var unclaimedNames: [String]

    public init(ledger: Ledger, plans: [Plan], unclaimed: [Participant], othersJoined: Bool, dismissed: Set<TripChecklistItem>, now: Date) {
        let live = plans.filter { $0.deletedAt == nil && $0.canceledAt == nil }
        unbookedLodging = live.filter { $0.kind == .lodging && $0.placeId == nil && $0.confirmation == nil }
            .sorted { ($0.startDate ?? "~", $0.createdAt) < ($1.startDate ?? "~", $1.createdAt) }
        unclaimedNames = unclaimed.filter { !$0.isGuest }.map(\.name)
        guard case .upcoming = TripStage(ledger: ledger, now: now), let start = ledger.startsOn, let end = ledger.endsOn else {
            items = []
            return
        }
        let nights = LocalClock.days(from: start, to: end) ?? 0
        var items: [TripChecklistItem] = []
        if !unbookedLodging.isEmpty || (nights >= 1 && !live.contains { $0.kind == .lodging }) { items.append(.lodging) }
        if !live.contains(where: { $0.startDate == nil }) { items.append(.ideas) }
        if !unclaimedNames.isEmpty && !othersJoined { items.append(.invite) }
        self.items = items.filter { !dismissed.contains($0) }
    }
}
