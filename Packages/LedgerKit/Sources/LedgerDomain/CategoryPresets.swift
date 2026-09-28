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
        CategoryPreset(name: "便利店", symbol: "cart.fill", synonyms: ["药妆", "零食"]),
        CategoryPreset(name: "酒水", symbol: "wineglass.fill", synonyms: ["啤酒", "清酒", "烧酒", "红酒", "威士忌", "酒吧"]),
        CategoryPreset(name: "甜品", symbol: "birthday.cake.fill", synonyms: ["甜点", "蛋糕", "冰淇淋", "和果子", "鲷鱼烧", "面包"]),
        CategoryPreset(name: "外卖", symbol: "takeoutbag.and.cup.and.straw.fill", synonyms: ["Uber Eats", "美团", "饿了么", "出前館"]),
        CategoryPreset(name: "买菜", symbol: "basket.fill", synonyms: ["超市", "生鲜", "菜市场", "水果"]),
        CategoryPreset(name: "日用", symbol: "bubbles.and.sparkles.fill", synonyms: ["日用品", "纸巾", "洗护", "洗衣"]),
        CategoryPreset(name: "交通", symbol: "tram.fill", synonyms: ["电车", "地铁", "新干线", "巴士", "公交", "JR", "Suica", "火车", "高铁"]),
        CategoryPreset(name: "机票", symbol: "airplane", synonyms: ["航班", "飞机", "行李额"]),
        CategoryPreset(name: "打车", symbol: "car.fill", synonyms: ["出租", "Uber", "滴滴"]),
        CategoryPreset(name: "自驾", symbol: "fuelpump.fill", synonyms: ["租车", "加油", "停车", "过路费", "高速", "ETC"]),
        CategoryPreset(name: "住宿", symbol: "bed.double.fill", synonyms: ["酒店", "民宿", "Airbnb", "旅馆", "青旅"]),
        CategoryPreset(name: "门票", symbol: "ticket.fill", synonyms: ["景点", "博物馆", "展览", "乐园"]),
        CategoryPreset(name: "签证保险", symbol: "person.text.rectangle.fill", synonyms: ["签证", "保险", "手续费", "换汇"]),
        CategoryPreset(name: "购物", symbol: "bag.fill", synonyms: ["衣服", "电器", "周边", "服装"]),
        CategoryPreset(name: "手信", symbol: "gift.fill", synonyms: ["礼物", "伴手礼", "纪念品"]),
        CategoryPreset(name: "娱乐", symbol: "gamecontroller.fill", synonyms: ["KTV", "温泉", "游戏", "按摩", "电影"]),
        CategoryPreset(name: "医疗", symbol: "cross.case.fill", synonyms: ["药", "诊所", "医院"]),
        CategoryPreset(name: "通讯", symbol: "simcard.fill", synonyms: ["SIM", "流量", "WiFi", "话费"]),
        CategoryPreset(name: "订阅", symbol: "repeat.circle.fill", synonyms: ["会员", "流媒体", "Netflix", "Spotify", "iCloud"]),
        CategoryPreset(name: "房租", symbol: "house.fill", synonyms: ["租金", "物业"]),
        CategoryPreset(name: "水电", symbol: "bolt.fill", synonyms: ["水费", "电费", "燃气", "煤气", "网费", "宽带"]),
        CategoryPreset(name: other, symbol: "tag.fill", synonyms: []),
    ]

    public static func preset(for category: String?) -> CategoryPreset? {
        guard let name = category?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty else { return nil }
        if let exact = all.first(where: { $0.name == name }) { return exact }
        return all.first { $0.synonyms.contains { name.localizedCaseInsensitiveContains($0) } }
    }
}
