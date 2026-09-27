import LedgerDomain
import UIKit

enum CategoryStyle {
    static func symbol(for category: String?) -> String {
        CategoryPresets.preset(for: category)?.symbol ?? "tag.fill"
    }

    static func color(for category: String?) -> UIColor {
        switch CategoryPresets.preset(for: category)?.name {
        case "餐饮": .systemOrange
        case "饮品": .systemBrown
        case "便利店": .systemGreen
        case "交通": .systemBlue
        case "机票": .systemIndigo
        case "打车": .systemCyan
        case "住宿": .systemPurple
        case "门票": .systemPink
        case "购物": .systemTeal
        case "手信": .systemYellow
        case "娱乐": .systemMint
        case "医疗": .systemRed
        case "通讯": .systemGray2
        default: .systemGray
        }
    }
}
