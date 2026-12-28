import Foundation

public enum CategoryGuess {
    public enum Source: Int, Comparable, Sendable {
        case model, keyword, plan, history

        public static func < (lhs: Source, rhs: Source) -> Bool { lhs.rawValue < rhs.rawValue }
    }

    public struct Pick: Hashable, Sendable {
        public var category: String
        public var source: Source

        public init(_ category: String, _ source: Source) {
            self.category = category
            self.source = source
        }
    }

    // The strongest known signal wins: the same merchant's last category, the linked plan's place, the keyword list, the on-device model.
    // A model answer of "other" means it found nothing, so the expense stays uncategorized.
    public static func pick(history: String?, plan: String?, keyword: String?, model: String?) -> Pick? {
        let candidates: [(String?, Source)] = [(history, .history), (plan, .plan), (keyword, .keyword), (model, .model)]
        for case let (id?, source) in candidates where CategoryPresets.all.contains(where: { $0.id == id }) {
            if source == .model, id == CategoryPresets.other { continue }
            return Pick(id, source)
        }
        return nil
    }

    public static func category(for kind: PlanKind) -> String? {
        switch kind {
        case .lodging: "lodging"
        case .meal: "food"
        case .flight: "flights"
        case .train, .bus: "transit"
        case .sight: "tickets"
        case .other: nil
        }
    }
}
