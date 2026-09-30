import LedgerDomain
import UIKit

enum PlanStyle {
    static func label(for kind: PlanKind) -> String {
        switch kind {
        case .flight: "航班"
        case .train: "火车"
        case .bus: "巴士"
        case .lodging: "住宿"
        case .meal: "餐饮"
        case .sight: "游玩"
        case .other: "其他"
        }
    }

    static func symbol(for kind: PlanKind) -> String {
        switch kind {
        case .flight: "airplane"
        case .train: "tram.fill"
        case .bus: "bus.fill"
        case .lodging: "bed.double.fill"
        case .meal: "fork.knife"
        case .sight: "building.columns.fill"
        case .other: "mappin"
        }
    }

    static func color(for kind: PlanKind) -> UIColor {
        switch kind {
        case .flight: .systemIndigo
        case .train, .bus: .systemBlue
        case .lodging: .systemPurple
        case .meal: .systemOrange
        case .sight: .systemPink
        case .other: .systemGray
        }
    }
}
