import LedgerDomain
import UIKit

enum CategoryStyle {
    static func symbol(for category: String?) -> String {
        CategoryPresets.preset(for: category)?.symbol ?? "tag.fill"
    }

    static func illustration(for category: String?) -> String {
        MusubiIcon.assetName(for: symbol(for: category)) ?? "musubi-other"
    }

    static func color(for category: String?) -> UIColor {
        switch CategoryPresets.preset(for: category)?.name {
        case "餐饮", "酒水", "甜品", "外卖": .accent
        case "饮品", "便利店", "买菜", "门票", "医疗": .iconGreen
        case "交通", "机票", "打车", "自驾", "签证保险": .iconInk
        case "住宿", "通讯", "订阅", "房租", "水电": .kin
        case "日用", "购物", "手信", "娱乐": .iconClay
        default: .secondaryLabel
        }
    }
}
