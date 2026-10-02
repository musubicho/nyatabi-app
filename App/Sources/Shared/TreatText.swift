import Foundation
import LedgerDomain

enum TreatText {
    static func line(_ consumers: [ConsumerDraft], names: [EntityID: String]) -> String? {
        let count = consumers.count
        switch TreatShape(consumers) {
        case .whole(let by): return whole(names[by] ?? "", count: count)
        case .partial(let by, let treated):
            let covered = treated.compactMap { names[$0] }.formatted(.list(type: .and))
            return String(localized: "Shared by \(count) · \(names[by] ?? "") covers \(covered)")
        case .custom: return String(localized: "Shared by \(count)")
        case .none: return nil
        }
    }

    static func whole(_ name: String, count: Int) -> String {
        String(localized: "\(name)'s treat · \(count) people")
    }

    static func short(_ name: String) -> String {
        String(localized: "\(name)'s treat")
    }
}
