import Foundation

public struct FormSplit: Equatable, Sendable {
    public enum Mode: Hashable, Sendable { case even, exact, treat }

    public private(set) var mode: Mode
    public private(set) var present: Set<EntityID>
    public private(set) var treater: EntityID
    public private(set) var treated: Set<EntityID>
    private var payer: EntityID
    private var treaterPicked: Bool
    private var preserved: [ConsumerDraft]?

    public init(line: LineDraft?, payer: EntityID, fallback: [EntityID] = []) {
        let consumers = line?.consumers ?? []
        self.payer = payer
        present = Set(consumers.isEmpty ? fallback : consumers.map(\.participantId))
        treater = payer
        treated = []
        treaterPicked = false
        guard let line, line.splitRule != .exact else {
            mode = line == nil ? .even : .exact
            return
        }
        switch TreatShape(consumers) {
        case .whole(let by): mode = .treat; treater = by; treated = present.subtracting([by]); treaterPicked = true
        case .partial(let by, let list): mode = .treat; treater = by; treated = Set(list); treaterPicked = true
        case .custom: mode = .even; preserved = consumers
        case .none: mode = .even
        }
    }

    public func consumers(order: [EntityID]) -> [ConsumerDraft]? {
        let ids = order.filter(present.contains)
        guard !ids.isEmpty else { return nil }
        switch mode {
        case .exact: return nil
        case .even: return preserved ?? ids.map { ConsumerDraft($0) }
        case .treat: return TreatShape.consumers(present: ids, by: treater, treated: ids.filter(treated.contains))
        }
    }

    public mutating func setMode(_ newMode: Mode, order: [EntityID]) {
        guard newMode != mode else { return }
        mode = newMode
        preserved = nil
        if newMode == .treat {
            if !treaterPicked || !present.contains(treater) { treater = defaultTreater(order) }
            treated = present.subtracting([treater])
        }
    }

    public mutating func setPayer(_ id: EntityID, order: [EntityID]) {
        payer = id
        guard mode == .treat, !treaterPicked, present.contains(id) else { return }
        let everyone = treated == present.subtracting([treater])
        treater = id
        treated = everyone ? present.subtracting([id]) : treated.subtracting([id])
    }

    public mutating func pickTreater(_ id: EntityID) {
        guard present.contains(id) else { return }
        treaterPicked = true
        treater = id
        treated = present.subtracting([id])
    }

    public mutating func toggle(_ id: EntityID, order: [EntityID]) {
        preserved = nil
        guard present.contains(id) else {
            present.insert(id)
            guard mode == .treat else { return }
            if !present.contains(treater) { treater = defaultTreater(order) }
            if id != treater { treated.insert(id) }
            return
        }
        present.remove(id)
        treated.remove(id)
        if id == treater {
            treaterPicked = false
            treater = defaultTreater(order)
            treated.remove(treater)
        }
    }

    public mutating func toggleTreated(_ id: EntityID) {
        guard id != treater, present.contains(id) else { return }
        if treated.contains(id) { treated.remove(id) } else { treated.insert(id) }
    }

    private func defaultTreater(_ order: [EntityID]) -> EntityID {
        present.contains(payer) ? payer : order.first(where: present.contains) ?? payer
    }
}
