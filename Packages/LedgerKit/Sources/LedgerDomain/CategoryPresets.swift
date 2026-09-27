import Foundation

public struct CategoryPreset: Hashable, Sendable {
    public var name: String
    public var symbol: String
    public var synonyms: [String]
}

public enum CategoryPresets {
    public static let other = "其他"

    public static let all: [CategoryPreset] = [
        CategoryPreset(name: "餐饮", symbol: "fork.knife", synonyms: ["吃饭", "早餐", "午餐", "晚餐", "夜宵", "居酒屋", "拉面", "寿司", "餐厅"]),
        CategoryPreset(name: "饮品", symbol: "cup.and.saucer.fill", synonyms: ["咖啡", "奶茶", "茶", "饮料", "果汁"]),
        CategoryPreset(name: "便利店", symbol: "cart.fill", synonyms: ["超市", "药妆", "零食", "日用"]),
        CategoryPreset(name: "交通", symbol: "tram.fill", synonyms: ["电车", "地铁", "新干线", "巴士", "公交", "JR", "Suica", "火车", "高铁"]),
        CategoryPreset(name: "机票", symbol: "airplane", synonyms: ["航班", "飞机", "行李额"]),
        CategoryPreset(name: "打车", symbol: "car.fill", synonyms: ["出租", "Uber", "滴滴", "租车"]),
        CategoryPreset(name: "住宿", symbol: "bed.double.fill", synonyms: ["酒店", "民宿", "Airbnb", "旅馆", "青旅"]),
        CategoryPreset(name: "门票", symbol: "ticket.fill", synonyms: ["景点", "博物馆", "展览", "乐园"]),
        CategoryPreset(name: "购物", symbol: "bag.fill", synonyms: ["衣服", "电器", "周边", "服装"]),
        CategoryPreset(name: "手信", symbol: "gift.fill", synonyms: ["礼物", "伴手礼", "纪念品"]),
        CategoryPreset(name: "娱乐", symbol: "gamecontroller.fill", synonyms: ["KTV", "温泉", "游戏", "按摩", "电影"]),
        CategoryPreset(name: "医疗", symbol: "cross.case.fill", synonyms: ["药", "诊所", "医院"]),
        CategoryPreset(name: "通讯", symbol: "simcard.fill", synonyms: ["SIM", "流量", "WiFi", "话费"]),
        CategoryPreset(name: other, symbol: "tag.fill", synonyms: []),
    ]

    public static func preset(for category: String?) -> CategoryPreset? {
        guard let name = category?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty else { return nil }
        if let exact = all.first(where: { $0.name == name }) { return exact }
        return all.first { $0.synonyms.contains { name.localizedCaseInsensitiveContains($0) } }
    }
}
