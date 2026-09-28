import LedgerDomain
import UIKit

enum CategoryStyle {
    static func symbol(for category: String?) -> String {
        CategoryPresets.preset(for: category)?.symbol ?? "tag.fill"
    }

    static func illustration(for category: String?) -> String {
        "category-" + (illustrations[CategoryPresets.preset(for: category)?.name ?? ""] ?? "other")
    }

    private static let illustrations = [
        "餐饮": "ramen", "饮品": "matcha", "便利店": "onigiri", "酒水": "sake", "甜品": "taiyaki",
        "外卖": "takeout", "买菜": "groceries", "日用": "tissue", "交通": "train", "机票": "plane",
        "打车": "taxi", "自驾": "drive", "住宿": "futon", "门票": "ticket", "签证保险": "passport",
        "购物": "shopping", "手信": "furoshiki", "娱乐": "onsen", "医疗": "medicine", "通讯": "sim",
        "订阅": "subscription", "房租": "rent", "水电": "utilities",
    ]

    static func color(for category: String?) -> UIColor {
        switch CategoryPresets.preset(for: category)?.name {
        case "餐饮": .systemOrange
        case "饮品": .systemBrown
        case "便利店": .systemGreen
        case "酒水": .systemIndigo
        case "甜品": .systemPink
        case "外卖": .systemOrange
        case "买菜": .systemGreen
        case "日用": .systemTeal
        case "交通": .systemBlue
        case "机票": .systemIndigo
        case "打车": .systemCyan
        case "自驾": .systemBlue
        case "住宿": .systemPurple
        case "门票": .systemPink
        case "签证保险": .systemGray
        case "购物": .systemTeal
        case "手信": .systemYellow
        case "娱乐": .systemMint
        case "医疗": .systemRed
        case "通讯": .systemGray2
        case "订阅": .systemPurple
        case "房租": .systemBrown
        case "水电": .systemYellow
        default: .systemGray
        }
    }
}
